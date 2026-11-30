import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show visibleForTesting;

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

/// Sends real-time RFC 5424 formatted syslog frames over UDP when critical
/// multicast or IGMP querier health transitions occur.
class SyslogAlertService {
  final SyslogUdpSender? customSender;

  RawDatagramSocket? _socket;
  int _sentCount = 0;
  String? _lastError;

  SyslogAlertService({this.customSender});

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
    DateTime? timestamp,
    bool forceWhenDisabled = false,
  }) async {
    if (!forceWhenDisabled && !config.enabled) return false;
    if (!config.hasValidTarget) {
      _lastError = 'Invalid syslog target host or port';
      return false;
    }

    final frame = formatRfc5424(
      config: config,
      severity: severity,
      msgId: msgId,
      message: message,
      timestamp: timestamp,
    );
    final bytes = Uint8List.fromList(utf8.encode(frame));
    final host = config.targetHost.trim();
    final port = config.targetPort.clamp(1, 65535);

    try {
      if (customSender != null) {
        final written = await customSender!(host, port, bytes);
        if (written > 0) {
          _sentCount++;
          _lastError = null;
          return true;
        }
        _lastError = 'Syslog custom sender returned $written bytes';
        return false;
      }

      var targetAddr = InternetAddress.tryParse(host);
      if (targetAddr == null) {
        final resolved = await InternetAddress.lookup(host);
        if (resolved.isEmpty) {
          _lastError = 'Could not resolve syslog host "$host"';
          return false;
        }
        targetAddr = resolved.firstWhere(
          (addr) => addr.type == InternetAddressType.IPv4,
          orElse: () => resolved.first,
        );
      }

      _socket ??= await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
      final written = _socket!.send(bytes, targetAddr, port);
      if (written > 0) {
        _sentCount++;
        _lastError = null;
        return true;
      }
      _lastError = 'UDP socket queued 0 bytes for $host:$port';
      return false;
    } catch (e) {
      _lastError = 'Failed to send syslog alert to $host:$port: $e';
      return false;
    }
  }

  Future<bool> sendTestAlert(SyslogAlertConfig config) {
    return sendAlert(
      config: config,
      severity: SyslogSeverity.informational,
      msgId: 'SYSLOG_TEST',
      message: 'Multicast Scout RFC 5424 syslog connectivity test',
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
