import 'dart:async';
import 'dart:io';

import 'package:network_suite_shared/network_suite_shared_core.dart';

import '../data/services/igmp/igmp_querier_watchdog.dart';
import '../data/services/igmp/igmp_query_sniffer.dart';
import '../data/services/multicast/flooding_scanner_service.dart';
import '../data/services/multicast/multicast_receiver_service.dart';
import '../data/services/multicast/multicast_sender_service.dart';
import '../data/services/network/network_interface_service.dart';
import '../domain/models/dscp_preset.dart';
import '../domain/models/flooded_stream_entry.dart';
import '../domain/models/igmp_query_event.dart';
import '../domain/models/multicast_config.dart';
import '../domain/models/multicast_gap_event.dart';
import '../domain/models/multicast_stats.dart';
import '../domain/models/network_interface_info.dart';

/// Pure-Dart CLI runner for `multicast_scout_cli` (zero Flutter imports).
class MulticastScoutCliRunner extends SuiteCliRunner {
  static const String cliVersion = '0.7.1-Beta';

  MulticastScoutCliRunner({
    NetworkInterfaceService? interfaceService,
    MulticastReceiverService Function()? receiverServiceFactory,
    MulticastSenderService Function()? senderServiceFactory,
    FloodingScannerService Function()? floodingScannerFactory,
    IgmpQuerySnifferService Function()? snifferServiceFactory,
    this.runtimeRegistry,
    super.outSink,
    super.errSink,
    super.hasTerminal,
    super.environment,
    super.onShutdown,
  }) : _interfaceService = interfaceService ?? NetworkInterfaceService(),
       _receiverServiceFactory =
           receiverServiceFactory ?? MulticastReceiverService.new,
       _senderServiceFactory =
           senderServiceFactory ?? MulticastSenderService.new,
       _floodingScannerFactory =
           floodingScannerFactory ?? FloodingScannerService.new,
       _snifferServiceFactory =
           snifferServiceFactory ?? IgmpQuerySnifferService.new,
       super(
         appId: 'multicast-scout',
         appName: 'Multicast Scout',
         version: cliVersion,
         executableName: 'multicast_scout_cli',
         description:
             'Headless & GUI-connected IGMP/Multicast transmitter, receiver, flooding scanner, and querier watchdog worker.',
         defaultControlPort: SuiteControlPorts.multicastScout,
         supportedModes: const ['headless', 'connect'],
       ) {
    addCommand(_AdaptersCommand());
    addCommand(_RxCommand());
    addCommand(_TxCommand());
    addCommand(_ScanFloodingCommand());
    addCommand(_QuerierWatchCommand());
    addCommand(_GuiCommand());
  }

  final NetworkInterfaceService _interfaceService;
  final MulticastReceiverService Function() _receiverServiceFactory;
  final MulticastSenderService Function() _senderServiceFactory;
  final FloodingScannerService Function() _floodingScannerFactory;
  final IgmpQuerySnifferService Function() _snifferServiceFactory;
  final SuiteRuntimeRegistry? runtimeRegistry;

  NetworkInterfaceService get interfaceService => _interfaceService;
  MulticastReceiverService createReceiverService() => _receiverServiceFactory();
  MulticastSenderService createSenderService() => _senderServiceFactory();
  FloodingScannerService createFloodingScanner() => _floodingScannerFactory();
  IgmpQuerySnifferService createSnifferService() => _snifferServiceFactory();

  SuiteControlClient resolveControlClient() {
    return SuiteControlClient.resolve(
      appIdOrAlias: appId,
      hostOverride: controlHost,
      portOverride: controlPortOption,
      tokenOverride: controlToken,
      runtimeRegistry: runtimeRegistry ?? SuiteRuntimeRegistry(),
      timeout: timeoutDuration ?? const Duration(seconds: 5),
    );
  }

