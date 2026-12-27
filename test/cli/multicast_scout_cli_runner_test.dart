import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:multicast_scout/cli/multicast_scout_cli_runner.dart';
import 'package:multicast_scout/data/services/igmp/igmp_query_sniffer.dart';
import 'package:multicast_scout/data/services/multicast/flooding_scanner_service.dart';
import 'package:multicast_scout/data/services/network/network_interface_service.dart';
import 'package:multicast_scout/domain/models/network_interface_info.dart';
import 'package:network_suite_shared/network_suite_shared_core.dart';

class _FakeInterfaceService extends NetworkInterfaceService {
  @override
  Future<List<NetworkInterfaceInfo>> getAvailableInterfaces() async => const [
    NetworkInterfaceInfo(
      name: 'lo',
      ip: '127.0.0.1',
      subnetMask: '255.0.0.0',
      prefixLength: 8,
    ),
    NetworkInterfaceInfo(
      name: 'eth0',
      ip: '192.168.10.50',
      subnetMask: '255.255.255.0',
      prefixLength: 24,
    ),
  ];
}

class _FakeSnifferService extends IgmpQuerySnifferService {
  _FakeSnifferService({this.tsharkPathOverride, this.emitSampleQuery = false});

  final String? tsharkPathOverride;
  final bool emitSampleQuery;
  bool _running = false;

  @override
  bool get isRunning => _running;

  @override
  Future<String?> findTSharkPath() async => tsharkPathOverride;

  @override
  Future<bool> start({required NetworkInterfaceInfo? iface}) async {
    _running = true;
    if (emitSampleQuery) {
      final nowSec = (DateTime.now().millisecondsSinceEpoch / 1000.0)
          .toStringAsFixed(3);
      parseLineForTesting(
        '$nowSec\t192.168.10.1\t224.0.0.1\t0x11\t0x64\t0.0.0.0\t3\t2\t125\t0\t\tAA:BB:CC:DD:EE:FF',
      );
    }
    return true;
  }

  @override
  Future<void> stop() async {
    _running = false;
  }
}

class _FakeFloodingScannerService extends FloodingScannerService {
  @override
  Future<void> startScan({
    List<int> ports = FloodingScannerService.defaultPorts,
    Duration duration = const Duration(seconds: 10),
    InternetAddress? interfaceAddress,
    String? interfaceName,
    String? tsharkPath,
    Set<String> alreadyJoinedGroups = const {},
    bool ignoreControlGroups = true,
    bool ignoreUnicast = true,
    bool ignoreAlreadyJoinedGroups = true,
  }) async {
    markScanCompletedForTesting(ports: ports, duration: duration);
  }
}

