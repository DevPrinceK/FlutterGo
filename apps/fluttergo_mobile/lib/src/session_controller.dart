import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';

import 'package:archive/archive_io.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fluttergo_protocol/fluttergo_protocol.dart';
import 'package:fluttergo_runtime/fluttergo_runtime.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';
import 'package:vm_service/utils.dart';
import 'package:vm_service/vm_service.dart';
import 'package:vm_service/vm_service_io.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

enum ConnectionStatus { idle, connecting, connected, reconnecting, failed }

enum ReloadMode { none, hotReload, hotRestart }

class SessionLog {
  const SessionLog(this.level, this.message, this.timestamp);

  final String level;
  final String message;
  final DateTime timestamp;
}

class _QueuedRuntime {
  const _QueuedRuntime({
    required this.uri,
    required this.revision,
    required this.expectedSha256,
    required this.expectedSignature,
    required this.artifactType,
    required this.baseRevision,
    required this.changedPaths,
  });

  final Uri uri;
  final int revision;
  final String? expectedSha256;
  final String? expectedSignature;
  final RuntimeArtifactType artifactType;
  final int? baseRevision;
  final List<String> changedPaths;
}

class SessionState {
  const SessionState({
    this.status = ConnectionStatus.idle,
    this.session,
    this.manifest,
    this.logs = const [],
    this.reloadRevision = 0,
    this.runtimeRevision = -1,
    this.runtimeLoading = false,
    this.reloadMode = ReloadMode.none,
    this.lastReloadMilliseconds,
    this.error,
  });

  final ConnectionStatus status;
  final FlutterGoSession? session;
  final ManifestMessage? manifest;
  final List<SessionLog> logs;
  final int reloadRevision;
  final int runtimeRevision;
  final bool runtimeLoading;
  final ReloadMode reloadMode;
  final int? lastReloadMilliseconds;
  final String? error;

  SessionState copyWith({
    ConnectionStatus? status,
    FlutterGoSession? session,
    ManifestMessage? manifest,
    List<SessionLog>? logs,
    int? reloadRevision,
    int? runtimeRevision,
    bool? runtimeLoading,
    ReloadMode? reloadMode,
    int? lastReloadMilliseconds,
    String? error,
    bool clearError = false,
  }) {
    return SessionState(
      status: status ?? this.status,
      session: session ?? this.session,
      manifest: manifest ?? this.manifest,
      logs: logs ?? this.logs,
      reloadRevision: reloadRevision ?? this.reloadRevision,
      runtimeRevision: runtimeRevision ?? this.runtimeRevision,
      runtimeLoading: runtimeLoading ?? this.runtimeLoading,
      reloadMode: reloadMode ?? this.reloadMode,
      lastReloadMilliseconds:
          lastReloadMilliseconds ?? this.lastReloadMilliseconds,
      error: clearError ? null : error ?? this.error,
    );
  }
}

final sessionControllerProvider =
    NotifierProvider<SessionController, SessionState>(SessionController.new);

class SessionController extends Notifier<SessionState> {
  static const bool _isDevelopmentClient = bool.fromEnvironment(
    'FLUTTERGO_DEVELOPMENT_CLIENT',
  );
  static const String _hostEngineRevision = String.fromEnvironment(
    'FLUTTERGO_ENGINE_REVISION',
  );
  static const String _hostNativePlugins = String.fromEnvironment(
    'FLUTTERGO_NATIVE_PLUGINS',
  );

  final String _deviceId = const Uuid().v4();
  WebSocketChannel? _socket;
  StreamSubscription<dynamic>? _socketSubscription;
  StreamSubscription<RuntimeInfo>? _runtimeInfoSubscription;
  StreamSubscription<Event>? _stdoutSubscription;
  StreamSubscription<Event>? _stderrSubscription;
  StreamSubscription<Event>? _extensionSubscription;
  Timer? _reconnectTimer;
  VmService? _vmService;
  RuntimeInfo? _runtimeInfo;
  Future<void>? _diagnosticsConnection;
  List<String> _pendingChangedPaths = const [];
  bool _intentionalDisconnect = false;
  bool _runtimeOperationActive = false;
  bool _runtimeBootstrapActive = false;
  final SplayTreeMap<int, _QueuedRuntime> _queuedRuntimes =
      SplayTreeMap<int, _QueuedRuntime>();
  int _reconnectAttempt = 0;

