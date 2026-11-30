import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:multicast_scout/data/services/syslog/syslog_alert_service.dart';
import 'package:multicast_scout/domain/models/syslog_alert_config.dart';
import 'package:network_suite_shared/network_suite_shared.dart';

void main() {
  // Exact RFC 5424 regex used by syslog-server's SyslogParser
  final rfc5424Pattern = RegExp(
    r'^<(\d{1,3})>1\s+(\S+)\s+(\S+)\s+(\S+)\s+(\S+)\s+(\S+)(?:\s+(\[.*?\]|-))?(?:\s+(.*))?$',
    dotAll: true,
  );

  group('SyslogAlertService RFC 5424 & SharedLogDatabase Tests', () {
    test('formatRfc5424 matches RFC 5424 grammar and computes PRI accurately', () {
      const cfg = SyslogAlertConfig(
        enabled: true,
        targetHost: '127.0.0.1',
        targetPort: 514,
        sourceHostname: 'lab host 01',
        appName: 'multicast-scout',
        facility: 16,
      );
      final ts = DateTime.utc(2026, 11, 30, 12, 0, 5, 123);

      final warningFrame = SyslogAlertService.formatRfc5424(
        config: cfg,
        severity: SyslogSeverity.warning,
        msgId: 'IGMP_QUERIER_LATE',
        message: 'Warning: Querier 192.168.10.1 is late\nLine2',
        timestamp: ts,
      );

      final m = rfc5424Pattern.firstMatch(warningFrame);
      expect(m, isNotNull);
      expect(m!.group(1), equals('${16 * 8 + 4}')); // <132>
      expect(m.group(2), equals('2026-11-30T12:00:05.123Z'));
      expect(m.group(3), equals('lab-host-01'));
      expect(m.group(4), equals('multicast-scout'));
      expect(m.group(5), equals('-'));
      expect(m.group(6), equals('IGMP_QUERIER_LATE'));
      expect(m.group(7), equals('-'));
      expect(m.group(8), equals('Warning: Querier 192.168.10.1 is late Line2'));

      // Check Critical, Notice, and Error PRIs
      expect(
        SyslogAlertService.formatRfc5424(
          config: cfg,
          severity: SyslogSeverity.critical,
          msgId: 'IGMP_QUERIER_MISSING',
          message: 'Critical failure',
          timestamp: ts,
        ),
        startsWith('<130>1 '),
      );
      expect(
        SyslogAlertService.formatRfc5424(
          config: cfg,
          severity: SyslogSeverity.notice,
          msgId: 'IGMP_QUERIER_CHANGED',
          message: 'IP changed',
          timestamp: ts,
        ),
        startsWith('<133>1 '),
      );
      expect(
        SyslogAlertService.formatRfc5424(
          config: cfg,
          severity: SyslogSeverity.error,
          msgId: 'MULTICAST_GAP',
          message: 'Gap detected',
          timestamp: ts,
        ),
        startsWith('<131>1 '),
      );
    });

    test('writes alerts directly to SharedLogDatabase without requiring UDP', () async {
      final logDb = SharedLogDatabase(customPath: ':memory:');
      await logDb.init(dbPath: ':memory:');
      addTearDown(logDb.close);

      int udpCalls = 0;
      final service = SyslogAlertService(
        sharedLogDatabase: logDb,
        customSender: (_, _, bytes) async {
          udpCalls++;
          return bytes.length;
        },
      );
      addTearDown(service.dispose);

      // Default config writes to shared_logs.db with UDP off
      const cfg = SyslogAlertConfig(
        enabled: true,
        sourceHostname: 'scout-local',
      );
      expect(cfg.writeToSharedDatabase, isTrue);
      expect(cfg.forwardViaUdp, isFalse);
      expect(cfg.destinationSummary, equals('shared_logs.db'));

      final ts = DateTime.utc(2026, 11, 30, 13, 30, 0);
      final ok = await service.sendAlert(
        config: cfg,
        severity: SyslogSeverity.error,
        msgId: 'MULTICAST_GAP',
        message: 'Stream Audio1 lost 4 packets',
        sourceIp: '192.168.10.50',
        timestamp: ts,
      );

      expect(ok, isTrue);
      expect(udpCalls, equals(0));
      expect(service.sentCount, equals(1));
      expect(service.lastError, isNull);

      final rows = await logDb.getRecentEvents(limit: 10);
      expect(rows.length, equals(1));
      final row = rows.first;
      expect(row.ingestedBy, equals('multicast-scout'));
      expect(row.sourceIp, equals('192.168.10.50'));
      expect(row.hostname, equals('scout-local'));
      expect(row.appName, equals('multicast-scout'));
      expect(row.facility, equals(16));
      expect(row.severity, equals(3));
      expect(row.message, equals('[MULTICAST_GAP] Stream Audio1 lost 4 packets'));
      expect(row.rawPayload, isNotNull);
      expect(rfc5424Pattern.hasMatch(row.rawPayload!), isTrue);
      expect(row.rawPayload, startsWith('<131>1 '));
    });

    test('does not transmit when config is disabled unless forced for test alert', () async {
      final logDb = SharedLogDatabase(customPath: ':memory:');
      await logDb.init(dbPath: ':memory:');
      addTearDown(logDb.close);

      int udpCalls = 0;
      final service = SyslogAlertService(
        sharedLogDatabase: logDb,
        customSender: (_, _, datagram) async {
          udpCalls++;
          return datagram.length;
        },
      );
      addTearDown(service.dispose);

      const disabledCfg = SyslogAlertConfig(
        enabled: false,
        writeToSharedDatabase: true,
        forwardViaUdp: true,
      );
      final skipped = await service.sendAlert(
        config: disabledCfg,
        severity: SyslogSeverity.error,
        msgId: 'MULTICAST_GAP',
        message: 'Gap event',
      );
      expect(skipped, isFalse);
      expect(udpCalls, equals(0));
      expect(await logDb.getRecentEvents(), isEmpty);

      final testSent = await service.sendTestAlert(disabledCfg);
      expect(testSent, isTrue);
      expect(udpCalls, equals(1));
      expect(service.sentCount, equals(1));
      expect((await logDb.getRecentEvents()).length, equals(1));
    });

    test('delivers RFC 5424 UDP datagram to loopback socket listener when forwardViaUdp is enabled', () async {
      final server = await RawDatagramSocket.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(server.close);

      final received = Completer<String>();
      server.listen((event) {
        if (event == RawSocketEvent.read && !received.isCompleted) {
          final d = server.receive();
          if (d != null) {
            received.complete(utf8.decode(d.data));
          }
        }
      });

      final service = SyslogAlertService();
      addTearDown(service.dispose);

      final cfg = SyslogAlertConfig(
        enabled: true,
        writeToSharedDatabase: false,
        forwardViaUdp: true,
        targetHost: '127.0.0.1',
        targetPort: server.port,
        sourceHostname: 'scout-node-1',
      );
      final ok = await service.sendTestAlert(cfg);
      expect(ok, isTrue);
      expect(service.lastError, isNull);

      final payload = await received.future.timeout(const Duration(seconds: 3));
      expect(rfc5424Pattern.hasMatch(payload), isTrue);
      expect(payload, startsWith('<134>1 '));
      expect(payload, contains('scout-node-1 multicast-scout - SYSLOG_TEST -'));
    });
  });
}
