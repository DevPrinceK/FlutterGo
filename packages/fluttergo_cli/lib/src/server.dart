import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fluttergo_protocol/fluttergo_protocol.dart';
import 'package:path/path.dart' as p;
import 'package:shelf/shelf.dart';
import 'package:shelf/shelf_io.dart' as shelf_io;
import 'package:shelf_web_socket/shelf_web_socket.dart';
import 'package:uuid/uuid.dart';
import 'package:watcher/watcher.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import 'artifact_builder.dart';
import 'project.dart';
import 'terminal_qr.dart';

class FlutterGoServer {
  FlutterGoServer({
    required this.project,
    required this.port,
    required this.webSocketPort,
    required this.compileRuntime,
    this.enableResidentCompiler = false,
    this.sessionTtl = const Duration(hours: 8),
  }) : _artifactBuilder = RuntimeArtifactBuilder.create(
         project,
         enableResidentCompiler: enableResidentCompiler,
       );

  final FlutterProject project;
  final int port;
  final int webSocketPort;
  final bool compileRuntime;
  final bool enableResidentCompiler;
  final Duration sessionTtl;
  final RuntimeArtifactBuilder _artifactBuilder;
  final String _sessionId = const Uuid().v4();
  final String _sessionToken =
      const Uuid().v4().replaceAll('-', '') +
      const Uuid().v4().replaceAll('-', '');
  final Set<WebSocketChannel> _clients = {};
  final Set<String> _changedPaths = {};
  final Map<int, RuntimeArtifact> _artifacts = {};
  final Map<String, _DeviceRecord> _devices = {};
  final Map<WebSocketChannel, String> _socketDevices = {};
  late DateTime _startedAt;

  HttpServer? _httpServer;
  HttpServer? _webSocketServer;
  StreamSubscription<WatchEvent>? _watchSubscription;
  Timer? _debounce;
  RuntimeArtifact? _artifact;
  RuntimeArtifact? _bootstrapArtifact;
  int _revision = 0;
  List<String> _revisionChangedPaths = const [];
  late String _host;
  String _sdkVersion = 'unknown';
  String _engineRevision = 'unknown';
  late ProjectCapabilities _capabilities;
  FlutterGoSession? _session;

  int get boundHttpPort => _httpServer?.port ?? port;
  int get boundWebSocketPort => _webSocketServer?.port ?? webSocketPort;
  FlutterGoSession? get session => _session;

  String get _httpUrl => 'http://$_host:$boundHttpPort';
  String get _webSocketUrl => 'ws://$_host:$boundWebSocketPort';

  Future<void> start({
    bool waitForSignal = true,
    bool printConnection = true,
  }) async {
    await _validateFlutter();
    _capabilities = await project.inspectCapabilities();
    _host = await _findLanAddress();
    _startedAt = DateTime.now().toUtc();

    _httpServer = await shelf_io.serve(
      const Pipeline()
          .addMiddleware(logRequests())
          .addMiddleware(_cors())
          .addMiddleware(
            _authenticateHttp(
              _sessionToken,
              sessionExpired: () => _sessionExpired,
            ),
          )
          .addHandler(_handleHttp),
      InternetAddress.anyIPv4,
      port,
    );
    _webSocketServer = await shelf_io.serve(
      webSocketHandler(
        _handleSocket,
        pingInterval: const Duration(seconds: 10),
      ),
      InternetAddress.anyIPv4,
      webSocketPort,
    );
    _watchSubscription = DirectoryWatcher(project.root.path).events.listen(
      _handleFileEvent,
      onError: (Object error, StackTrace stackTrace) {
        _broadcast(ErrorMessage(message: '$error', details: '$stackTrace'));
      },
    );

    final session = FlutterGoSession(
      server: _host,
      port: boundHttpPort,
      wsPort: boundWebSocketPort,
      sessionId: _sessionId,
      token: _sessionToken,
    );
    _session = session;
    if (printConnection) {
      print('');
      print('FlutterGo is serving ${project.name}');
      print('HTTP: $_httpUrl');
      print('WebSocket: $_webSocketUrl');
      print('');
      print(renderQrCode(session.encode()));
      print(session.encode());
      print('');
    }
    if (_capabilities.requiresDevelopmentClient) {
      print(
        'Native plugins require a development client: '
        '${_capabilities.nativePlugins.join(', ')}',
      );
    }

    if (compileRuntime) {
      unawaited(_buildRuntime());
    } else {
      print('Runtime compilation disabled; fake reload mode is active.');
    }

    if (!waitForSignal) return;
    final stopSignal = Completer<void>();
    ProcessSignal.sigint.watch().first.then((_) => stopSignal.complete());
    await stopSignal.future;
    await close();
  }