  @override
  SessionState build() {
    _runtimeInfoSubscription = FlutterGoRuntime.runtimeInfo.listen(
      _connectDiagnostics,
    );
    ref.onDispose(() {
      _reconnectTimer?.cancel();
      _socketSubscription?.cancel();
      _socket?.sink.close();
      _runtimeInfoSubscription?.cancel();
      _closeDiagnostics();
    });
    return const SessionState();
  }

  Future<void> connect(String payload) async {
    try {
      final session = FlutterGoSession.decode(payload.trim());
      if (session.token.isEmpty) {
        throw const FormatException('The session QR is missing its secret.');
      }
      _intentionalDisconnect = false;
      state = SessionState(
        status: ConnectionStatus.connecting,
        session: session,
      );
      await _connectSession(session);
    } catch (error) {
      _fail('Could not connect: $error');
    }
  }

  Future<void> _connectSession(FlutterGoSession session) async {
    final manifestResponse = await http
        .get(
          session.httpBaseUri.resolve('/manifest'),
          headers: _headers(session),
        )
        .timeout(const Duration(seconds: 15));
    if (manifestResponse.statusCode != HttpStatus.ok) {
      throw HttpException(
        'Manifest request returned HTTP ${manifestResponse.statusCode}.',
      );
    }
    final manifest = FlutterGoMessage.decode(manifestResponse.body);
    if (manifest is! ManifestMessage) {
      throw const FormatException('Server returned an invalid manifest.');
    }
    if (session.sessionId.isNotEmpty &&
        manifest.sessionId != session.sessionId) {
      throw const FormatException('The QR session is no longer active.');
    }
    if (manifest.requiresDevelopmentClient && !_isDevelopmentClient) {
      throw StateError(
        'This project uses native plugins (${manifest.nativePlugins.join(', ')}). '
        'Build and install its FlutterGo development client first.',
      );
    }
    if (_hostEngineRevision.isNotEmpty &&
        manifest.engineRevision != _hostEngineRevision) {
      throw StateError(
        'This FlutterGo host uses engine $_hostEngineRevision, but the '
        'project requires ${manifest.engineRevision}.',
      );
    }
    final hostPlugins = _hostNativePlugins
        .split(',')
        .where((plugin) => plugin.isNotEmpty)
        .toSet();
    final missingPlugins = manifest.nativePlugins
        .where((plugin) => !hostPlugins.contains(plugin))
        .toList();
    if (manifest.requiresDevelopmentClient && missingPlugins.isNotEmpty) {
      throw StateError(
        'This development client is missing native plugins: '
        '${missingPlugins.join(', ')}.',
      );
    }

    final register = RegisterDeviceMessage(
      deviceId: _deviceId,
      platform: 'android',
      token: session.token,
      name: Platform.localHostname,
      engineRevision: _hostEngineRevision.isEmpty ? null : _hostEngineRevision,
      nativePlugins: hostPlugins.toList()..sort(),
    );
    final registerResponse = await http
        .post(
          session.httpBaseUri.resolve('/register-device'),
          headers: _headers(session, json: true),
          body: register.encode(),
        )
        .timeout(const Duration(seconds: 15));
    if (registerResponse.statusCode != HttpStatus.ok) {
      throw HttpException(
        'Registration returned HTTP ${registerResponse.statusCode}.',
      );
    }

    state = state.copyWith(manifest: manifest, clearError: true);
    if (manifest.runtimeRevision >= 0 &&
        state.runtimeRevision < manifest.runtimeRevision) {
      await _downloadRuntime(
        session.httpBaseUri.resolve('/runtime'),
        manifest.runtimeRevision,
        expectedSha256: null,
        expectedSignature: null,
        artifactType: RuntimeArtifactType.full,
        baseRevision: null,
        changedPaths: const [],
      );
      if (state.runtimeRevision < manifest.runtimeRevision) {
        throw StateError('The initial runtime could not be started.');
      }
    }
    await _openSocket(session, register);
    if (state.runtimeRevision >= 0) {
      _socket?.sink.add(
        HotReloadResultMessage(
          revision: state.runtimeRevision,
          succeeded: state.reloadMode == ReloadMode.hotReload,
          elapsedMilliseconds: state.lastReloadMilliseconds ?? 0,
          message: 'Initial runtime synchronized.',
        ).encode(),
      );
    }
    _reconnectAttempt = 0;
    _appendLog('info', 'Connected to ${manifest.projectName}.');
    state = state.copyWith(
      status: ConnectionStatus.connected,
      clearError: true,
    );
  }

