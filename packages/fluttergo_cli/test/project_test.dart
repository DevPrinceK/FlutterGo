import 'dart:io';

import 'package:fluttergo_cli/fluttergo_cli.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

void main() {
  test('discovers a Flutter project from a child directory', () {
    final root = Directory.systemTemp.createTempSync('fluttergo-test');
    addTearDown(() => root.deleteSync(recursive: true));
    File(p.join(root.path, 'pubspec.yaml')).writeAsStringSync('''
name: example
environment:
  sdk: ^3.10.0
flutter:
  uses-material-design: true
''');
    final child = Directory(p.join(root.path, 'lib'))..createSync();

    final project = FlutterProject.discover(child);

    expect(project.name, 'example');
    expect(project.root.path, root.path);
  });
}
