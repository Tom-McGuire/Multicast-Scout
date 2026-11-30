/// Configuration for forwarding real-time RFC 5424 syslog alerts over UDP.
class SyslogAlertConfig {
  final bool enabled;
  final String targetHost;
  final int targetPort;
  final String sourceHostname;
  final String appName;
  final int facility;

  const SyslogAlertConfig({
    this.enabled = false,
    this.targetHost = '127.0.0.1',
    this.targetPort = 514,
    this.sourceHostname = 'multicast-scout',
    this.appName = 'multicast-scout',
    this.facility = 16,
  });

  bool get hasValidTarget =>
      targetHost.trim().isNotEmpty && targetPort >= 1 && targetPort <= 65535;

  SyslogAlertConfig copyWith({
    bool? enabled,
    String? targetHost,
    int? targetPort,
    String? sourceHostname,
    String? appName,
    int? facility,
  }) {
    return SyslogAlertConfig(
      enabled: enabled ?? this.enabled,
      targetHost: targetHost ?? this.targetHost,
      targetPort: (targetPort ?? this.targetPort).clamp(1, 65535),
      sourceHostname: sourceHostname ?? this.sourceHostname,
      appName: appName ?? this.appName,
      facility: (facility ?? this.facility).clamp(0, 23),
    );
  }
}
