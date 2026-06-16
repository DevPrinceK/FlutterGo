import 'dart:io';

import 'package:args/command_runner.dart';

import 'project.dart';
import 'server.dart';
import 'development_client_builder.dart';
import 'host_installer.dart';

Future<void> runFlutterGo(List<String> arguments) {
  return FlutterGoCommandRunner().run(arguments);
}

class FlutterGoCommandRunner extends CommandRunner<void> {
  FlutterGoCommandRunner()
    : super('fluttergo', 'Preview Flutter projects on a physical device.') {
    addCommand(StartCommand());
    addCommand(DoctorCommand());
    addCommand(BuildClientCommand());
    addCommand(InstallHostCommand());
  }
}

class DoctorCommand extends Command<void> {
  @override
  String get description => 'Inspect project compatibility with FlutterGo.';

  @override
  String get name => 'doctor';

  @override
  Future<void> run() async {
    final project = FlutterProject.discover(Directory.current);
    final capabilities = await project.inspectCapabilities();
    print('Project: ${project.name}');
    if (capabilities.nativePlugins.isEmpty) {
      print('Universal host: supported');
      print('Native plugins: none');
    } else {
      print('Universal host: development client required');
      print('Native plugins: ${capabilities.nativePlugins.join(', ')}');
      print('Run: fluttergo build-client');
    }
  }
}

class BuildClientCommand extends Command<void> {
  BuildClientCommand() {
    argParser.addOption(
      'target-platform',
      defaultsTo: 'android-arm64',
      allowed: const ['android-arm', 'android-arm64', 'android-x64'],
      help: 'Android ABI for the generated development client.',
    );
  }

  @override
  String get description =>
      'Build a project-specific FlutterGo host for native plugins.';

  @override
  String get name => 'build-client';

  @override
  Future<void> run() async {
    final project = FlutterProject.discover(Directory.current);
    final capabilities = await project.inspectCapabilities();
    if (capabilities.nativePlugins.isEmpty) {
      print('No native plugins detected; the universal FlutterGo host works.');
      return;
    }
    await DevelopmentClientBuilder(project).build(
      targetPlatform: argResults!['target-platform'] as String,
      onLog: print,
    );
  }
}

class InstallHostCommand extends Command<void> {
  InstallHostCommand() {
    argParser
      ..addOption(
        'target-platform',
        defaultsTo: Platform.isWindows ? 'android-x64' : 'android-arm64',
        allowed: const ['android-arm', 'android-arm64', 'android-x64'],
        help: 'Android ABI for the universal host APK.',
      )
      ..addOption(
        'device',
        help: 'Optional adb device id, such as emulator-5554.',
      );
  }

  @override
  String get description => 'Build and adb-install the universal Android host.';

  @override
  String get name => 'install-host';

  @override
  Future<void> run() async {
    final apk = await const HostInstaller().buildAndInstall(
      targetPlatform: argResults!['target-platform'] as String,
      deviceId: argResults!['device'] as String?,
      onLog: print,
    );
    print('Installed FlutterGo host: ${apk.path}');
  }
}

class StartCommand extends Command<void> {
  StartCommand() {
    argParser
      ..addOption('port', defaultsTo: '8080', help: 'HTTP server port.')
      ..addOption('ws-port', defaultsTo: '8081', help: 'WebSocket server port.')
      ..addFlag(
        'no-runtime',
        negatable: false,
        help: 'Skip kernel bundle compilation and run the fake reload loop.',
      )
      ..addOption(
        'session-ttl-minutes',
        defaultsTo: '480',
        help: 'Expire the session token after this many minutes.',
      )
      ..addFlag(
        'experimental-resident-compiler',
        negatable: false,
        help:
            'Use Flutter frontend_server incremental deltas for Dart edits. '
            'Experimental: some engine builds reject these deltas.',
      );
  }

  @override
  String get description => 'Start a FlutterGo development session.';

  @override
  String get name => 'start';

  @override
  Future<void> run() async {
    final project = FlutterProject.discover(Directory.current);
    final port = int.parse(argResults!['port'] as String);
    final wsPort = int.parse(argResults!['ws-port'] as String);
    final compileRuntime = !(argResults!['no-runtime'] as bool);
    final sessionTtlMinutes = int.parse(
      argResults!['session-ttl-minutes'] as String,
    );
    if (sessionTtlMinutes <= 0) {
      throw UsageException(
        '--session-ttl-minutes must be greater than zero.',
        usage,
      );
    }

    final server = FlutterGoServer(
      project: project,
      port: port,
      webSocketPort: wsPort,
      compileRuntime: compileRuntime,
      enableResidentCompiler:
          argResults!['experimental-resident-compiler'] as bool,
      sessionTtl: Duration(minutes: sessionTtlMinutes),
    );
    await server.start();
  }
}