  Future<void> _openSocket(
    FlutterGoSession session,
    RegisterDeviceMessage register,
  ) async {
    await _socketSubscription?.cancel();
    await _socket?.sink.close();
    final socket = WebSocketChannel.connect(session.webSocketUri);
    await socket.ready.timeout(const Duration(seconds: 15));
    socket.sink.add(register.encode());
    _socket = socket;
    _socketSubscription = socket.stream.listen(
      _handleSocketMessage,
      onDone: _scheduleReconnect,
      onError: (Object error) {
        _appendLog('error', 'WebSocket error: $error');
        _scheduleReconnect();
      },
      cancelOnError: true,
    );
  }

  void _handleSocketMessage(dynamic data) {
    try {
      final message = FlutterGoMessage.decode(data as String);
      switch (message) {
        case ReloadMessage():
          _pendingChangedPaths = message.changedPaths;
          state = state.copyWith(reloadRevision: message.revision);
          _appendLog(
            'info',
            'Change detected: ${message.changedPaths.join(', ')}',
          );
        case RuntimeReadyMessage():
          final session = state.session;
          if (session != null && message.revision > state.runtimeRevision) {
            final advertisedUri = Uri.parse(message.runtimeUrl);
            unawaited(
              _downloadRuntime(
                session.httpBaseUri.resolve(advertisedUri.path),
                message.revision,
                expectedSha256: message.sha256,
                expectedSignature: message.signature,
                artifactType: message.artifactType,
                baseRevision: message.baseRevision,
                changedPaths: List.unmodifiable(_pendingChangedPaths),
              ),
            );
          }
        case LogMessage():
          _appendLog(message.level, message.message);
        case ErrorMessage():
          _appendLog('error', message.message);
          state = state.copyWith(error: message.message);
        case ManifestMessage():
          state = state.copyWith(manifest: message);
          final session = state.session;
          if (session != null &&
              message.runtimeRevision > state.runtimeRevision) {
            unawaited(
              _downloadRuntime(
                session.httpBaseUri.resolve('/runtime'),
                message.runtimeRevision,
                expectedSha256: null,
                expectedSignature: null,
                artifactType: RuntimeArtifactType.full,
                baseRevision: null,
                changedPaths: const [],
              ),
            );
          }
        case RegisterDeviceMessage():
        case HotReloadMessage():
        case HotReloadResultMessage():
          break;
      }
    } catch (error) {
      _appendLog('error', 'Invalid server message: $error');
    }
  }