  /// Resolves an adapter from `--adapter-ip` / `--adapter-name` (command-level
  /// or global flags) and returns both metadata and raw [NetworkInterface].
  Future<({NetworkInterfaceInfo? info, NetworkInterface? raw, bool isLoopback})>
  resolveAdapter({String? adapterIpOverride, String? adapterNameOverride}) async {
    final targetIp =
        (adapterIpOverride?.trim().isNotEmpty == true
            ? adapterIpOverride!.trim()
            : adapterIp?.trim()) ??
        '';
    final targetName =
        (adapterNameOverride?.trim().isNotEmpty == true
            ? adapterNameOverride!.trim()
            : adapterName?.trim()) ??
        '';

    final available = await _interfaceService.getAvailableInterfaces();
    NetworkInterfaceInfo? selected;

    if (targetIp.isNotEmpty) {
      for (final iface in available) {
        if (iface.ip == targetIp) {
          selected = iface;
          break;
        }
      }
      if (selected == null && targetIp == '127.0.0.1') {
        selected = const NetworkInterfaceInfo(
          name: 'lo',
          ip: '127.0.0.1',
          subnetMask: '255.0.0.0',
          prefixLength: 8,
        );
      }
    }

    if (selected == null && targetName.isNotEmpty) {
      final lower = targetName.toLowerCase();
      for (final iface in available) {
        if (iface.name.toLowerCase() == lower) {
          selected = iface;
          break;
        }
      }
    }

    final raw = selected != null
        ? _interfaceService.findRawInterface(selected)
        : null;
    final isLoopback =
        targetIp == '127.0.0.1' ||
        (selected?.ip.startsWith('127.') ?? false);
    return (info: selected, raw: raw, isLoopback: isLoopback);
  }
}

Duration? _parseDurationSeconds(String? raw, {required double defaultSec}) {
  if (raw == null || raw.trim().isEmpty) {
    return Duration(milliseconds: (defaultSec * 1000).round());
  }
  final parsed = double.tryParse(raw.trim());
  if (parsed == null || parsed <= 0 || !parsed.isFinite) return null;
  return Duration(milliseconds: (parsed * 1000).round().clamp(1, 86400000));
}

Map<String, dynamic> _gapToJson(MulticastGapEvent g) => {
  'id': g.id,
  'sessionId': g.sessionId,
  'streamName': g.streamName,
  'groupAddress': g.groupAddress,
  'port': g.port,
  'timestampUtc': g.timestamp.toUtc().toIso8601String(),
  'startSeq': g.startSeq,
  'endSeq': g.endSeq,
  'missingPackets': g.missingPackets,
  'gapDurationMs': g.gapDurationMs,
};

Map<String, dynamic> _floodedToJson(FloodedStreamEntry e) => {
  'groupIp': e.groupIp,
  'destinationPort': e.destinationPort,
  'sourceIp': e.sourceIp,
  'detectedProtocol': e.detectedProtocol,
  'protocolDetail': e.protocolDetail,
  'packetCount': e.packetCount,
  'bytesReceived': e.bytesReceived,
  'estimatedBitrateBps': e.estimatedBitrateBps,
  'bitrateMbps': e.estimatedBitrateBps / 1000000.0,
  'firstSeenUtc': e.firstSeen.toUtc().toIso8601String(),
  'lastSeenUtc': e.lastSeen.toUtc().toIso8601String(),
};

class _AdaptersCommand extends SuiteCliCommand {
  @override
  String get name => 'adapters';

  @override
  String get description =>
      'List local IPv4 network adapters available for multicast streaming.';

  @override
  Future<int> run() async {
    final cli = suiteRunner as MulticastScoutCliRunner;
    final adapters = await cli.interfaceService.getAvailableInterfaces();
    final rows = adapters
        .map(
          (a) => {
            'name': a.name,
            'ip': a.ip,
            'subnetMask': a.subnetMask,
            'prefixLength': a.prefixLength,
            'isLoopback': a.ip.startsWith('127.'),
          },
        )
        .toList();

    return emitSuccess({'count': rows.length, 'adapters': rows});
  }
}

class _RxCommand extends SuiteCliCommand {
  _RxCommand() {
    argParser
      ..addOption(
        'group',
        help: 'Multicast IPv4 group address to join (224.0.0.0-239.255.255.255).',
      )
      ..addOption('port', defaultsTo: '5004', help: 'UDP destination port.')
      ..addOption(
        'duration',
        defaultsTo: '5',
        help: 'Receive window duration in seconds.',
      )
      ..addOption(
        'adapter-ip',
        help: 'Local IPv4 interface address (use 127.0.0.1 for loopback E2E).',
      )
      ..addOption(
        'igmp-version',
        allowed: const ['2', '3'],
        defaultsTo: '3',
        help: 'Expected IGMP version (2 or 3).',
      )
      ..addOption(
        'source-ip',
        help: 'Optional IGMPv3 SSM source IPv4 filter.',
      )
      ..addFlag(
        'passive',
        negatable: false,
        help: 'Listen in raw UDP passive mode (bypass IGMPTEST sequence checks).',
      )
      ..addFlag(
        'measure-leave',
        negatable: false,
        help: 'Measure IGMP Fast-Leave prune latency after the receive window.',
      );
  }

