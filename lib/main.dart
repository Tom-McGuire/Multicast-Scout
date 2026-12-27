import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:network_suite_shared/network_suite_shared.dart';
import 'package:provider/provider.dart';

import 'cli/multicast_scout_cli_runner.dart';
import 'data/services/storage/suite_theme_sync_service.dart';
import 'domain/models/launch_adapter_config.dart';
import 'ui/features/dashboard/view_models/igmp_tester_view_model.dart';
import 'ui/features/dashboard/views/igmp_tester_home_screen.dart';
import 'ui/theme/app_theme.dart';

String? _readLaunchOption(List<String> args, String flag) {
  final prefix = '$flag=';
  for (var i = 0; i < args.length; i++) {
    final arg = args[i];
    if (arg == flag && i + 1 < args.length) {
      final v = args[i + 1].trim();
      return v.isEmpty ? null : v;
    }
    if (arg.startsWith(prefix)) {
      final v = arg.substring(prefix.length).trim();
      return v.isEmpty ? null : v;
    }
  }
  return null;
}

Future<void> main(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();

  final dataDir = _readLaunchOption(args, '--data-dir');
  if (dataDir != null) {
    SuitePaths.setDataDirOverride(dataDir);
  }

  try {
    await SharedDeviceDatabase.instance.init();
  } catch (_) {}
  try {
    await SharedLogDatabase.instance.init();
  } catch (_) {}

  final initialMode = await SuiteThemeSyncService.getThemeMode();
  AppTheme.applyThemeMode(initialMode);

  final launchAdapterConfig = LaunchAdapterConfig.fromArgs(args);
  final viewModel = IgmpTesterViewModel(
    launchAdapterConfig: launchAdapterConfig,
  );

  final noControlServer = args.contains('--no-control-server');
  SuiteControlServer? controlServer;
  if (!noControlServer) {
    final portRaw = _readLaunchOption(args, '--control-port');
    final controlPort =
        int.tryParse(portRaw ?? '') ?? SuiteControlPorts.multicastScout;
    final controlHost = _readLaunchOption(args, '--control-host') ?? '127.0.0.1';
    final token =
        _readLaunchOption(args, '--control-token') ??
        Platform.environment['SCOUT_CONTROL_TOKEN'];

    controlServer = SuiteControlServer(
      appId: 'multicast-scout',
      version: MulticastScoutCliRunner.cliVersion,
      port: controlPort,
      host: controlHost,
      mode: 'gui',
      authToken: token,
      runtimeRegistry: SuiteRuntimeRegistry(dataDirOverride: dataDir),
      onStatus: () => {
        'running': true,
        'isSenderRunning': viewModel.isSenderRunning,
        'isReceiverRunning': viewModel.isReceiverRunning,
        'isSnifferRunning': viewModel.isSnifferRunning,
        'isFloodingScanRunning': viewModel.isFloodingScanRunning,
        'isDemoMode': viewModel.isDemoMode,
        'selectedInterface': viewModel.selectedInterface?.name,
        'selectedInterfaceIp': viewModel.selectedInterface?.ip,
        'txStreamsCount': viewModel.senderConfig.streams.length,
        'rxStreamsCount': viewModel.receiverConfig.streams.length,
        'gapsCount': viewModel.gaps.length,
        'igmpEventsCount': viewModel.igmpEvents.length,
        'querierIp': viewModel.querierStatus.querierIp,
        'querierVersion': viewModel.querierStatus.querierVersion.label,
        'querierHealth': viewModel.querierStatus.health.name,
      },
      onCapabilities: () => {
        'appId': 'multicast-scout',
        'version': MulticastScoutCliRunner.cliVersion,
        'modes': const ['gui', 'headless', 'connect'],
        'actions': const [
          'start-all',
          'stop-all',
          'clear',
          'demo-start',
          'demo-end',
        ],
      },
      onAction: (actionName, params) async {
        switch (actionName) {
          case 'start-all':
            await viewModel.startAll();
            return {
              'started': true,
              'isSenderRunning': viewModel.isSenderRunning,
              'isReceiverRunning': viewModel.isReceiverRunning,
            };
          case 'stop-all':
            await viewModel.stopAll();
            return {'stopped': true};
          case 'clear':
            viewModel.clearGaps();
            viewModel.clearIgmpLogs();
            viewModel.clearLeaveLatencyResults();
            return {'cleared': true};
          case 'demo-start':
            viewModel.startDemoWalkthrough();
            return {'isDemoMode': viewModel.isDemoMode};
          case 'demo-end':
            viewModel.endDemoWalkthrough();
            return {'isDemoMode': viewModel.isDemoMode};
          default:
            throw UnsupportedError('Unknown action "$actionName".');
        }
      },
      onResults: () => {
        'senderStats': {
          'packetsSent': viewModel.senderStats.packetsSent,
          'bytesSent': viewModel.senderStats.bytesSent,
          'currentPps': viewModel.senderStats.currentPps,
          'currentBitrateMbps': viewModel.senderStats.currentBitrateMbps,
        },
        'receiverStats': {
          'packetsReceived': viewModel.receiverStats.packetsReceived,
          'expectedPackets': viewModel.receiverStats.expectedPackets,
          'packetsLost': viewModel.receiverStats.packetsLost,
          'lossRatePercent': viewModel.receiverStats.lossRatePercent,
          'totalGaps': viewModel.receiverStats.totalGaps,
          'maxGapDurationMs': viewModel.receiverStats.maxGapDurationMs,
          'jitterMs': viewModel.receiverStats.jitterMs,
          'observedDscp':
              viewModel.receiverStats.receivedDscp ??
              viewModel.receiverStats.packetHintDscp,
          'leaveLatencyMs': viewModel.lastLeaveLatency?.leaveLatencyMs,
        },
        'querierStatus': {
          'querierIp': viewModel.querierStatus.querierIp,
          'querierVersion': viewModel.querierStatus.querierVersion.label,
          'health': viewModel.querierStatus.health.name,
        },
        'gapsCount': viewModel.gaps.length,
        'floodedCount': viewModel.floodedStreamEntries.length,
      },
      onShutdown: () async {
        await viewModel.stopAll();
        await controlServer?.stop();
        unawaited(
          Future<void>.delayed(const Duration(milliseconds: 100), () {
            exit(0);
          }),
        );
      },
    );

    try {
      await controlServer.start();
    } catch (e) {
      debugPrint('SuiteControlServer could not bind on port $controlPort: $e');
      controlServer = null;
    }
  }

  runApp(
    IgmpTesterApp(
      viewModel: viewModel,
      launchAdapterConfig: launchAdapterConfig,
      onBeforeAppExit: () async {
        await controlServer?.stop();
      },
    ),
  );
}