  Future<void> _downloadRuntime(
    Uri uri,
    int revision, {
    required String? expectedSha256,
    required String? expectedSignature,
    required RuntimeArtifactType artifactType,
    required int? baseRevision,
    required List<String> changedPaths,
  }) async {
    if (_runtimeOperationActive) {
      _queuedRuntimes[revision] = _QueuedRuntime(
        uri: uri,
        revision: revision,
        expectedSha256: expectedSha256,
        expectedSignature: expectedSignature,
        artifactType: artifactType,
        baseRevision: baseRevision,
        changedPaths: changedPaths,
      );
      return;
    }
    _runtimeOperationActive = true;
    state = state.copyWith(runtimeLoading: true, clearError: true);
    final stopwatch = Stopwatch()..start();
    try {
      final session = state.session!;
      final response = await http
          .get(uri, headers: _headers(session))
          .timeout(const Duration(minutes: 5));
      if (response.statusCode != HttpStatus.ok) {
        throw HttpException(
          'Runtime request returned HTTP ${response.statusCode}.',
        );
      }
      if (response.bodyBytes.length > 256 * 1024 * 1024) {
        throw const FormatException('Runtime artifact exceeds 256 MB.');
      }
      final actualSha = sha256.convert(response.bodyBytes).toString();
      final actualSignature = Hmac(
        sha256,
        utf8.encode(session.token),
      ).convert(response.bodyBytes).toString();
      expectedSha256 ??= response.headers['x-fluttergo-sha256'];
      expectedSignature ??= response.headers['x-fluttergo-signature'];
      if (expectedSha256 == null || actualSha != expectedSha256) {
        throw const FormatException('Runtime checksum verification failed.');
      }
      if (expectedSignature == null || actualSignature != expectedSignature) {
        throw const FormatException('Runtime signature verification failed.');
      }

      final archive = ZipDecoder().decodeBytes(response.bodyBytes);
      final manifestEntry = archive.findFile('fluttergo-manifest.json');
      if (manifestEntry == null) {
        throw const FormatException('Runtime manifest is missing.');
      }
      final runtimeManifest = RuntimeManifest.decode(
        utf8.decode(manifestEntry.content as List<int>),
      );
      _validateRuntimeManifest(
        runtimeManifest,
        revision,
        artifactType: artifactType,
        baseRevision: baseRevision,
      );

      final support = await getApplicationSupportDirectory();
      final runtimeRoot = Directory(
        '${support.path}${Platform.pathSeparator}fluttergo-runtimes',
      )..createSync(recursive: true);
      var hotReloaded = false;
      String? hotReloadMessage;
      Directory? extractedDirectory;
      File? archiveFile;
      if (artifactType == RuntimeArtifactType.kernelPatch) {
        if (baseRevision != state.runtimeRevision) {
          throw StateError(
            'Kernel patch $revision requires runtime $baseRevision, '
            'but the device has ${state.runtimeRevision}.',
          );
        }
        final kernelEntry = archive.findFile(
          'assets/flutter_assets/kernel_blob.bin',
        );
        if (kernelEntry == null) {
          throw const FormatException('Kernel patch is missing its kernel.');
        }
        final patchDirectory = Directory(
          '${runtimeRoot.path}${Platform.pathSeparator}patch-$revision',
        );
        if (patchDirectory.existsSync()) {
          patchDirectory.deleteSync(recursive: true);
        }
        patchDirectory.createSync(recursive: true);
        final kernel = File(
          '${patchDirectory.path}${Platform.pathSeparator}kernel_blob.bin',
        );
        await kernel.writeAsBytes(
          kernelEntry.content as List<int>,
          flush: true,
        );
        (hotReloaded, hotReloadMessage) = await _tryHotReloadKernel(kernel);
        if (!hotReloaded) {
          throw StateError(
            'Kernel patch hot reload failed: '
            '${hotReloadMessage ?? 'unknown error'}',
          );
        }
      } else {
        archiveFile = File(
          '${runtimeRoot.path}${Platform.pathSeparator}runtime-$revision.apk',
        );
        await archiveFile.writeAsBytes(response.bodyBytes, flush: true);
        extractedDirectory = Directory(
          '${runtimeRoot.path}${Platform.pathSeparator}runtime-$revision',
        );
        if (extractedDirectory.existsSync()) {
          extractedDirectory.deleteSync(recursive: true);
        }
        extractedDirectory.createSync(recursive: true);
        await _extractArchiveSafely(archive, extractedDirectory);
        if (state.runtimeRevision >= 0 &&
            changedPaths.isNotEmpty &&
            changedPaths.every((path) => path.endsWith('.dart'))) {
          final kernel = File(
            '${extractedDirectory.path}${Platform.pathSeparator}assets'
            '${Platform.pathSeparator}flutter_assets'
            '${Platform.pathSeparator}kernel_blob.bin',
          );
          (hotReloaded, hotReloadMessage) = await _tryHotReloadKernel(kernel);
        }
      }

      if (!hotReloaded) {
        if (extractedDirectory == null || archiveFile == null) {
          throw StateError('A full runtime is required for hot restart.');
        }
        final bundleDirectory = Directory(
          '${extractedDirectory.path}${Platform.pathSeparator}assets'
          '${Platform.pathSeparator}${runtimeManifest.assetBundlePath}',
        );
        final result = await FlutterGoRuntime.loadBundle(
          archivePath: archiveFile.path,
          bundleDirectoryPath: bundleDirectory.path,
          assetBundlePath: runtimeManifest.assetBundlePath,
          enablePlugins: runtimeManifest.requiresDevelopmentClient,
        );
        _appendLog(
          'info',
          'Started runtime revision $revision in '
              '${result.loadedViews} preview surface(s).',
        );
        final runtimeInfo = await _waitForRuntimeInfo();
        await _restartRuntimeInView(
          runtimeInfo,
          bundleDirectory: bundleDirectory,
        );
      }
      stopwatch.stop();
      final reloadMode = hotReloaded
          ? ReloadMode.hotReload
          : ReloadMode.hotRestart;
      state = state.copyWith(
        runtimeRevision: revision,
        runtimeLoading: false,
        reloadMode: reloadMode,
        lastReloadMilliseconds: stopwatch.elapsedMilliseconds,
        clearError: true,
      );
      _socket?.sink.add(
        HotReloadResultMessage(
          revision: revision,
          succeeded: hotReloaded,
          elapsedMilliseconds: stopwatch.elapsedMilliseconds,
          message: hotReloadMessage,
        ).encode(),
      );
      _cleanupRuntimes(runtimeRoot, keep: 3);
    } catch (error, stackTrace) {
      _appendLog('error', 'Runtime load failed: $error');
      _socket?.sink.add(
        ErrorMessage(message: '$error', details: '$stackTrace').encode(),
      );
      state = state.copyWith(runtimeLoading: false, error: '$error');
    } finally {
      _runtimeOperationActive = false;
      _queuedRuntimes.removeWhere(
        (revision, _) => revision <= state.runtimeRevision,
      );
      if (_queuedRuntimes.isNotEmpty) {
        final queuedRevision = _queuedRuntimes.firstKey()!;
        final queued = _queuedRuntimes.remove(queuedRevision)!;
        unawaited(
          _downloadRuntime(
            queued.uri,
            queued.revision,
            expectedSha256: queued.expectedSha256,
            expectedSignature: queued.expectedSignature,
            artifactType: queued.artifactType,
            baseRevision: queued.baseRevision,
            changedPaths: queued.changedPaths,
          ),
        );
      }
    }
  }