  @override
  String get name => 'rx';

  @override
  String get description =>
      'Join a multicast group, collect IGMPTEST continuity/DSCP telemetry, and optionally measure leave latency.';

  @override
  Future<int> run() async {
    final cli = suiteRunner as MulticastScoutCliRunner;
    final group = (argResults?['group'] as String?)?.trim() ?? '';
    if (!MulticastStreamConfig.isValidMulticastIpv4(group)) {
      return emitFailure(
        exitCode: SuiteExitCode.usageError,
        code: 'INVALID_GROUP',
        message:
            'Missing or invalid --group "$group". Must be an IPv4 multicast address (224.0.0.0-239.255.255.255).',
      );
    }

    final port = int.tryParse((argResults?['port'] as String?) ?? '');
    if (port == null || port < 1 || port > 65535) {
      return emitFailure(
        exitCode: SuiteExitCode.usageError,
        code: 'INVALID_PORT',
        message: 'Invalid --port value. Expected 1..65535.',
      );
    }

    final duration = _parseDurationSeconds(
      argResults?['duration'] as String?,
      defaultSec: 5,
    );
    if (duration == null) {
      return emitFailure(
        exitCode: SuiteExitCode.usageError,
        code: 'INVALID_DURATION',
        message: 'Invalid --duration value. Expected a positive number of seconds.',
      );
    }

    final igmpVersion = int.parse((argResults?['igmp-version'] as String?) ?? '3');
    final sourceIp = (argResults?['source-ip'] as String?)?.trim();
    final isPassive = (argResults?['passive'] as bool?) ?? false;
    final measureLeave = (argResults?['measure-leave'] as bool?) ?? false;

    final adapter = await cli.resolveAdapter(
      adapterIpOverride: argResults?['adapter-ip'] as String?,
    );
    final enableLoopback = true;

    final streamConfig = MulticastReceiverStreamConfig(
      id: 'cli_rx_1',
      name: 'CLI Rx $group:$port',
      groupAddress: group,
      port: port,
      enabled: true,
      joinGroup: true,
      joinMode: (sourceIp != null && sourceIp.isNotEmpty)
          ? IgmpJoinMode.ssm
          : IgmpJoinMode.asm,
      sourceFilterIp: (sourceIp != null && sourceIp.isNotEmpty) ? sourceIp : null,
    );

    final receiver = cli.createReceiverService();
    final sniffer = cli.createSnifferService();
    final watchdog = IgmpQuerierWatchdog();
    StreamSubscription<IgmpQueryEvent>? snifferSub;

    try {
      // Best-effort background querier detection if tshark is installed
      final tsharkPath = await sniffer.findTSharkPath();
      if (tsharkPath != null && !adapter.isLoopback) {
        snifferSub = sniffer.queryStream.listen(watchdog.recordQuery);
        await sniffer.start(iface: adapter.info);
      }

      await receiver.startStream(
        streamConfig: streamConfig,
        rawInterface: adapter.raw,
        enableLoopback: enableLoopback,
        passiveListenOnly: false,
        trafficMode: isPassive
            ? ReceiverTrafficMode.passiveRawUdp
            : ReceiverTrafficMode.testStream,
      );

      await Future<void>.delayed(duration);

      receiver.flushStats();
      final stats = receiver.currentStreamStats[streamConfig.id] ??
          receiver.currentStats;
      final gaps = List<MulticastGapEvent>.of(receiver.gaps);

      LeaveLatencyResult? leaveResult;
      if (measureLeave) {
        leaveResult = await receiver.leaveStreamWithMeasurement(streamConfig.id);
      } else {
        await receiver.stopStream(streamConfig.id);
      }

      await snifferSub?.cancel();
      await sniffer.stop();

      final qStatus = watchdog.currentStatus;
      final observedDscp = stats.receivedDscp ?? stats.packetHintDscp;

      return emitSuccess({
        'group': group,
        'port': port,
        'durationSec': duration.inMilliseconds / 1000.0,
        'igmpVersion': igmpVersion,
        'passiveMode': isPassive,
        'adapterName': adapter.info?.name,
        'adapterIp': adapter.info?.ip ?? (argResults?['adapter-ip'] as String?),
        'loopbackEnabled': enableLoopback,
        'packetsReceived': stats.packetsReceived,
        'expectedPackets': stats.expectedPackets,
        'gapsDetected': stats.totalGaps,
        'droppedSequenceCount': stats.packetsLost,
        'lossRatePercent': stats.lossRatePercent,
        'outOfOrderPackets': stats.outOfOrderPackets,
        'duplicatePackets': stats.duplicatePackets,
        'maxGapDurationMs': stats.maxGapDurationMs,
        'avgGapDurationMs': stats.avgGapDurationMs,
        'currentPps': stats.currentPps,
        'currentBitrateMbps': stats.currentBitrateMbps,
        'jitterMs': stats.jitterMs,
        'lastSourceIp': stats.lastSourceIp,
        'observedDscp': observedDscp,
        'receivedTosByte': stats.receivedTosByte,
        'dscpTransitStatus': stats.dscpTransitStatus.name,
        'querierIp': qStatus.querierIp,
        'querierVersion': qStatus.querierVersion.label,
        'leaveLatencyMs': leaveResult?.leaveLatencyMs,
        'fastLeaveStatus': leaveResult?.status.label,
        'gaps': gaps.map(_gapToJson).toList(),
      });
    } catch (e) {
      return emitFailure(
        exitCode: SuiteExitCode.runtimeError,
        code: 'RX_FAILED',
        message: 'Multicast Rx failed for $group:$port: $e',
      );
    } finally {
      await snifferSub?.cancel();
      await sniffer.stop();
      sniffer.dispose();
      watchdog.dispose();
      await receiver.stop();
      receiver.dispose();
    }
  }
}

