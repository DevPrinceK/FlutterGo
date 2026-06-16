import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:path/path.dart' as p;

class HostInstaller {
  const HostInstaller();

  Future<File> buildAndInstall({
    required String targetPlatform,
    required String? deviceId,
    required void Function(String message) onLog,
  }) async {
    final host = await _findMobileHost();
    final flutterVersion = await _flutterVersion();
    onLog('Building universal FlutterGo host for $targetPlatform...');
    await _run('flutter', [
      'build',
      'apk',
      '--debug',
      '--target-platform',
      targetPlatform,
      '--dart-define=FLUTTERGO_ENGINE_REVISION=${flutterVersion.engineRevision}',
    ], workingDirectory: host.path);

    final apk = File(
      p.join(
        host.path,
        'build',
        'app',
        'outputs',
        'flutter-apk',
        'app-debug.apk',
      ),
    );
    if (!apk.existsSync()) {
      throw StateError('Flutter did not produce the host APK.');
    }
    final adb = _adbExecutable();
    final arguments = [
      if (deviceId != null) ...['-s', deviceId],
      'install',
      '-r',
      apk.path,
    ];
    onLog('Installing ${apk.path}...');
    await _run(adb, arguments);
    return apk;
  }

  Future<Directory> _findMobileHost() async {
    final packageUri = await Isolate.resolvePackageUri(
      Uri.parse('package:fluttergo_cli/fluttergo_cli.dart'),
    );
    if (packageUri == null || packageUri.scheme != 'file') {
      throw StateError('Could not locate the FlutterGo CLI package.');
    }
    final packageRoot = File.fromUri(packageUri).parent.parent;
    final workspaceRoot = packageRoot.parent.parent;
    final host = Directory(
      p.join(workspaceRoot.path, 'apps', 'fluttergo_mobile'),
    );
    if (!File(p.join(host.path, 'pubspec.yaml')).existsSync()) {
      throw StateError(
        'The FlutterGo mobile host is unavailable. install-host requires the '
        'FlutterGo source checkout.',
      );
    }
    return host;
  }

  Future<({String engineRevision})> _flutterVersion() async {
    final result = await Process.run('flutter', const [
      '--version',
      '--machine',
    ], runInShell: true);
    if (result.exitCode != 0) {
      throw StateError('Could not inspect Flutter.\n${result.stderr}');
    }
    final json = jsonDecode(result.stdout as String) as Map<String, dynamic>;
    return (engineRevision: json['engineRevision'] as String? ?? 'unknown');
  }

  String _adbExecutable() {
    final localAppData = Platform.environment['LOCALAPPDATA'];
    final candidate = localAppData == null
        ? null
        : File(
            p.join(
              localAppData,
              'Android',
              'Sdk',
              'platform-tools',
              Platform.isWindows ? 'adb.exe' : 'adb',
            ),
          );
    if (candidate != null && candidate.existsSync()) return candidate.path;
    return 'adb';
  }

  Future<void> _run(
    String executable,
    List<String> arguments, {
    String? workingDirectory,
  }) async {
    final process = await Process.start(
      executable,
      arguments,
      workingDirectory: workingDirectory,
      runInShell: true,
    );
    await Future.wait([
      stdout.addStream(process.stdout),
      stderr.addStream(process.stderr),
    ]);
    final exitCode = await process.exitCode;
    if (exitCode != 0) {
      throw StateError(
        '${p.basename(executable)} ${arguments.join(' ')} failed ($exitCode).',
      );
    }
  }
}