  void _validateRuntimeManifest(
    RuntimeManifest runtime,
    int revision, {
    required RuntimeArtifactType artifactType,
    required int? baseRevision,
  }) {
    final server = state.manifest!;
    if (runtime.schemaVersion != 1 && runtime.schemaVersion != 2) {
      throw FormatException(
        'Unsupported runtime schema ${runtime.schemaVersion}.',
      );
    }
    if (runtime.revision != revision) {
      throw const FormatException('Runtime revision does not match response.');
    }
    if (runtime.engineRevision != server.engineRevision) {
      throw StateError(
        'Runtime engine ${runtime.engineRevision} does not match '
        'session engine ${server.engineRevision}.',
      );
    }
    if (runtime.projectName != server.projectName) {
      throw const FormatException('Runtime belongs to another project.');
    }
    if (runtime.artifactType != artifactType ||
        runtime.baseRevision != baseRevision) {
      throw const FormatException(
        'Runtime artifact metadata does not match its advertisement.',
      );
    }
  }

  Future<(bool, String?)> _tryHotReloadKernel(File kernel) async {
    final service = _vmService;
    final runtimeInfo = _runtimeInfo;
    if (service == null || runtimeInfo == null) {
      return (false, 'VM service is not ready; used hot restart.');
    }
    if (!kernel.existsSync()) {
      return (false, 'Updated kernel is missing; used hot restart.');
    }
    try {
      final report = await service.reloadSources(
        runtimeInfo.isolateId,
        force: true,
        pause: false,
        rootLibUri: kernel.uri.toString(),
      );
      if (report.success != true) {
        return (false, report.json?['notices']?.toString());
      }
      await service.callServiceExtension(
        'ext.flutter.reassemble',
        isolateId: runtimeInfo.isolateId,
      );
      _appendLog('info', 'State-preserving hot reload succeeded.');
      return (true, 'State preserved.');
    } catch (error) {
      _appendLog('warning', 'Hot reload rejected: $error');
      return (false, '$error');
    }
  }