  Future<void> close() async {
    _debounce?.cancel();
    await _watchSubscription?.cancel();
    await _artifactBuilder.dispose();
    for (final client in _clients.toList()) {
      await client.sink.close();
    }
    await _httpServer?.close(force: true);
    await _webSocketServer?.close(force: true);
  }

  Future<Response> _handleHttp(Request request) async {
    switch ((request.method, request.url.path)) {
      case ('GET', 'health'):
        return _jsonResponse({
          'status': 'ok',
          'project': project.name,
          'revision': _revision,
          'runtimeReady': _artifact != null,
          'connectedDevices': _clients.length,
          'devices': _deviceJson(),
          'sdkVersion': _sdkVersion,
          'engineRevision': _engineRevision,
          'uptimeMilliseconds': DateTime.now()
              .toUtc()
              .difference(_startedAt)
              .inMilliseconds,
        });
      case ('GET', 'manifest'):
        return _jsonResponse(_manifest().toJson());
      case ('GET', 'devices'):
        return _jsonResponse({'devices': _deviceJson()});
      case ('GET', 'runtime'):
        return _serveRuntime(_bootstrapArtifact);
      case ('POST', 'register-device'):
        return _registerDevice(request);
      default:
        if (request.method == 'GET' &&
            request.url.pathSegments.length == 2 &&
            request.url.pathSegments.first == 'runtime') {
          final revision = int.tryParse(request.url.pathSegments.last);
          return _serveRuntime(revision == null ? null : _artifacts[revision]);
        }
        if (request.method == 'GET' &&
            request.url.pathSegments.firstOrNull == 'assets') {
          return _serveAsset(request.url.pathSegments.skip(1).join('/'));
        }
        return Response.notFound('Not found');
    }
  }

  Response _serveRuntime(RuntimeArtifact? artifact) {
    if (artifact == null) {
      return _jsonResponse(
        const ErrorMessage(
          message: 'Runtime revision is unavailable.',
        ).toJson(),
        statusCode: HttpStatus.notFound,
      );
    }
    return Response.ok(
      artifact.file.openRead(),
      headers: {
        HttpHeaders.contentTypeHeader:
            'application/vnd.android.package-archive',
        HttpHeaders.contentLengthHeader: '${artifact.file.lengthSync()}',
        'x-fluttergo-revision': '${artifact.revision}',
        'x-fluttergo-sha256': artifact.sha256,
        'x-fluttergo-signature': artifact.signature,
      },
    );
  }

  Future<Response> _registerDevice(Request request) async {
    final body = await request.readAsString();
    final message = FlutterGoMessage.decode(body);
    if (message is! RegisterDeviceMessage) {
      return _jsonResponse(
        const ErrorMessage(message: 'Expected a register message.').toJson(),
        statusCode: HttpStatus.badRequest,
      );
    }
    print(
      'Registered ${message.name ?? message.deviceId} (${message.platform})',
    );
    _devices[message.deviceId] = _DeviceRecord(
      deviceId: message.deviceId,
      name: message.name,
      platform: message.platform,
      engineRevision: message.engineRevision,
      nativePlugins: message.nativePlugins,
      connected: false,
      lastSeen: DateTime.now().toUtc(),
    );
    return _jsonResponse({'ok': true});
  }

  Response _serveAsset(String relativePath) {
    final assetsRoot = p.normalize(p.join(project.root.path, 'assets'));
    final requested = p.normalize(p.join(assetsRoot, relativePath));
    if (!p.isWithin(assetsRoot, requested)) {
      return Response.forbidden('Invalid asset path.');
    }
    final file = File(requested);
    return file.existsSync()
        ? Response.ok(file.openRead())
        : Response.notFound('Asset not found.');
  }

