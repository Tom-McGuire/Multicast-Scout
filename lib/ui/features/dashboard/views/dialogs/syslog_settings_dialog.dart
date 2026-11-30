import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../../../../domain/models/syslog_alert_config.dart';
import '../../../../theme/app_theme.dart';
import '../../view_models/igmp_tester_view_model.dart';

class SyslogSettingsDialog extends StatefulWidget {
  const SyslogSettingsDialog({super.key});

  static Future<void> show(BuildContext context) async {
    final vm = Provider.of<IgmpTesterViewModel>(context, listen: false);
    await showDialog<void>(
      context: context,
      builder: (_) => ChangeNotifierProvider.value(
        value: vm,
        child: const SyslogSettingsDialog(),
      ),
    );
  }

  @override
  State<SyslogSettingsDialog> createState() => _SyslogSettingsDialogState();
}

class _SyslogSettingsDialogState extends State<SyslogSettingsDialog> {
  final _formKey = GlobalKey<FormState>();
  late bool _enabled;
  late bool _writeToSharedDatabase;
  late bool _forwardViaUdp;
  late TextEditingController _hostCtrl;
  late TextEditingController _portCtrl;
  late TextEditingController _hostnameCtrl;
  bool _sendingTest = false;
  String? _testFeedback;
  bool _testSuccess = false;

  @override
  void initState() {
    super.initState();
    final cfg = context.read<IgmpTesterViewModel>().syslogConfig;
    _enabled = cfg.enabled;
    _writeToSharedDatabase = cfg.writeToSharedDatabase;
    _forwardViaUdp = cfg.forwardViaUdp;
    _hostCtrl = TextEditingController(text: cfg.targetHost);
    _portCtrl = TextEditingController(text: cfg.targetPort.toString());
    _hostnameCtrl = TextEditingController(text: cfg.sourceHostname);
  }

  @override
  void dispose() {
    _hostCtrl.dispose();
    _portCtrl.dispose();
    _hostnameCtrl.dispose();
    super.dispose();
  }

  SyslogAlertConfig _buildDraftConfig() {
    final vm = context.read<IgmpTesterViewModel>();
    final port = int.tryParse(_portCtrl.text.trim()) ?? 514;
    return vm.syslogConfig.copyWith(
      enabled: _enabled,
      writeToSharedDatabase: _writeToSharedDatabase,
      forwardViaUdp: _forwardViaUdp,
      targetHost: _hostCtrl.text.trim().isEmpty
          ? '127.0.0.1'
          : _hostCtrl.text.trim(),
      targetPort: port.clamp(1, 65535),
      sourceHostname: _hostnameCtrl.text.trim().isEmpty
          ? 'multicast-scout'
          : _hostnameCtrl.text.trim(),
    );
  }

  Future<void> _sendTestAlert() async {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    final draft = _buildDraftConfig();
    if (!draft.hasAnyDestination) {
      setState(() {
        _testSuccess = false;
        _testFeedback = 'Enable at least one destination (Shared DB or Remote UDP).';
      });
      return;
    }
    setState(() {
      _sendingTest = true;
      _testFeedback = null;
    });
    final vm = context.read<IgmpTesterViewModel>();
    final ok = await vm.sendTestSyslogAlert(draft);
    if (!mounted) return;
    setState(() {
      _sendingTest = false;
      _testSuccess = ok;
      _testFeedback = ok
          ? 'Test RFC 5424 alert dispatched to ${draft.destinationSummary}'
          : (vm.syslogLastError ?? 'Failed to dispatch test syslog alert');
    });
  }