  Future<void> _restartRuntimeInView(
    RuntimeInfo runtimeInfo, {
    required Directory bundleDirectory,
  }) async {
    final service = _vmService;
    if (service == null) {
      throw StateError('VM service is not ready for runtime bootstrap.');
    }
    final viewsResponse = await service.callMethod('_flutter.listViews');
    final views = (viewsResponse.json?['views'] as List<dynamic>? ?? const [])
        .cast<Map<dynamic, dynamic>>();
    final view = views.cast<Map<dynamic, dynamic>?>().firstWhere(
      (candidate) =>
          candidate?['isolate'] is Map &&
          (candidate!['isolate'] as Map<dynamic, dynamic>)['id'] ==
              runtimeInfo.isolateId,
      orElse: () => null,
    );
    final viewId = view?['id'] as String?;
    if (viewId == null) {
      throw StateError('Could not find the Flutter view for the runtime.');
    }
    final kernel = File(
      '${bundleDirectory.path}${Platform.pathSeparator}kernel_blob.bin',
    );
    _runtimeBootstrapActive = true;
    late final Response response;
    try {
      response = await service.callMethod(
        '_flutter.runInView',
        args: {
          'viewId': viewId,
          'mainScript': kernel.uri.toString(),
          'assetDirectory': bundleDirectory.uri.toString(),
        },
      );
    } finally {
      _runtimeBootstrapActive = false;
    }
    final restartedView = response.json?['view'] as Map<dynamic, dynamic>?;
    final restartedIsolate =
        restartedView?['isolate'] as Map<dynamic, dynamic>?;
    final restartedIsolateId = restartedIsolate?['id'] as String?;
    if (restartedIsolateId == null) {
      throw StateError('Runtime hot restart did not return an isolate.');
    }
    _runtimeInfo = RuntimeInfo(
      isolateId: restartedIsolateId,
      vmServiceUri: runtimeInfo.vmServiceUri,
    );
    await FlutterGoRuntime.refreshViews();
    _appendLog('info', 'Project kernel started in the preview isolate.');
  }

  Future<void> _connectDiagnostics(RuntimeInfo runtimeInfo) async {
    if (_runtimeBootstrapActive) {
      return;
    }
    final activeConnection = _diagnosticsConnection;
    if (activeConnection != null &&
        _runtimeInfo?.isolateId == runtimeInfo.isolateId) {
      await activeConnection;
      return;
    }
    final connection = _openDiagnostics(runtimeInfo);
    _diagnosticsConnection = connection;
    try {
      await connection;
    } finally {
      if (identical(_diagnosticsConnection, connection)) {
        _diagnosticsConnection = null;
      }
    }
  }

  Future<RuntimeInfo> _waitForRuntimeInfo() async {
    final deadline = DateTime.now().add(const Duration(seconds: 30));
    while (DateTime.now().isBefore(deadline)) {
      final runtimeInfo = await FlutterGoRuntime.currentRuntimeInfo;
      if (runtimeInfo != null) {
        await _connectDiagnostics(runtimeInfo);
        if (_vmService != null) {
          return runtimeInfo;
        }
      }
      await Future<void>.delayed(const Duration(milliseconds: 200));
    }
    throw TimeoutException(
      'The runtime isolate did not expose its VM service within 30 seconds.',
    );
  }

  Future<void> _openDiagnostics(RuntimeInfo runtimeInfo) async {
    await _closeDiagnostics();
    _runtimeInfo = runtimeInfo;
    try {
      final webSocketUri = convertToWebSocketUrl(
        serviceProtocolUrl: runtimeInfo.vmServiceUri,
      );
      final service = await vmServiceConnectUri(webSocketUri.toString());
      _vmService = service;
      await service.streamListen(EventStreams.kStdout);
      await service.streamListen(EventStreams.kStderr);
      await service.streamListen(EventStreams.kExtension);
      _stdoutSubscription = service.onStdoutEvent.listen(
        (event) => _handleVmTextEvent(event, 'info'),
      );
      _stderrSubscription = service.onStderrEvent.listen(
        (event) => _handleVmTextEvent(event, 'error'),
      );
      _extensionSubscription = service.onExtensionEvent.listen((event) {
        if (event.isolate?.id != _runtimeInfo?.isolateId) return;
        if (event.extensionKind == 'Flutter.Error') {
          final data = event.extensionData?.data;
          _appendLog('error', data?['exception']?.toString() ?? '$data');
          state = state.copyWith(
            error: data?['exception']?.toString() ?? 'Flutter runtime error',
          );
        }
      });
      _appendLog('info', 'Runtime diagnostics attached.');
    } catch (error) {
      _appendLog('warning', 'Could not attach runtime diagnostics: $error');
    }
  }