  void _handleSocket(WebSocketChannel socket, String? protocol) {
    _clients.add(socket);
    var authenticated = false;
    socket.stream.listen(
      (data) {
        try {
          final message = FlutterGoMessage.decode(data as String);
          if (message is RegisterDeviceMessage) {
            if (!_secureEquals(message.token, _sessionToken) ||
                _sessionExpired) {
              socket.sink.add(
                const ErrorMessage(message: 'Authentication failed.').encode(),
              );
              socket.sink.close(4001, 'Authentication failed');
              return;
            }
            authenticated = true;
            _socketDevices[socket] = message.deviceId;
            final existing = _devices[message.deviceId];
            _devices[message.deviceId] = _DeviceRecord(
              deviceId: message.deviceId,
              name: message.name ?? existing?.name,
              platform: message.platform,
              engineRevision:
                  message.engineRevision ?? existing?.engineRevision,
              nativePlugins: message.nativePlugins,
              connected: true,
              lastSeen: DateTime.now().toUtc(),
            );
            print('Connected ${message.name ?? message.deviceId}');
            socket.sink.add(_manifest().encode());
            final bootstrapRevision = _bootstrapArtifact?.revision ?? -1;
            final pendingArtifacts =
                _artifacts.values
                    .where((artifact) => artifact.revision > bootstrapRevision)
                    .toList()
                  ..sort(
                    (left, right) => left.revision.compareTo(right.revision),
                  );
            for (final artifact in pendingArtifacts) {
              socket.sink.add(_runtimeReadyMessage(artifact).encode());
            }
          } else if (!authenticated) {
            socket.sink.close(4001, 'Register first');
          } else if (message is LogMessage) {
            print('[device:${message.level}] ${message.message}');
          } else if (message is ErrorMessage) {
            print('[device:error] ${message.message}');
          } else if (message is HotReloadResultMessage) {
            final result = message.succeeded ? 'succeeded' : 'fell back';
            print(
              'Hot reload revision ${message.revision} $result in '
              '${message.elapsedMilliseconds}ms'
              '${message.message == null ? '' : ': ${message.message}'}',
            );
          }
        } catch (error) {
          socket.sink.add(ErrorMessage(message: '$error').encode());
        }
      },
      onDone: () => _disconnectSocket(socket),
      onError: (_) => _disconnectSocket(socket),
      cancelOnError: true,
    );
  }

