import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:path/path.dart' as p;

import 'project.dart';

class DevelopmentClientBuilder {
  const DevelopmentClientBuilder(this.project);

  final FlutterProject project;

  Future<File> build({
    required String targetPlatform,
    required void Function(String message) onLog,
  }) async {
    final template = await _findMobileTemplate();
    final workDirectory = Directory(
      p.join(
        project.root.path,
        '.dart_tool',
        'fluttergo',
        'development_client',
      ),
    );
    if (workDirectory.existsSync()) {
      workDirectory.deleteSync(recursive: true);
    }
    _copyDirectory(template, workDirectory);
    _fixFlutterGoPaths(workDirectory, template);

    final capabilities = await project.inspectCapabilities();
    final flutterVersion = await _flutterVersion();
    for (final plugin in capabilities.nativePlugins) {
      final resolvedPath = capabilities.nativePluginPaths[plugin];
      if (resolvedPath == null) {
        throw StateError('Could not resolve native plugin $plugin.');
      }
      await _addDependency(workDirectory, plugin, resolvedPath, onLog: onLog);
    }

    onLog(
      'Building development client with '
      '${capabilities.nativePlugins.length} native plugin(s)...',
    );
    final result = await Process.start(
      'flutter',
      [
        'build',
        'apk',
        '--debug',
        '--target-platform',
        targetPlatform,
        '--dart-define=FLUTTERGO_DEVELOPMENT_CLIENT=true',
        '--dart-define=FLUTTERGO_ENGINE_REVISION=${flutterVersion.engineRevision}',
        '--dart-define=FLUTTERGO_NATIVE_PLUGINS=${capabilities.nativePlugins.join(',')}',
      ],
      workingDirectory: workDirectory.path,
      runInShell: true,
    );
    await stdout.addStream(result.stdout);
    await stderr.addStream(result.stderr);
    final exitCode = await result.exitCode;
    if (exitCode != 0) {
      throw StateError('Development client build failed ($exitCode).');
    }

    final builtApk = File(
      p.join(
        workDirectory.path,
        'build',
        'app',
        'outputs',
        'flutter-apk',
        'app-debug.apk',
      ),
    );
    if (!builtApk.existsSync()) {
      throw StateError('Flutter did not produce the development client APK.');
    }
    final output = File(
      p.join(
        project.root.path,
        '.dart_tool',
        'fluttergo',
        'fluttergo-development-client.apk',
      ),
    );
    builtApk.copySync(output.path);
    onLog('Development client: ${output.path}');
    return output;
  }

  Future<({String engineRevision})> _flutterVersion() async {
    final result = await Process.run('flutter', const [
      '--version',
      '--machine',
    ], runInShell: true);
    if (result.exitCode != 0) {
      throw StateError('Could not inspect the Flutter engine revision.');
    }
    final json = jsonDecode(result.stdout as String) as Map<String, dynamic>;
    return (engineRevision: json['engineRevision'] as String? ?? 'unknown');
  }

  Future<Directory> _findMobileTemplate() async {
    final packageUri = await Isolate.resolvePackageUri(
      Uri.parse('package:fluttergo_cli/fluttergo_cli.dart'),
    );
    if (packageUri == null || packageUri.scheme != 'file') {
      throw StateError('Could not locate the FlutterGo CLI package.');
    }
    final packageRoot = File.fromUri(packageUri).parent.parent;
    final workspaceRoot = packageRoot.parent.parent;
    final template = Directory(
      p.join(workspaceRoot.path, 'apps', 'fluttergo_mobile'),
    );
    if (!File(p.join(template.path, 'pubspec.yaml')).existsSync()) {
      throw StateError(
        'The mobile template is unavailable. Build clients currently require '
        'the FlutterGo source checkout.',
      );
    }
    return template;
  }

  void _copyDirectory(Directory source, Directory destination) {
    destination.createSync(recursive: true);
    for (final entity in source.listSync()) {
      final name = p.basename(entity.path);
      if (name == 'build' || name == '.dart_tool' || name == '.gradle') {
        continue;
      }
      final target = p.join(destination.path, name);
      if (entity is Directory) {
        _copyDirectory(entity, Directory(target));
      } else if (entity is File) {
        entity.copySync(target);
      }
    }
  }

  void _fixFlutterGoPaths(Directory client, Directory template) {
    final workspaceRoot = template.parent.parent;
    final pubspec = File(p.join(client.path, 'pubspec.yaml'));
    var source = pubspec.readAsStringSync();
    for (final package in ['fluttergo_protocol', 'fluttergo_runtime']) {
      final absolute = p
          .join(workspaceRoot.path, 'packages', package)
          .replaceAll(r'\', '/');
      source = source.replaceFirst(
        RegExp('$package:\\s*\\n\\s*path:\\s*[^\\r\\n]+'),
        '$package:\n    path: $absolute',
      );
    }
    pubspec.writeAsStringSync(source);
  }

  Future<void> _addDependency(
    Directory client,
    String name,
    String resolvedPath, {
    required void Function(String message) onLog,
  }) async {
    final arguments = <String>[
      'pub',
      'add',
      '--path',
      p.normalize(resolvedPath),
      name,
    ];
    onLog('Adding native dependency $name...');
    final result = await Process.run(
      'flutter',
      arguments,
      workingDirectory: client.path,
      runInShell: true,
    );
    if (result.exitCode != 0) {
      throw StateError(
        'Could not add $name to the development client.\n${result.stderr}',
      );
    }
  }
}