class _TxCommand extends SuiteCliCommand {
  _TxCommand() {
    argParser
      ..addOption(
        'group',
        help: 'Multicast IPv4 destination group (224.0.0.0-239.255.255.255).',
      )
      ..addOption('port', defaultsTo: '5004', help: 'UDP destination port.')
      ..addOption(
        'duration',
        defaultsTo: '5',
        help: 'Transmit duration in seconds.',
      )
      ..addOption('pps', defaultsTo: '50', help: 'Packets per second (1-5000).')
      ..addOption(
        'payload-bytes',
        defaultsTo: '512',
        help: 'Packet payload size in bytes (56-1472).',
      )
      ..addOption('ttl', defaultsTo: '16', help: 'Multicast TTL hops (1-255).')
      ..addOption(
        'dscp',
        defaultsTo: '0',
        help: 'DSCP codepoint (e.g. 0, 10, 34, 46, 48).',
      )
      ..addOption(
        'adapter-ip',
        help: 'Local IPv4 interface address (use 127.0.0.1 for loopback E2E).',
      );
  }

  @override
  String get name => 'tx';

  @override
  String get description =>
      'Transmit framed IGMPTEST multicast packets with configurable rate, payload, TTL, and DSCP.';

  @override
  Future<int> run() async {
    final cli = suiteRunner as MulticastScoutCliRunner;
    final group = (argResults?['group'] as String?)?.trim() ?? '';
    if (!MulticastStreamConfig.isValidMulticastIpv4(group)) {
      return emitFailure(
        exitCode: SuiteExitCode.usageError,
        code: 'INVALID_GROUP',
        message:
            'Missing or invalid --group "$group". Must be an IPv4 multicast address.',
      );
    }

    final port = int.tryParse((argResults?['port'] as String?) ?? '');
    if (port == null || port < 1 || port > 65535) {
      return emitFailure(
        exitCode: SuiteExitCode.usageError,
        code: 'INVALID_PORT',
        message: 'Invalid --port value. Expected 1..65535.',
      );
    }

    final duration = _parseDurationSeconds(
      argResults?['duration'] as String?,
      defaultSec: 5,
    );
    if (duration == null) {
      return emitFailure(
        exitCode: SuiteExitCode.usageError,
        code: 'INVALID_DURATION',
        message: 'Invalid --duration value. Expected a positive number of seconds.',
      );
    }

    final pps = int.tryParse((argResults?['pps'] as String?) ?? '');
    if (pps == null || pps < 1 || pps > 5000) {
      return emitFailure(
        exitCode: SuiteExitCode.usageError,
        code: 'INVALID_PPS',
        message: 'Invalid --pps value. Expected 1..5000.',
      );
    }

    final payloadBytes = int.tryParse(
      (argResults?['payload-bytes'] as String?) ?? '',
    );
    if (payloadBytes == null || payloadBytes < 56 || payloadBytes > 1472) {
      return emitFailure(
        exitCode: SuiteExitCode.usageError,
        code: 'INVALID_PAYLOAD',
        message: 'Invalid --payload-bytes value. Expected 56..1472.',
      );
    }

    final ttl = int.tryParse((argResults?['ttl'] as String?) ?? '');
    if (ttl == null || ttl < 1 || ttl > 255) {
      return emitFailure(
        exitCode: SuiteExitCode.usageError,
        code: 'INVALID_TTL',
        message: 'Invalid --ttl value. Expected 1..255.',
      );
    }

    final dscpCode = int.tryParse((argResults?['dscp'] as String?) ?? '');
    final dscpPreset =
        dscpCode != null ? DscpPreset.tryFromDscpValue(dscpCode) : null;
    if (dscpCode == null || dscpPreset == null) {
      return emitFailure(
        exitCode: SuiteExitCode.usageError,
        code: 'INVALID_DSCP',
        message:
            'Unsupported --dscp value "${argResults?['dscp']}". Supported values: '
            '${DscpPreset.values.map((p) => p.dscpValue).join(', ')}.',
      );
    }

    final adapter = await cli.resolveAdapter(
      adapterIpOverride: argResults?['adapter-ip'] as String?,
    );
    const enableLoopback = true;

    final streamConfig = MulticastStreamConfig(
      id: 'cli_tx_1',
      name: 'CLI Tx $group:$port',
      groupAddress: group,
      port: port,
      packetsPerSecond: pps,
      packetSizeBytes: payloadBytes,
      ttl: ttl,
      dscpPreset: dscpPreset,
      enabled: true,
    );

    final sender = cli.createSenderService();
    try {
      await sender.startStream(
        streamConfig: streamConfig,
        rawInterface: adapter.raw,
        enableLoopback: enableLoopback,
      );
      await Future<void>.delayed(duration);

      sender.flushStats();
      final stats = sender.currentStreamStats[streamConfig.id] ??
          sender.currentStats;
      await sender.stopStream(streamConfig.id);

      return emitSuccess({
        'group': group,
        'port': port,
        'durationSec': duration.inMilliseconds / 1000.0,
        'pps': pps,
        'payloadBytes': payloadBytes,
        'ttl': ttl,
        'dscp': dscpPreset.dscpValue,
        'dscpPreset': dscpPreset.shortLabel,
        'dscpSocketApplied': stats.dscpSocketApplied,
        'dscpWarning': stats.dscpWarning,
        'adapterName': adapter.info?.name,
        'adapterIp': adapter.info?.ip ?? (argResults?['adapter-ip'] as String?),
        'loopbackEnabled': enableLoopback,
        'sessionId': stats.activeSessionId,
        'packetsSent': stats.packetsSent,
        'bytesSent': stats.bytesSent,
        'currentPps': stats.currentPps,
        'currentBitrateMbps': stats.currentBitrateMbps,
      });
    } catch (e) {
      return emitFailure(
        exitCode: SuiteExitCode.runtimeError,
        code: 'TX_FAILED',
        message: 'Multicast Tx failed for $group:$port: $e',
      );
    } finally {
      await sender.stop();
      sender.dispose();
    }
  }
}