  void _handleFileEvent(WatchEvent event) {
    final relative = p.relative(event.path, from: project.root.path);
    if (_shouldIgnore(relative)) return;
    _changedPaths.add(relative);
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 150), () {
      _revision++;
      final changed = _changedPaths.toList()..sort();
      _changedPaths.clear();
      _revisionChangedPaths = changed;
      _broadcast(ReloadMessage(revision: _revision, changedPaths: changed));
      print('Reload revision $_revision: ${changed.join(', ')}');
      if (compileRuntime) unawaited(_buildRuntime());
    });
  }

  bool _shouldIgnore(String path) {
    final normalized = p.posix.normalize(path.replaceAll(r'\', '/'));
    return normalized.startsWith('.dart_tool/') ||
        normalized.startsWith('build/') ||
        normalized.startsWith('.git/') ||
        normalized.startsWith('android/.gradle/');
  }

  Future<void> _buildRuntime() async {
    try {
      final artifact = await _artifactBuilder.requestBuild(
        _revision,
        onLog: print,
        flutterVersion: _sdkVersion,
        engineRevision: _engineRevision,
        capabilities: _capabilities,
        signingKey: utf8.encode(_sessionToken),
        changedPaths: _revisionChangedPaths,
      );
      if (artifact == null) return;
      _artifact = artifact;
      if (artifact.type == RuntimeArtifactType.full) {
        _bootstrapArtifact = artifact;
      }
      _artifacts[artifact.revision] = artifact;
      final bootstrapRevision = _bootstrapArtifact?.revision ?? -1;
      for (final revision
          in _artifacts.keys
              .where((revision) => revision < bootstrapRevision)
              .toList()) {
        _artifacts.remove(revision);
      }
      _broadcast(_runtimeReadyMessage(artifact));
    } catch (error, stackTrace) {
      print('Runtime build failed: $error');
      _broadcast(ErrorMessage(message: '$error', details: '$stackTrace'));
    }
  }

  void _broadcast(FlutterGoMessage message) {
    for (final client in _clients.toList()) {
      try {
        client.sink.add(message.encode());
      } catch (_) {
        _clients.remove(client);
      }
    }
  }

  bool get _sessionExpired =>
      DateTime.now().toUtc().difference(_startedAt) > sessionTtl;

  List<Map<String, Object?>> _deviceJson() {
    final devices = _devices.values.toList()
      ..sort((left, right) => left.deviceId.compareTo(right.deviceId));
    return devices.map((device) => device.toJson()).toList();
  }

  void _disconnectSocket(WebSocketChannel socket) {
    _clients.remove(socket);
    final deviceId = _socketDevices.remove(socket);
    if (deviceId == null) return;
    final device = _devices[deviceId];
    if (device != null) {
      _devices[deviceId] = device.copyWith(
        connected: false,
        lastSeen: DateTime.now().toUtc(),
      );
    }
  }

  RuntimeReadyMessage _runtimeReadyMessage(RuntimeArtifact artifact) {
    return RuntimeReadyMessage(
      revision: artifact.revision,
      runtimeUrl: '$_httpUrl/runtime/${artifact.revision}',
      sha256: artifact.sha256,
      signature: artifact.signature,
      artifactType: artifact.type,
      baseRevision: artifact.baseRevision,
      sizeBytes: artifact.file.lengthSync(),
    );
  }

  ManifestMessage _manifest() => ManifestMessage(
    projectName: project.name,
    sessionId: _sessionId,
    sdkVersion: _sdkVersion,
    engineRevision: _engineRevision,
    httpUrl: _httpUrl,
    webSocketUrl: _webSocketUrl,
    runtimeRevision: _bootstrapArtifact?.revision ?? -1,
    capabilities: _capabilities.capabilities,
    nativePlugins: _capabilities.nativePlugins,
    requiresDevelopmentClient: _capabilities.requiresDevelopmentClient,
  );

  Future<void> _validateFlutter() async {
    final result = await Process.run('flutter', const [
      '--version',
      '--machine',
    ], runInShell: true);
    if (result.exitCode != 0) {
      throw StateError('Flutter is not available on PATH.\n${result.stderr}');
    }
    final json = jsonDecode(result.stdout as String) as Map<String, dynamic>;
    _sdkVersion = json['frameworkVersion'] as String? ?? 'unknown';
    _engineRevision = json['engineRevision'] as String? ?? 'unknown';
  }

  Future<String> _findLanAddress() async {
    final interfaces = await NetworkInterface.list(
      type: InternetAddressType.IPv4,
      includeLoopback: false,
    );
    for (final interface in interfaces) {
      for (final address in interface.addresses) {
        if (address.isLoopback || address.address.startsWith('169.254.')) {
          continue;
        }
        return address.address;
      }
    }
    throw StateError('No LAN IPv4 address was found.');
  }
}

Middleware _authenticateHttp(
  String expectedToken, {
  required bool Function() sessionExpired,
}) {
  return (innerHandler) {
    return (request) {
      if (request.method == 'OPTIONS') return innerHandler(request);
      if (sessionExpired()) {
        return _jsonResponse(
          const ErrorMessage(message: 'Session expired.').toJson(),
          statusCode: HttpStatus.gone,
        );
      }
      final token = request.headers['x-fluttergo-token'];
      if (token == null || !_secureEquals(token, expectedToken)) {
        return _jsonResponse(
          const ErrorMessage(message: 'Authentication failed.').toJson(),
          statusCode: HttpStatus.unauthorized,
        );
      }
      return innerHandler(request);
    };
  };
}

bool _secureEquals(String left, String right) {
  final leftBytes = utf8.encode(left);
  final rightBytes = utf8.encode(right);
  var difference = leftBytes.length ^ rightBytes.length;
  final length = leftBytes.length > rightBytes.length
      ? leftBytes.length
      : rightBytes.length;
  for (var index = 0; index < length; index++) {
    final leftByte = index < leftBytes.length ? leftBytes[index] : 0;
    final rightByte = index < rightBytes.length ? rightBytes[index] : 0;
    difference |= leftByte ^ rightByte;
  }
  return difference == 0;
}

class _DeviceRecord {
  const _DeviceRecord({
    required this.deviceId,
    required this.name,
    required this.platform,
    required this.engineRevision,
    required this.nativePlugins,
    required this.connected,
    required this.lastSeen,
  });

  final String deviceId;
  final String? name;
  final String platform;
  final String? engineRevision;
  final List<String> nativePlugins;
  final bool connected;
  final DateTime lastSeen;

  _DeviceRecord copyWith({bool? connected, DateTime? lastSeen}) {
    return _DeviceRecord(
      deviceId: deviceId,
      name: name,
      platform: platform,
      engineRevision: engineRevision,
      nativePlugins: nativePlugins,
      connected: connected ?? this.connected,
      lastSeen: lastSeen ?? this.lastSeen,
    );
  }

  Map<String, Object?> toJson() => {
    'deviceId': deviceId,
    if (name != null) 'name': name,
    'platform': platform,
    if (engineRevision != null) 'engineRevision': engineRevision,
    'nativePlugins': nativePlugins,
    'connected': connected,
    'lastSeen': lastSeen.toIso8601String(),
  };
}

Middleware _cors() {
  return (innerHandler) {
    return (request) async {
      if (request.method == 'OPTIONS') {
        return Response.ok('', headers: _corsHeaders);
      }
      final response = await innerHandler(request);
      return response.change(headers: {...response.headers, ..._corsHeaders});
    };
  };
}

const _corsHeaders = <String, String>{
  'access-control-allow-origin': '*',
  'access-control-allow-methods': 'GET,POST,OPTIONS',
  'access-control-allow-headers': 'content-type,x-fluttergo-token',
};

Response _jsonResponse(Object value, {int statusCode = HttpStatus.ok}) {
  return Response(
    statusCode,
    body: jsonEncode(value),
    headers: {HttpHeaders.contentTypeHeader: 'application/json'},
  );
}

extension<T> on Iterable<T> {
  T? get firstOrNull => isEmpty ? null : first;
}
