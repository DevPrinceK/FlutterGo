import 'dart:convert';

sealed class FlutterGoMessage {
  const FlutterGoMessage(this.type);

  final String type;

  Map<String, Object?> toJson();

  String encode() => jsonEncode(toJson());

  static FlutterGoMessage decode(String source) {
    final value = jsonDecode(source);
    if (value is! Map<String, dynamic>) {
      throw const FormatException('FlutterGo messages must be JSON objects.');
    }
    return fromJson(value);
  }

  static FlutterGoMessage fromJson(Map<String, dynamic> json) {
    return switch (json['type']) {
      'register' => RegisterDeviceMessage.fromJson(json),
      'reload' => ReloadMessage.fromJson(json),
      'runtime-ready' => RuntimeReadyMessage.fromJson(json),
      'hot-reload' => HotReloadMessage.fromJson(json),
      'hot-reload-result' => HotReloadResultMessage.fromJson(json),
      'log' => LogMessage.fromJson(json),
      'error' => ErrorMessage.fromJson(json),
      'manifest' => ManifestMessage.fromJson(json),
      final type => throw FormatException('Unknown FlutterGo message: $type'),
    };
  }
}

final class RegisterDeviceMessage extends FlutterGoMessage {
  const RegisterDeviceMessage({
    required this.deviceId,
    required this.platform,
    required this.token,
    this.name,
    this.engineRevision,
    this.nativePlugins = const [],
  }) : super('register');

  final String deviceId;
  final String platform;
  final String token;
  final String? name;
  final String? engineRevision;
  final List<String> nativePlugins;

  factory RegisterDeviceMessage.fromJson(Map<String, dynamic> json) {
    return RegisterDeviceMessage(
      deviceId: json['deviceId'] as String,
      platform: json['platform'] as String,
      token: json['token'] as String? ?? '',
      name: json['name'] as String?,
      engineRevision: json['engineRevision'] as String?,
      nativePlugins: (json['nativePlugins'] as List<dynamic>? ?? const [])
          .cast<String>(),
    );
  }

  @override
  Map<String, Object?> toJson() => {
    'type': type,
    'deviceId': deviceId,
    'platform': platform,
    'token': token,
    if (name != null) 'name': name,
    if (engineRevision != null) 'engineRevision': engineRevision,
    'nativePlugins': nativePlugins,
  };
}

final class ReloadMessage extends FlutterGoMessage {
  const ReloadMessage({required this.revision, required this.changedPaths})
    : super('reload');

  final int revision;
  final List<String> changedPaths;

  factory ReloadMessage.fromJson(Map<String, dynamic> json) {
    return ReloadMessage(
      revision: json['revision'] as int? ?? 0,
      changedPaths: (json['changedPaths'] as List<dynamic>? ?? const [])
          .cast<String>(),
    );
  }

  @override
  Map<String, Object?> toJson() => {
    'type': type,
    'revision': revision,
    'changedPaths': changedPaths,
  };
}

final class RuntimeReadyMessage extends FlutterGoMessage {
  const RuntimeReadyMessage({
    required this.revision,
    required this.runtimeUrl,
    required this.sha256,
    required this.signature,
    required this.artifactType,
    required this.baseRevision,
    required this.sizeBytes,
  }) : super('runtime-ready');

  final int revision;
  final String runtimeUrl;
  final String sha256;
  final String signature;
  final RuntimeArtifactType artifactType;
  final int? baseRevision;
  final int sizeBytes;

  factory RuntimeReadyMessage.fromJson(Map<String, dynamic> json) {
    return RuntimeReadyMessage(
      revision: json['revision'] as int,
      runtimeUrl: json['runtimeUrl'] as String,
      sha256: json['sha256'] as String,
      signature: json['signature'] as String,
      artifactType: RuntimeArtifactType.fromWireName(
        json['artifactType'] as String? ?? 'full',
      ),
      baseRevision: json['baseRevision'] as int?,
      sizeBytes: json['sizeBytes'] as int? ?? 0,
    );
  }

  @override
  Map<String, Object?> toJson() => {
    'type': type,
    'revision': revision,
    'runtimeUrl': runtimeUrl,
    'sha256': sha256,
    'signature': signature,
    'artifactType': artifactType.wireName,
    if (baseRevision != null) 'baseRevision': baseRevision,
    'sizeBytes': sizeBytes,
  };
}

enum RuntimeArtifactType {
  full('full'),
  kernelPatch('kernel-patch');