class _ScanFloodingCommand extends SuiteCliCommand {
  _ScanFloodingCommand() {
    argParser
      ..addOption(
        'duration',
        defaultsTo: '5',
        help: 'Flooding scan duration in seconds.',
      )
      ..addOption(
        'adapter-ip',
        help: 'Local IPv4 interface address.',
      )
      ..addOption(
        'ports',
        help: 'Comma-separated UDP ports to monitor (e.g. 5568,6454,5004).',
      );
  }

  @override
  String get name => 'scan-flooding';

  @override
  String get description =>
      'Scan for unjoined / flooded multicast streams without sending IGMP Joins.';

  @override
  Future<int> run() async {
    final cli = suiteRunner as MulticastScoutCliRunner;
    final duration = _parseDurationSeconds(
      argResults?['duration'] as String?,
      defaultSec: 5,
    );
    if (duration == null) {
      return emitFailure(
        exitCode: SuiteExitCode.usageError,
        code: 'INVALID_DURATION',
        message: 'Invalid --duration value. Expected a positive number of seconds.',
      );
    }

    var ports = FloodingScannerService.defaultPorts;
    final rawPorts = (argResults?['ports'] as String?)?.trim();
    if (rawPorts != null && rawPorts.isNotEmpty) {
      final parsed = <int>[];
      for (final token in rawPorts.split(',')) {
        final p = int.tryParse(token.trim());
        if (p == null || p < 1 || p > 65535) {
          return emitFailure(
            exitCode: SuiteExitCode.usageError,
            code: 'INVALID_PORTS',
            message: 'Invalid port "$token" in --ports.',
          );
        }
        parsed.add(p);
      }
      if (parsed.isNotEmpty) ports = parsed;
    }

    final adapter = await cli.resolveAdapter(
      adapterIpOverride: argResults?['adapter-ip'] as String?,
    );
    final ifaceAddr = adapter.info != null
        ? InternetAddress.tryParse(adapter.info!.ip)
        : null;

    final scanner = cli.createFloodingScanner();
    final sniffer = cli.createSnifferService();
    try {
      final tsharkPath = await sniffer.findTSharkPath();
      await scanner.startScan(
        ports: ports,
        duration: duration,
        interfaceAddress: ifaceAddr,
        interfaceName: adapter.info?.name,
        tsharkPath: tsharkPath,
      );

      // Wait until scan completes or duration elapses
      final deadline = DateTime.now().add(duration + const Duration(milliseconds: 250));
      while (scanner.isScanning && DateTime.now().isBefore(deadline)) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
      if (scanner.isScanning) {
        await scanner.stopScan();
      }

      final entries = scanner.entries;
      return emitSuccess({
        'durationSec': duration.inMilliseconds / 1000.0,
        'adapterName': adapter.info?.name,
        'adapterIp': adapter.info?.ip ?? (argResults?['adapter-ip'] as String?),
        'scanMode': scanner.activeScanMode.name,
        'monitoredPorts': ports,
        'captureNotice': scanner.captureNotice,
        'floodedCount': entries.length,
        'streams': entries.map(_floodedToJson).toList(),
      });
    } catch (e) {
      return emitFailure(
        exitCode: SuiteExitCode.runtimeError,
        code: 'SCAN_FLOODING_FAILED',
        message: 'Flooding scan failed: $e',
      );
    } finally {
      await scanner.stopScan();
      scanner.dispose();
      sniffer.dispose();
    }
  }
}

