/// Configuration for real-time RFC 5424 syslog alerting via the shared
/// Network Suite SQLite log database (`shared_logs.db`) and/or remote UDP.
class SyslogAlertConfig {
  final bool enabled;

  /// Writes alerts directly into `SharedLogDatabase` (`shared_logs.db`) so local
  /// Network Suite apps receive events with zero localhost UDP port 514 conflicts.
  final bool writeToSharedDatabase;

  /// Optionally forwards RFC 5424 UDP datagrams to a remote syslog / SIEM host.
  final bool forwardViaUdp;

  final String targetHost;
  final int targetPort;
  final String sourceHostname;
  final String appName;
  final int facility;

  const SyslogAlertConfig({
    this.enabled = false,
    this.writeToSharedDatabase = true,
    this.forwardViaUdp = false,
    this.targetHost = '127.0.0.1',
    this.targetPort = 514,
    this.sourceHostname = 'multicast-scout',
    this.appName = 'multicast-scout',
    this.facility = 16,
  });

  bool get hasValidTarget =>
      targetHost.trim().isNotEmpty && targetPort >= 1 && targetPort <= 65535;

  bool get hasAnyDestination =>
      writeToSharedDatabase || (forwardViaUdp && hasValidTarget);

  String get destinationSummary {
    final parts = <String>[];
    if (writeToSharedDatabase) parts.add('shared_logs.db');
    if (forwardViaUdp && hasValidTarget) {
      parts.add('${targetHost.trim()}:$targetPort');
    }
    return parts.isEmpty ? 'No destination' : parts.join(' + ');
  }

  SyslogAlertConfig copyWith({
    bool? enabled,
    bool? writeToSharedDatabase,
    bool? forwardViaUdp,
    String? targetHost,
    int? targetPort,
    String? sourceHostname,
    String? appName,
    int? facility,
  }) {
    return SyslogAlertConfig(
      enabled: enabled ?? this.enabled,
      writeToSharedDatabase:
          writeToSharedDatabase ?? this.writeToSharedDatabase,
      forwardViaUdp: forwardViaUdp ?? this.forwardViaUdp,
      targetHost: targetHost ?? this.targetHost,
      targetPort: (targetPort ?? this.targetPort).clamp(1, 65535),
      sourceHostname: sourceHostname ?? this.sourceHostname,
      appName: appName ?? this.appName,
      facility: (facility ?? this.facility).clamp(0, 23),
    );
  }
}
