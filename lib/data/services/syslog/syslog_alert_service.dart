import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:network_suite_shared/network_suite_shared.dart';

import '../../../domain/models/syslog_alert_config.dart';

/// RFC 5424 severity levels (0 = Emergency through 7 = Debug).
enum SyslogSeverity {
  emergency(0, 'Emergency'),
  alert(1, 'Alert'),
  critical(2, 'Critical'),
  error(3, 'Error'),
  warning(4, 'Warning'),
  notice(5, 'Notice'),
  informational(6, 'Informational'),
  debug(7, 'Debug');

  final int code;
  final String label;
  const SyslogSeverity(this.code, this.label);
}

/// Callback signature for overriding raw UDP dispatch in unit tests.
typedef SyslogUdpSender = Future<int> Function(
  String host,
  int port,
  Uint8List datagram,
);

/// Dispatches real-time RFC 5424 syslog alerts directly to the Network Suite
/// [SharedLogDatabase] (`shared_logs.db`) and/or over UDP to a remote collector.
class SyslogAlertService {
  final SyslogUdpSender? customSender;
  final SharedLogDatabase _sharedLogDatabase;

  RawDatagramSocket? _socket;
  int _sentCount = 0;
  String? _lastError;

  SyslogAlertService({
    this.customSender,
    SharedLogDatabase? sharedLogDatabase,
  }) : _sharedLogDatabase = sharedLogDatabase ?? SharedLogDatabase.instance;

  int get sentCount => _sentCount;
  String? get lastError => _lastError;

  static String _sanitizeToken(String raw, String fallback) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return fallback;
    final replaced = trimmed.replaceAll(RegExp(r'\s+'), '-');
    return replaced.length > 255 ? replaced.substring(0, 255) : replaced;
  }

  static String _sanitizeMessage(String raw) {
    return raw.replaceAll(RegExp(r'[\r\n]+'), ' ').trim();
  }

  /// Formats a complete RFC 5424 syslog frame:
  /// `<PRI>1 TIMESTAMP HOSTNAME APP-NAME PROCID MSGID STRUCTURED-DATA MSG`
  @visibleForTesting
  static String formatRfc5424({
    required SyslogAlertConfig config,
    required SyslogSeverity severity,
    required String msgId,
    required String message,
    DateTime? timestamp,
    String procId = '-',
  }) {
    final pri = (config.facility.clamp(0, 23) * 8) + severity.code;
    final ts = (timestamp ?? DateTime.now()).toUtc().toIso8601String();
    final host = _sanitizeToken(config.sourceHostname, 'multicast-scout');
    final app = _sanitizeToken(config.appName, 'multicast-scout');
    final cleanProcId = _sanitizeToken(procId, '-');
    final cleanMsgId = _sanitizeToken(msgId, 'EVENT');
    final cleanMsg = _sanitizeMessage(message);

    return '<$pri>1 $ts $host $app $cleanProcId $cleanMsgId - $cleanMsg';
  }

  Future<bool> sendAlert({
    required SyslogAlertConfig config,
    required SyslogSeverity severity,
    required String msgId,
    required String message,
    String? sourceIp,
    DateTime? timestamp,
    bool forceWhenDisabled = false,
  }) async {
    if (!forceWhenDisabled && !config.enabled) return false;
    if (!config.writeToSharedDatabase && !config.forwardViaUdp) {
      _lastError = 'No syslog destination selected';
      return false;
    }

    final eventTimeUtc = (timestamp ?? DateTime.now()).toUtc();
    final tsIso = eventTimeUtc.toIso8601String();
    final cleanHost = _sanitizeToken(config.sourceHostname, 'multicast-scout');
    final cleanApp = _sanitizeToken(config.appName, 'multicast-scout');
    final cleanMsgId = _sanitizeToken(msgId, 'EVENT');
    final cleanMsg = _sanitizeMessage(message);
    final frame = formatRfc5424(
      config: config,
      severity: severity,
      msgId: cleanMsgId,
      message: cleanMsg,
      timestamp: eventTimeUtc,
    );

    bool anySucceeded = false;
    final errors = <String>[];

    if (config.writeToSharedDatabase) {
      if (!_sharedLogDatabase.isInitialized) {
        errors.add('Shared log database is not initialized');
      } else {
        try {
          final resolvedSourceIp =
              (sourceIp != null && sourceIp.trim().isNotEmpty)
                  ? sourceIp.trim()
                  : '127.0.0.1';
          await _sharedLogDatabase.insertEvent(
            SharedSyslogEvent(
              receivedAtMs: eventTimeUtc.millisecondsSinceEpoch,
              deviceTimestamp: tsIso,
              sourceIp: resolvedSourceIp,
              hostname: cleanHost,
              appName: cleanApp,
              facility: config.facility.clamp(0, 23),
              severity: severity.code,
              message: '[$cleanMsgId] $cleanMsg',
              rawPayload: frame,
              ingestedBy: 'multicast-scout',
            ),
          );
          anySucceeded = true;
        } catch (e) {
          errors.add('Failed to write to shared_logs.db: $e');
        }
      }
    }

    if (config.forwardViaUdp) {
      if (!config.hasValidTarget) {
        errors.add('Invalid UDP syslog target host or port');
      } else {
        final bytes = Uint8List.fromList(utf8.encode(frame));
        final host = config.targetHost.trim();
        final port = config.targetPort.clamp(1, 65535);
        try {
          if (customSender != null) {
            final written = await customSender!(host, port, bytes);
            if (written > 0) {
              anySucceeded = true;
            } else {
              errors.add('Syslog custom sender returned $written bytes');
            }
          } else {
            var targetAddr = InternetAddress.tryParse(host);
            if (targetAddr == null) {
              final resolved = await InternetAddress.lookup(host);
              if (resolved.isEmpty) {
                errors.add('Could not resolve syslog host "$host"');
              } else {
                targetAddr = resolved.firstWhere(
                  (addr) => addr.type == InternetAddressType.IPv4,
                  orElse: () => resolved.first,
                );
              }
            }

            if (targetAddr != null) {
              _socket ??=
                  await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
              final written = _socket!.send(bytes, targetAddr, port);
              if (written > 0) {
                anySucceeded = true;
              } else {
                errors.add('UDP socket queued 0 bytes for $host:$port');
              }
            }
          }
        } catch (e) {
          errors.add('Failed to send UDP syslog alert to $host:$port: $e');
        }
      }
    }

    if (anySucceeded) {
      _sentCount++;
    }
    _lastError = errors.isEmpty ? null : errors.join('; ');
    return anySucceeded;
  }

  Future<bool> sendTestAlert(
    SyslogAlertConfig config, {
    String? sourceIp,
  }) {
    return sendAlert(
      config: config,
      severity: SyslogSeverity.informational,
      msgId: 'SYSLOG_TEST',
      message: 'Multicast Scout RFC 5424 syslog connectivity test',
      sourceIp: sourceIp,
      forceWhenDisabled: true,
    );
  }

  void dispose() {
    try {
      _socket?.close();
    } catch (_) {}
    _socket = null;
  }
}