class _QuerierWatchCommand extends SuiteCliCommand {
  _QuerierWatchCommand() {
    argParser
      ..addOption(
        'duration',
        defaultsTo: '5',
        help: 'Observation window in seconds.',
      )
      ..addOption(
        'adapter-ip',
        help: 'Local IPv4 interface address to sniff for IGMP queries.',
      );
  }

  @override
  String get name => 'querier-watch';

  @override
  String get description =>
      'Sniff live IGMP queries via TShark and report active Querier health/version.';

  @override
  Future<int> run() async {
    final cli = suiteRunner as MulticastScoutCliRunner;
    final duration = _parseDurationSeconds(
      argResults?['duration'] as String?,
      defaultSec: 5,
    );
    if (duration == null) {
      return emitFailure(
        exitCode: SuiteExitCode.usageError,
        code: 'INVALID_DURATION',
        message: 'Invalid --duration value. Expected a positive number of seconds.',
      );
    }

    final adapter = await cli.resolveAdapter(
      adapterIpOverride: argResults?['adapter-ip'] as String?,
    );

    final sniffer = cli.createSnifferService();
    final watchdog = IgmpQuerierWatchdog();
    StreamSubscription<IgmpQueryEvent>? sub;

    try {
      final tsharkPath = await sniffer.findTSharkPath();
      if (tsharkPath == null) {
        return emitFailure(
          exitCode: SuiteExitCode.missingDependency,
          code: 'TSHARK_MISSING',
          message: 'tshark executable not found. Install Wireshark to monitor IGMP queries.',
        );
      }

      sub = sniffer.queryStream.listen(watchdog.recordQuery);
      watchdog.start();
      final started = await sniffer.start(iface: adapter.info);
      if (!started) {
        return emitFailure(
          exitCode: SuiteExitCode.runtimeError,
          code: 'SNIFFER_START_FAILED',
          message: sniffer.lastError ?? 'Failed to start IGMP query sniffer.',
        );
      }

      await Future<void>.delayed(duration);
      await sniffer.stop();

      final status = watchdog.currentStatus;
      final events = sniffer.events;

      return emitSuccess({
        'durationSec': duration.inMilliseconds / 1000.0,
        'adapterName': adapter.info?.name,
        'adapterIp': adapter.info?.ip ?? (argResults?['adapter-ip'] as String?),
        'tsharkPath': tsharkPath,
        'querierIp': status.querierIp,
        'querierVersion': status.querierVersion.label,
        'querierHealth': status.health.name,
        'secondsSinceLastQuery': status.secondsSinceLastQuery,
        'statusMessage': status.statusMessage,
        'eventCount': events.length,
        'events': events.map((e) => e.toMap()).toList(),
      });
    } catch (e) {
      return emitFailure(
        exitCode: SuiteExitCode.runtimeError,
        code: 'QUERIER_WATCH_FAILED',
        message: 'Querier watch failed: $e',
      );
    } finally {
      await sub?.cancel();
      await sniffer.stop();
      sniffer.dispose();
      watchdog.dispose();
    }
  }
}