  const RuntimeArtifactType(this.wireName);

  final String wireName;

  static RuntimeArtifactType fromWireName(String value) {
    return values.firstWhere(
      (type) => type.wireName == value,
      orElse: () =>
          throw FormatException('Unknown runtime artifact type: $value'),
    );
  }
}

final class HotReloadMessage extends FlutterGoMessage {
  const HotReloadMessage({required this.revision, required this.runtimeUrl})
    : super('hot-reload');

  final int revision;
  final String runtimeUrl;

  factory HotReloadMessage.fromJson(Map<String, dynamic> json) {
    return HotReloadMessage(
      revision: json['revision'] as int,
      runtimeUrl: json['runtimeUrl'] as String,
    );
  }

  @override
  Map<String, Object?> toJson() => {
    'type': type,
    'revision': revision,
    'runtimeUrl': runtimeUrl,
  };
}

final class HotReloadResultMessage extends FlutterGoMessage {
  const HotReloadResultMessage({
    required this.revision,
    required this.succeeded,
    required this.elapsedMilliseconds,
    this.message,
  }) : super('hot-reload-result');

  final int revision;
  final bool succeeded;
  final int elapsedMilliseconds;
  final String? message;

  factory HotReloadResultMessage.fromJson(Map<String, dynamic> json) {
    return HotReloadResultMessage(
      revision: json['revision'] as int,
      succeeded: json['succeeded'] as bool,
      elapsedMilliseconds: json['elapsedMilliseconds'] as int? ?? 0,
      message: json['message'] as String?,
    );
  }

  @override
  Map<String, Object?> toJson() => {
    'type': type,
    'revision': revision,
    'succeeded': succeeded,
    'elapsedMilliseconds': elapsedMilliseconds,
    if (message != null) 'message': message,
  };
}

final class LogMessage extends FlutterGoMessage {
  const LogMessage({required this.level, required this.message}) : super('log');

  final String level;
  final String message;

  factory LogMessage.fromJson(Map<String, dynamic> json) {
    return LogMessage(
      level: json['level'] as String? ?? 'info',
      message: json['message'] as String,
    );
  }

  @override
  Map<String, Object?> toJson() => {
    'type': type,
    'level': level,
    'message': message,
  };
}

final class ErrorMessage extends FlutterGoMessage {
  const ErrorMessage({required this.message, this.details}) : super('error');

  final String message;
  final String? details;

  factory ErrorMessage.fromJson(Map<String, dynamic> json) {
    return ErrorMessage(
      message: json['message'] as String,
      details: json['details'] as String?,
    );
  }

  @override
  Map<String, Object?> toJson() => {
    'type': type,
    'message': message,
    if (details != null) 'details': details,
  };
}

final class ManifestMessage extends FlutterGoMessage {
  const ManifestMessage({
    required this.projectName,
    required this.sessionId,
    required this.sdkVersion,
    required this.engineRevision,
    required this.httpUrl,
    required this.webSocketUrl,
    required this.runtimeRevision,
    required this.capabilities,
    required this.nativePlugins,
    required this.requiresDevelopmentClient,
  }) : super('manifest');

  final String projectName;
  final String sessionId;
  final String sdkVersion;
  final String engineRevision;
  final String httpUrl;
  final String webSocketUrl;
  final int runtimeRevision;
  final List<String> capabilities;
  final List<String> nativePlugins;
  final bool requiresDevelopmentClient;

  factory ManifestMessage.fromJson(Map<String, dynamic> json) {
    return ManifestMessage(
      projectName: json['projectName'] as String,
      sessionId: json['sessionId'] as String,
      sdkVersion: json['sdkVersion'] as String,
      engineRevision: json['engineRevision'] as String,
      httpUrl: json['httpUrl'] as String,
      webSocketUrl: json['webSocketUrl'] as String,
      runtimeRevision: json['runtimeRevision'] as int? ?? 0,
      capabilities: (json['capabilities'] as List<dynamic>? ?? const [])
          .cast<String>(),
      nativePlugins: (json['nativePlugins'] as List<dynamic>? ?? const [])
          .cast<String>(),
      requiresDevelopmentClient:
          json['requiresDevelopmentClient'] as bool? ?? false,
    );
  }

