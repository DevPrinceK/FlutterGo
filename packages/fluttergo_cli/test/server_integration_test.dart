import 'dart:convert';
import 'dart:io';

import 'package:fluttergo_cli/fluttergo_cli.dart';
import 'package:fluttergo_protocol/fluttergo_protocol.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';
import 'package:web_socket_channel/io.dart';

void main() {
  test('authenticates and tracks connected devices', () async {
    final root = Directory.systemTemp.createTempSync('fluttergo-server-test');
    final dartTool = Directory(p.join(root.path, '.dart_tool'))..createSync();
    File(p.join(root.path, 'pubspec.yaml')).writeAsStringSync('''
name: server_test_app
environment:
  sdk: ^3.10.0
flutter:
  uses-material-design: true
''');
    File(p.join(dartTool.path, 'package_config.json')).writeAsStringSync(
      jsonEncode({
        'configVersion': 2,
        'packages': [
          {
            'name': 'server_test_app',
            'rootUri': '../',
            'packageUri': 'lib/',
            'languageVersion': '3.10',
          },
        ],
      }),
    );
    final server = FlutterGoServer(
      project: FlutterProject(root: root, name: 'server_test_app'),
      port: 0,
      webSocketPort: 0,
      compileRuntime: false,
      sessionTtl: const Duration(seconds: 5),
    );
    addTearDown(() async {
      await server.close();
      root.deleteSync(recursive: true);
    });

    await server.start(waitForSignal: false, printConnection: false);
    final session = server.session!;
    final baseUri = Uri(
      scheme: 'http',
      host: '127.0.0.1',
      port: server.boundHttpPort,
    );

    final unauthorized = await _request(baseUri.resolve('/health'));
    expect(unauthorized.statusCode, HttpStatus.unauthorized);

    final register = RegisterDeviceMessage(
      deviceId: 'device-1',
      platform: 'android',
      token: session.token,
      name: 'test emulator',
      engineRevision: 'engine',
      nativePlugins: const ['camera_android'],
    );
    final registered = await _request(
      baseUri.resolve('/register-device'),
      method: 'POST',
      token: session.token,
      body: register.encode(),
    );
    expect(registered.statusCode, HttpStatus.ok);

    final socket = IOWebSocketChannel.connect(
      Uri(scheme: 'ws', host: '127.0.0.1', port: server.boundWebSocketPort),
    );
    addTearDown(socket.sink.close);
    await socket.ready;
    socket.sink.add(register.encode());
    expect(
      FlutterGoMessage.decode(await socket.stream.first as String),
      isA<ManifestMessage>(),
    );

    final health = await _request(
      baseUri.resolve('/health'),
      token: session.token,
    );
    expect(health.statusCode, HttpStatus.ok);
    final healthJson = jsonDecode(health.body) as Map<String, dynamic>;
    expect(healthJson['connectedDevices'], 1);
    final devices = healthJson['devices'] as List<dynamic>;
    expect(devices.single['deviceId'], 'device-1');
    expect(devices.single['connected'], isTrue);
    expect(devices.single['nativePlugins'], ['camera_android']);

    await Future<void>.delayed(const Duration(milliseconds: 5100));
    final expired = await _request(
      baseUri.resolve('/health'),
      token: session.token,
    );
    expect(expired.statusCode, HttpStatus.gone);
  });
}

Future<({int statusCode, String body})> _request(
  Uri uri, {
  String method = 'GET',
  String? token,
  String? body,
}) async {
  final client = HttpClient();
  try {
    final request = await client.openUrl(method, uri);
    if (token != null) request.headers.set('x-fluttergo-token', token);
    if (body != null) {
      request.headers.contentType = ContentType.json;
      request.write(body);
    }
    final response = await request.close();
    return (
      statusCode: response.statusCode,
      body: await utf8.decoder.bind(response).join(),
    );
  } finally {
    client.close(force: true);
  }
}