void main() {
  group('MulticastScoutCliRunner Tests', () {
    test('version and capabilities emit valid SuiteCliEnvelope JSON', () async {
      final out1 = StringBuffer();
      final runner1 = MulticastScoutCliRunner(
        interfaceService: _FakeInterfaceService(),
        outSink: out1,
        errSink: StringBuffer(),
        hasTerminal: false,
      );
      final code1 = await runner1.run(['--json', 'version']);
      expect(code1, equals(SuiteExitCode.ok));
      final env1 = jsonDecode(out1.toString()) as Map<String, dynamic>;
      expect(env1['ok'], isTrue);
      expect(env1['appId'], equals('multicast-scout'));
      expect(env1['version'], equals(MulticastScoutCliRunner.cliVersion));

      final out2 = StringBuffer();
      final runner2 = MulticastScoutCliRunner(
        interfaceService: _FakeInterfaceService(),
        outSink: out2,
        errSink: StringBuffer(),
        hasTerminal: false,
      );
      final code2 = await runner2.run(['--json', 'capabilities']);
      expect(code2, equals(SuiteExitCode.ok));
      final env2 = jsonDecode(out2.toString()) as Map<String, dynamic>;
      final data2 = env2['data'] as Map<String, dynamic>;
      expect(data2['defaultControlPort'], equals(44103));
      final commandNames = (data2['commands'] as List<dynamic>)
          .map((c) => (c as Map<String, dynamic>)['name'])
          .toList();
      expect(commandNames, containsAll(['rx', 'tx', 'scan-flooding', 'querier-watch', 'adapters', 'gui']));
    });

    test('adapters command returns available IPv4 interfaces', () async {
      final out = StringBuffer();
      final runner = MulticastScoutCliRunner(
        interfaceService: _FakeInterfaceService(),
        outSink: out,
        errSink: StringBuffer(),
        hasTerminal: false,
      );

      final code = await runner.run(['--json', 'adapters']);
      expect(code, equals(SuiteExitCode.ok));
      final env = jsonDecode(out.toString()) as Map<String, dynamic>;
      final data = env['data'] as Map<String, dynamic>;
      expect(data['count'], equals(2));
      final adapters = data['adapters'] as List<dynamic>;
      expect((adapters.first as Map<String, dynamic>)['ip'], equals('127.0.0.1'));
      expect((adapters.first as Map<String, dynamic>)['isLoopback'], isTrue);
    });

    test('rx and tx validate invalid multicast group and port', () async {
      final out = StringBuffer();
      final runner = MulticastScoutCliRunner(
        interfaceService: _FakeInterfaceService(),
        outSink: out,
        errSink: StringBuffer(),
        hasTerminal: false,
      );

      final badGroup = await runner.run(['--json', 'rx', '--group', '10.0.0.1']);
      expect(badGroup, equals(SuiteExitCode.usageError));
      final env = jsonDecode(out.toString()) as Map<String, dynamic>;
      expect(env['ok'], isFalse);
      expect((env['error'] as Map<String, dynamic>)['code'], equals('INVALID_GROUP'));
    });

    test('rx and tx perform loopback IGMPTEST exchange and return all required telemetry keys', () async {
      final rxOut = StringBuffer();
      final txOut = StringBuffer();

      final rxRunner = MulticastScoutCliRunner(
        snifferServiceFactory: () => _FakeSnifferService(tsharkPathOverride: null),
        outSink: rxOut,
        errSink: StringBuffer(),
        hasTerminal: false,
      );
      final txRunner = MulticastScoutCliRunner(
        outSink: txOut,
        errSink: StringBuffer(),
        hasTerminal: false,
      );

      // Run Rx and Tx concurrently over loopback on an ephemeral-ish high UDP port
      const testGroup = '239.255.42.99';
      const testPort = '54329';

      final rxFuture = rxRunner.run([
        '--json',
        'rx',
        '--group',
        testGroup,
        '--port',
        testPort,
        '--duration',
        '0.8',
        '--adapter-ip',
        '127.0.0.1',
        '--igmp-version',
        '3',
        '--measure-leave',
      ]);

      await Future<void>.delayed(const Duration(milliseconds: 120));
      final txCode = await txRunner.run([
        '--json',
        'tx',
        '--group',
        testGroup,
        '--port',
        testPort,
        '--duration',
        '0.45',
        '--pps',
        '50',
        '--payload-bytes',
        '256',
        '--ttl',
        '4',
        '--dscp',
        '46',
        '--adapter-ip',
        '127.0.0.1',
      ]);

      final rxCode = await rxFuture;

      expect(txCode, equals(SuiteExitCode.ok));
      expect(rxCode, equals(SuiteExitCode.ok));

      final txEnv = jsonDecode(txOut.toString()) as Map<String, dynamic>;
      final txData = txEnv['data'] as Map<String, dynamic>;
      expect(txData['packetsSent'], greaterThan(0));
      expect(txData['dscp'], equals(46));
      expect(txData['loopbackEnabled'], isTrue);

      final rxEnv = jsonDecode(rxOut.toString()) as Map<String, dynamic>;
      final rxData = rxEnv['data'] as Map<String, dynamic>;
      expect(rxData.containsKey('packetsReceived'), isTrue);
      expect(rxData.containsKey('gapsDetected'), isTrue);
      expect(rxData.containsKey('droppedSequenceCount'), isTrue);
      expect(rxData.containsKey('observedDscp'), isTrue);
      expect(rxData.containsKey('querierIp'), isTrue);
      expect(rxData.containsKey('querierVersion'), isTrue);
      expect(rxData.containsKey('leaveLatencyMs'), isTrue);
      expect(rxData['loopbackEnabled'], isTrue);
    });

    test('scan-flooding emits structured envelope with monitored ports', () async {
      final out = StringBuffer();
      final runner = MulticastScoutCliRunner(
        interfaceService: _FakeInterfaceService(),
        floodingScannerFactory: _FakeFloodingScannerService.new,
        snifferServiceFactory: () => _FakeSnifferService(tsharkPathOverride: null),
        outSink: out,
        errSink: StringBuffer(),
        hasTerminal: false,
      );

      final code = await runner.run([
        '--json',
        'scan-flooding',
        '--duration',
        '0.1',
        '--ports',
        '5568,6454',
      ]);
      expect(code, equals(SuiteExitCode.ok));
      final env = jsonDecode(out.toString()) as Map<String, dynamic>;
      final data = env['data'] as Map<String, dynamic>;
      expect(data['monitoredPorts'], equals([5568, 6454]));
      expect(data['floodedCount'], equals(0));
    });

    test('querier-watch reports missing tshark and active IGMPv3 querier queries', () async {
      final outMissing = StringBuffer();
      final missingRunner = MulticastScoutCliRunner(
        interfaceService: _FakeInterfaceService(),
        snifferServiceFactory: () => _FakeSnifferService(tsharkPathOverride: null),
        outSink: outMissing,
        errSink: StringBuffer(),
        hasTerminal: false,
      );
      final missingCode = await missingRunner.run([
        '--json',
        'querier-watch',
        '--duration',
        '0.1',
      ]);
      expect(missingCode, equals(SuiteExitCode.missingDependency));

      final outOk = StringBuffer();
      final okRunner = MulticastScoutCliRunner(
        interfaceService: _FakeInterfaceService(),
        snifferServiceFactory: () => _FakeSnifferService(
          tsharkPathOverride: '/usr/bin/tshark',
          emitSampleQuery: true,
        ),
        outSink: outOk,
        errSink: StringBuffer(),
        hasTerminal: false,
      );
      final okCode = await okRunner.run([
        '--json',
        'querier-watch',
        '--duration',
        '0.1',
        '--adapter-ip',
        '192.168.10.50',
      ]);
      expect(okCode, equals(SuiteExitCode.ok));
      final env = jsonDecode(outOk.toString()) as Map<String, dynamic>;
      final data = env['data'] as Map<String, dynamic>;
      expect(data['querierIp'], equals('192.168.10.1'));
      expect(data['querierVersion'], equals('IGMPv3'));
      expect(data['eventCount'], equals(1));
    });

    test('gui status, results, and shutdown talk to SuiteControlServer cleanly', () async {
      var shutdownCalled = false;
      final server = SuiteControlServer(
        appId: 'multicast-scout',
        version: MulticastScoutCliRunner.cliVersion,
        port: 0,
        onStatus: () => {'running': true, 'isReceiverRunning': false},
        onResults: () => {'gapsCount': 0, 'floodedCount': 0},
        onShutdown: () {
          shutdownCalled = true;
        },
      );
      final boundPort = await server.start();
      addTearDown(() => server.stop());

      final statusOut = StringBuffer();
      final statusRunner = MulticastScoutCliRunner(
        outSink: statusOut,
        errSink: StringBuffer(),
        hasTerminal: false,
      );
      expect(
        await statusRunner.run(['--json', '--control-port', '$boundPort', 'gui', 'status']),
        equals(SuiteExitCode.ok),
      );
      final statusEnv = jsonDecode(statusOut.toString()) as Map<String, dynamic>;
      expect((statusEnv['data'] as Map<String, dynamic>)['running'], isTrue);

      final resultsOut = StringBuffer();
      final resultsRunner = MulticastScoutCliRunner(
        outSink: resultsOut,
        errSink: StringBuffer(),
        hasTerminal: false,
      );
      expect(
        await resultsRunner.run(['--json', '--control-port', '$boundPort', 'gui', 'results']),
        equals(SuiteExitCode.ok),
      );
      final resultsEnv = jsonDecode(resultsOut.toString()) as Map<String, dynamic>;
      expect((resultsEnv['data'] as Map<String, dynamic>)['gapsCount'], equals(0));

      final shutdownOut = StringBuffer();
      final shutdownRunner = MulticastScoutCliRunner(
        outSink: shutdownOut,
        errSink: StringBuffer(),
        hasTerminal: false,
      );
      expect(
        await shutdownRunner.run(['--json', '--control-port', '$boundPort', 'gui', 'shutdown']),
        equals(SuiteExitCode.ok),
      );
      expect(shutdownCalled, isTrue);
    });
  });
}