class _GuiCommand extends SuiteCliCommand {
  _GuiCommand() {
    addSubcommand(_GuiStatusCommand());
    addSubcommand(_GuiResultsCommand());
    addSubcommand(_GuiShutdownCommand());
  }

  @override
  String get name => 'gui';

  @override
  String get description =>
      'Inspect or control a running Multicast Scout GUI via SuiteControlServer (port 44103).';
}

class _GuiStatusCommand extends SuiteCliCommand {
  @override
  String get name => 'status';

  @override
  String get description => 'Query GET /status on the running GUI.';

  @override
  Future<int> run() async {
    final cli = suiteRunner as MulticastScoutCliRunner;
    final res = await cli.resolveControlClient().getStatus();
    if (!res.ok) {
      return emitFailure(
        exitCode: SuiteExitCode.runtimeError,
        code: res.error?.code ?? 'STATUS_FAILED',
        message: res.error?.message ?? 'GUI status request failed.',
      );
    }
    return emitSuccess(res.data);
  }
}

class _GuiResultsCommand extends SuiteCliCommand {
  @override
  String get name => 'results';

  @override
  String get description => 'Query GET /results on the running GUI.';

  @override
  Future<int> run() async {
    final cli = suiteRunner as MulticastScoutCliRunner;
    final res = await cli.resolveControlClient().getResults();
    if (!res.ok) {
      return emitFailure(
        exitCode: SuiteExitCode.runtimeError,
        code: res.error?.code ?? 'RESULTS_FAILED',
        message: res.error?.message ?? 'GUI results request failed.',
      );
    }
    return emitSuccess(res.data);
  }
}

class _GuiShutdownCommand extends SuiteCliCommand {
  @override
  String get name => 'shutdown';

  @override
  String get description => 'Request graceful shutdown via POST /shutdown.';

  @override
  Future<int> run() async {
    final cli = suiteRunner as MulticastScoutCliRunner;
    final res = await cli.resolveControlClient().shutdown();
    if (!res.ok) {
      return emitFailure(
        exitCode: SuiteExitCode.runtimeError,
        code: res.error?.code ?? 'SHUTDOWN_FAILED',
        message: res.error?.message ?? 'GUI shutdown request failed.',
      );
    }
    return emitSuccess(res.data);
  }
}
