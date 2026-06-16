import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:yaml/yaml.dart';

class FlutterProject {
  const FlutterProject({required this.root, required this.name});

  final Directory root;
  final String name;

  Future<ProjectCapabilities> inspectCapabilities() async {
    final packageConfig = File(
      p.join(root.path, '.dart_tool', 'package_config.json'),
    );
    if (!packageConfig.existsSync()) {
      final result = await Process.run(
        'flutter',
        const ['pub', 'get'],
        workingDirectory: root.path,
        runInShell: true,
      );
      if (result.exitCode != 0) {
        throw StateError('flutter pub get failed.\n${result.stderr}');
      }
    }

    final config =
        jsonDecode(packageConfig.readAsStringSync()) as Map<String, dynamic>;
    final packages = (config['packages'] as List<dynamic>)
        .cast<Map<String, dynamic>>();
    final nativePlugins = <String>[];
    final nativePluginPaths = <String, String>{};
    for (final package in packages) {
      final packageName = package['name'] as String;
      if (packageName == name || packageName == 'flutter') continue;
      final rootUri = Uri.parse(package['rootUri'] as String);
      final packageRoot = rootUri.isAbsolute
          ? Directory.fromUri(rootUri)
          : Directory.fromUri(packageConfig.parent.uri.resolveUri(rootUri));
      final packagePubspec = File(p.join(packageRoot.path, 'pubspec.yaml'));
      if (!packagePubspec.existsSync()) continue;
      final yaml = loadYaml(packagePubspec.readAsStringSync());
      if (yaml is! YamlMap) continue;
      final flutter = yaml['flutter'];
      if (flutter is! YamlMap) continue;
      final plugin = flutter['plugin'];
      if (plugin is! YamlMap) continue;
      final platforms = plugin['platforms'];
      if (platforms is YamlMap && platforms['android'] != null) {
        nativePlugins.add(packageName);
        nativePluginPaths[packageName] = packageRoot.path;
      } else if (plugin['androidPackage'] != null ||
          plugin['pluginClass'] != null) {
        nativePlugins.add(packageName);
        nativePluginPaths[packageName] = packageRoot.path;
      }
    }
    nativePlugins.sort();
    return ProjectCapabilities(
      nativePlugins: nativePlugins,
      nativePluginPaths: nativePluginPaths,
      capabilities: const [
        'dart-jit',
        'external-assets',
        'engine-restart',
        'vm-service',
        'diagnostics',
        'experimental-hot-reload',
      ],
    );
  }

  static FlutterProject discover(Directory from) {
    var current = from.absolute;
    while (true) {
      final pubspec = File(p.join(current.path, 'pubspec.yaml'));
      if (pubspec.existsSync()) {
        final yaml = loadYaml(pubspec.readAsStringSync());
        if (yaml is YamlMap && yaml['flutter'] != null) {
          final name = yaml['name'];
          if (name is! String || name.isEmpty) {
            throw StateError('pubspec.yaml is missing a project name.');
          }
          return FlutterProject(root: current, name: name);
        }
      }
      final parent = current.parent;
      if (parent.path == current.path) {
        throw StateError(
          'No Flutter project found. Run fluttergo start inside a Flutter app.',
        );
      }
      current = parent;
    }
  }
}

class ProjectCapabilities {
  const ProjectCapabilities({
    required this.nativePlugins,
    required this.nativePluginPaths,
    required this.capabilities,
  });

  final List<String> nativePlugins;
  final Map<String, String> nativePluginPaths;
  final List<String> capabilities;

  bool get requiresDevelopmentClient => nativePlugins.isNotEmpty;
}