  void _handleVmTextEvent(Event event, String level) {
    if (event.isolate?.id != _runtimeInfo?.isolateId) return;
    final encoded = event.bytes;
    if (encoded == null) return;
    _appendLog(level, utf8.decode(base64Decode(encoded)).trimRight());
  }

  Future<void> _closeDiagnostics() async {
    await _stdoutSubscription?.cancel();
    await _stderrSubscription?.cancel();
    await _extensionSubscription?.cancel();
    _stdoutSubscription = null;
    _stderrSubscription = null;
    _extensionSubscription = null;
    _vmService?.dispose();
    _vmService = null;
    _runtimeInfo = null;
  }

  Future<void> _extractArchiveSafely(
    Archive archive,
    Directory destination,
  ) async {
    const maximumFiles = 10000;
    const maximumExpandedBytes = 512 * 1024 * 1024;
    if (archive.length > maximumFiles) {
      throw const FormatException('Runtime archive contains too many files.');
    }
    var expandedBytes = 0;
    final root = destination.absolute.path;
    for (final entry in archive) {
      final normalized = entry.name.replaceAll(r'\', '/');
      final segments = normalized.split('/');
      if (normalized.startsWith('/') ||
          segments.any((segment) => segment == '..')) {
        throw FormatException('Unsafe runtime archive path: ${entry.name}');
      }
      final target = File(
        '$root${Platform.pathSeparator}'
        '${segments.join(Platform.pathSeparator)}',
      ).absolute;
      if (target.path != root &&
          !target.path.startsWith('$root${Platform.pathSeparator}')) {
        throw FormatException('Runtime archive path escaped its directory.');
      }
      if (!entry.isFile) {
        Directory(target.path).createSync(recursive: true);
        continue;
      }
      expandedBytes += entry.size;
      if (expandedBytes > maximumExpandedBytes) {
        throw const FormatException('Runtime archive expands beyond 512 MB.');
      }
      target.parent.createSync(recursive: true);
      await target.writeAsBytes(entry.content as List<int>, flush: true);
    }
  }

  void _cleanupRuntimes(Directory root, {required int keep}) {
    final revisions = root
        .listSync()
        .where(
          (entity) => RegExp(r'^(runtime|patch)-\d+(\.apk)?$').hasMatch(
            entity.uri.pathSegments.lastWhere((segment) => segment.isNotEmpty),
          ),
        )
        .toList();
    revisions.sort(
      (left, right) =>
          right.statSync().modified.compareTo(left.statSync().modified),
    );
    for (final entity in revisions.skip(keep * 2)) {
      entity.deleteSync(recursive: true);
    }
  }

  Map<String, String> _headers(FlutterGoSession session, {bool json = false}) {
    return {
      'x-fluttergo-token': session.token,
      if (json) HttpHeaders.contentTypeHeader: 'application/json',
    };
  }

  void _scheduleReconnect() {
    if (_intentionalDisconnect || state.session == null) return;
    _reconnectTimer?.cancel();
    final seconds = (1 << _reconnectAttempt.clamp(0, 4)).clamp(1, 16);
    _reconnectAttempt++;
    state = state.copyWith(status: ConnectionStatus.reconnecting);
    _appendLog('warning', 'Connection lost. Retrying in $seconds seconds.');
    _reconnectTimer = Timer(Duration(seconds: seconds), () async {
      try {
        await _connectSession(state.session!);
      } catch (error) {
        _appendLog('error', 'Reconnect failed: $error');
        _scheduleReconnect();
      }
    });
  }

  Future<void> disconnect() async {
    _intentionalDisconnect = true;
    _reconnectTimer?.cancel();
    await _socketSubscription?.cancel();
    await _socket?.sink.close();
    await _closeDiagnostics();
    await FlutterGoRuntime.stop();
    _socket = null;
    state = const SessionState();
  }

  void clearLogs() {
    state = state.copyWith(logs: const []);
  }

  void clearError() {
    state = state.copyWith(clearError: true);
  }

  void _fail(String message) {
    state = state.copyWith(status: ConnectionStatus.failed, error: message);
    _appendLog('error', message);
  }

  void _appendLog(String level, String message) {
    if (message.isEmpty) return;
    final logs = [...state.logs, SessionLog(level, message, DateTime.now())];
    state = state.copyWith(
      logs: logs.length > 500 ? logs.sublist(logs.length - 500) : logs,
    );
  }
}