class IgmpTesterApp extends StatefulWidget {
  final IgmpTesterViewModel? viewModel;
  final LaunchAdapterConfig? launchAdapterConfig;
  final Future<String> Function()? themeModeLoader;
  final Stream<void>? themeChangeStream;
  final bool enableExternalThemeWatch;
  final Future<void> Function()? onBeforeAppExit;

  const IgmpTesterApp({
    super.key,
    this.viewModel,
    this.launchAdapterConfig,
    this.themeModeLoader,
    this.themeChangeStream,
    this.enableExternalThemeWatch = true,
    this.onBeforeAppExit,
  });

  @override
  State<IgmpTesterApp> createState() => _IgmpTesterAppState();
}

class _IgmpTesterAppState extends State<IgmpTesterApp> {
  late String _themeMode;
  StreamSubscription<void>? _dbSub;
  StreamSubscription<void>? _externalWatchSub;

  @override
  void initState() {
    super.initState();
    _themeMode = AppTheme.themeMode;
    _syncTheme();
    _dbSub = (widget.themeChangeStream ??
            SharedDeviceDatabase.instance.onDatabaseChanged)
        .listen((_) => _syncTheme());
    if (widget.enableExternalThemeWatch && widget.themeChangeStream == null) {
      try {
        _externalWatchSub =
            SuiteThemeSyncService.watchExternalChanges().listen((_) => _syncTheme());
      } catch (_) {}
    }
  }

  Future<void> _syncTheme() async {
    final mode =
        await (widget.themeModeLoader ?? SuiteThemeSyncService.getThemeMode)();
    if (mounted && mode != _themeMode) {
      setState(() {
        _themeMode = mode;
        AppTheme.applyThemeMode(mode);
      });
    }
  }

  @override
  void dispose() {
    _dbSub?.cancel();
    _externalWatchSub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final app = MaterialApp(
      title: 'Multicast Scout',
      debugShowCheckedModeBanner: false,
      themeMode: AppTheme.isDark ? ThemeMode.dark : ThemeMode.light,
      theme: AppTheme.lightTheme(),
      darkTheme: AppTheme.darkTheme(),
      themeAnimationDuration: Duration.zero,
      home: KeyedSubtree(
        key: ValueKey(_themeMode),
        child: IgmpTesterHomeScreen(onBeforeAppExit: widget.onBeforeAppExit),
      ),
    );

    if (widget.viewModel != null) {
      return ChangeNotifierProvider<IgmpTesterViewModel>.value(
        value: widget.viewModel!,
        child: app,
      );
    }

    return ChangeNotifierProvider(
      create: (_) =>
          IgmpTesterViewModel(launchAdapterConfig: widget.launchAdapterConfig),
      child: app,
    );
  }
}