  @override
  Map<String, Object?> toJson() => {
    'type': type,
    'projectName': projectName,
    'sessionId': sessionId,
    'sdkVersion': sdkVersion,
    'engineRevision': engineRevision,
    'httpUrl': httpUrl,
    'webSocketUrl': webSocketUrl,
    'runtimeRevision': runtimeRevision,
    'capabilities': capabilities,
    'nativePlugins': nativePlugins,
    'requiresDevelopmentClient': requiresDevelopmentClient,
  };
}

final class RuntimeManifest {
  const RuntimeManifest({
    required this.schemaVersion,
    required this.projectName,
    required this.revision,
    required this.flutterVersion,
    required this.engineRevision,
    required this.entrypoint,
    required this.assetBundlePath,
    required this.createdAt,
    required this.capabilities,
    required this.nativePlugins,
    required this.requiresDevelopmentClient,
    required this.artifactType,
    required this.baseRevision,
  });

  final int schemaVersion;
  final String projectName;
  final int revision;
  final String flutterVersion;
  final String engineRevision;
  final String entrypoint;
  final String assetBundlePath;
  final DateTime createdAt;
  final List<String> capabilities;
  final List<String> nativePlugins;
  final bool requiresDevelopmentClient;
  final RuntimeArtifactType artifactType;
  final int? baseRevision;

  factory RuntimeManifest.decode(String source) {
    final json = jsonDecode(source);
    if (json is! Map<String, dynamic>) {
      throw const FormatException('Runtime manifest must be a JSON object.');
    }
    return RuntimeManifest.fromJson(json);
  }

  factory RuntimeManifest.fromJson(Map<String, dynamic> json) {
    return RuntimeManifest(
      schemaVersion: json['schemaVersion'] as int,
      projectName: json['projectName'] as String,
      revision: json['revision'] as int,
      flutterVersion: json['flutterVersion'] as String,
      engineRevision: json['engineRevision'] as String,
      entrypoint: json['entrypoint'] as String? ?? 'main',
      assetBundlePath: json['assetBundlePath'] as String? ?? 'flutter_assets',
      createdAt: DateTime.parse(json['createdAt'] as String),
      capabilities: (json['capabilities'] as List<dynamic>? ?? const [])
          .cast<String>(),
      nativePlugins: (json['nativePlugins'] as List<dynamic>? ?? const [])
          .cast<String>(),
      requiresDevelopmentClient:
          json['requiresDevelopmentClient'] as bool? ?? false,
      artifactType: RuntimeArtifactType.fromWireName(
        json['artifactType'] as String? ?? 'full',
      ),
      baseRevision: json['baseRevision'] as int?,
    );
  }

  Map<String, Object?> toJson() => {
    'schemaVersion': schemaVersion,
    'projectName': projectName,
    'revision': revision,
    'flutterVersion': flutterVersion,
    'engineRevision': engineRevision,
    'entrypoint': entrypoint,
    'assetBundlePath': assetBundlePath,
    'createdAt': createdAt.toUtc().toIso8601String(),
    'capabilities': capabilities,
    'nativePlugins': nativePlugins,
    'requiresDevelopmentClient': requiresDevelopmentClient,
    'artifactType': artifactType.wireName,
    if (baseRevision != null) 'baseRevision': baseRevision,
  };

  String encode() => jsonEncode(toJson());
}

final class FlutterGoSession {
  const FlutterGoSession({
    required this.server,
    required this.port,
    required this.wsPort,
    required this.sessionId,
    required this.token,
  });

  final String server;
  final int port;
  final int wsPort;
  final String sessionId;
  final String token;

  Uri get httpBaseUri => Uri(scheme: 'http', host: server, port: port);
  Uri get webSocketUri => Uri(scheme: 'ws', host: server, port: wsPort);

  factory FlutterGoSession.decode(String source) {
    final json = jsonDecode(source);
    if (json is! Map<String, dynamic>) {
      throw const FormatException('QR payload must be a JSON object.');
    }
    return FlutterGoSession.fromJson(json);
  }

  factory FlutterGoSession.fromJson(Map<String, dynamic> json) {
    return FlutterGoSession(
      server: json['server'] as String,
      port: json['port'] as int,
      wsPort: json['wsPort'] as int,
      sessionId: json['sessionId'] as String? ?? '',
      token: json['token'] as String? ?? '',
    );
  }

  Map<String, Object?> toJson() => {
    'server': server,
    'port': port,
    'wsPort': wsPort,
    'sessionId': sessionId,
    'token': token,
  };

  String encode() => jsonEncode(toJson());
}