  void _save() {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    context.read<IgmpTesterViewModel>().updateSyslogConfig(_buildDraftConfig());
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final vm = context.watch<IgmpTesterViewModel>();
    final isDark = AppTheme.isDark;
    final infoColor = isDark ? const Color(0xFF64B5F6) : AppTheme.info;

    return AlertDialog(
      backgroundColor: AppTheme.surfaceElevated,
      title: Row(
        children: [
          Icon(Icons.notifications_active_outlined, color: AppTheme.accent, size: 20),
          const SizedBox(width: 8),
          Text(
            'RFC 5424 Syslog Alerting',
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: AppTheme.textPrimary),
          ),
        ],
      ),
      content: SizedBox(
        width: 460,
        child: Form(
          key: _formKey,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(
                    'Enable Real-Time Syslog Alerting',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: AppTheme.textPrimary,
                    ),
                  ),
                  subtitle: Text(
                    'Records IGMP querier & packet loss alerts for Syslog Server and SIEMs',
                    style: TextStyle(fontSize: 11, color: AppTheme.textSecondary),
                  ),
                  value: _enabled,
                  activeThumbColor: AppTheme.accent,
                  onChanged: (val) => setState(() => _enabled = val),
                ),
                Divider(height: 12, color: AppTheme.border),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  title: Text(
                    'Write to Shared Suite Log DB (shared_logs.db)',
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: AppTheme.textPrimary,
                    ),
                  ),
                  subtitle: Text(
                    'Writes directly to Network Suite WAL SQLite DB — no localhost UDP port 514 needed',
                    style: TextStyle(fontSize: 10.5, color: AppTheme.textSecondary),
                  ),
                  value: _writeToSharedDatabase,
                  activeThumbColor: AppTheme.success,
                  onChanged: (val) => setState(() => _writeToSharedDatabase = val),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  title: Text(
                    'Also Forward via Remote UDP (RFC 5424)',
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: AppTheme.textPrimary,
                    ),
                  ),
                  subtitle: Text(
                    'Optional UDP stream for external Syslog Server or SIEM appliances',
                    style: TextStyle(fontSize: 10.5, color: AppTheme.textSecondary),
                  ),
                  value: _forwardViaUdp,
                  activeThumbColor: AppTheme.info,
                  onChanged: (val) => setState(() => _forwardViaUdp = val),
                ),
                if (_forwardViaUdp) ...[
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        flex: 3,
                        child: TextFormField(
                          controller: _hostCtrl,
                          style: TextStyle(color: AppTheme.textPrimary, fontSize: 13),
                          decoration: const InputDecoration(
                            labelText: 'Remote Target IP / Hostname',
                            hintText: '192.168.10.200',
                          ),
                          validator: (v) {
                            if (!_forwardViaUdp) return null;
                            if (v == null || v.trim().isEmpty) return 'Required';
                            return null;
                          },
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        flex: 1,
                        child: TextFormField(
                          controller: _portCtrl,
                          style: TextStyle(color: AppTheme.textPrimary, fontSize: 13),
                          keyboardType: TextInputType.number,
                          decoration: const InputDecoration(
                            labelText: 'UDP Port',
                            hintText: '514',
                          ),
                          validator: (v) {
                            if (!_forwardViaUdp) return null;
                            final p = int.tryParse(v?.trim() ?? '');
                            if (p == null || p < 1 || p > 65535) return '1-65535';
                            return null;
                          },
                        ),
                      ),
                    ],
                  ),
                ],
                const SizedBox(height: 10),
                TextFormField(
                  controller: _hostnameCtrl,
                  style: TextStyle(color: AppTheme.textPrimary, fontSize: 13),
                  decoration: const InputDecoration(
                    labelText: 'Source Hostname (RFC 5424 HOSTNAME)',
                    hintText: 'multicast-scout',
                  ),
                  validator: (v) {
                    if (v == null || v.trim().isEmpty) return 'Required';
                    return null;
                  },
                ),
                const SizedBox(height: 14),
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: AppTheme.surfaceHigh,
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(color: AppTheme.border),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Automatic Alert Triggers (Local0, Facility 16)',
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.bold,
                          color: infoColor,
                        ),
                      ),
                      const SizedBox(height: 6),
                      _TriggerRow('Warning (4)', 'IGMP Querier late (>125s without query)'),
                      _TriggerRow('Critical (2)', 'IGMP Querier missing / expired (>260s)'),
                      _TriggerRow('Notice (5)', 'Active IGMP Querier IP address changed'),
                      _TriggerRow('Error (3)', 'Packet loss gap detected on active Rx stream'),
                      const SizedBox(height: 4),
                      Text(
                        'Session alerts dispatched: ${vm.syslogAlertsSent}',
                        style: TextStyle(
                          fontSize: 10.5,
                          fontFamily: 'monospace',
                          color: AppTheme.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
                if (_testFeedback != null) ...[
                  const SizedBox(height: 10),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                    decoration: BoxDecoration(
                      color: (_testSuccess ? AppTheme.success : AppTheme.error)
                          .withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(
                        color: (_testSuccess ? AppTheme.success : AppTheme.error)
                            .withValues(alpha: 0.5),
                      ),
                    ),
                    child: Text(
                      _testFeedback!,
                      style: TextStyle(
                        fontSize: 11.5,
                        color: _testSuccess ? AppTheme.success : AppTheme.error,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
      actions: [
        OutlinedButton.icon(
          onPressed: _sendingTest ? null : _sendTestAlert,
          icon: const Icon(Icons.send_outlined, size: 14),
          label: Text(_sendingTest ? 'Sending...' : 'Send Test Alert'),
        ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _save,
          child: const Text('Save'),
        ),
      ],
    );
  }
}

class _TriggerRow extends StatelessWidget {
  final String severity;
  final String description;

  const _TriggerRow(this.severity, this.description);

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 3),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 84,
            child: Text(
              severity,
              style: TextStyle(
                fontSize: 10.5,
                fontWeight: FontWeight.w600,
                fontFamily: 'monospace',
                color: AppTheme.textPrimary,
              ),
            ),
          ),
          Expanded(
            child: Text(
              description,
              style: TextStyle(fontSize: 10.5, color: AppTheme.textSecondary),
            ),
          ),
        ],
      ),
    );
  }
}
