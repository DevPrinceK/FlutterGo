import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

class FlutterGoRuntime {
  static const MethodChannel _channel = MethodChannel('fluttergo_runtime');
  static final StreamController<RuntimeInfo> _runtimeInfoController =
      StreamController<RuntimeInfo>.broadcast();
  static bool _initialized = false;

  static Stream<RuntimeInfo> get runtimeInfo {
    _ensureInitialized();
    return _runtimeInfoController.stream;
  }

  static Future<RuntimeLoadResult> loadBundle({
    required String archivePath,
    required String bundleDirectoryPath,
    required String assetBundlePath,
    bool enablePlugins = false,
  }) async {
    _ensureInitialized();
    final result = await _channel
        .invokeMapMethod<String, Object?>('loadBundle', {
          'archivePath': archivePath,
          'bundleDirectoryPath': bundleDirectoryPath,
          'assetBundlePath': assetBundlePath,
          'enablePlugins': enablePlugins,
        });
    return RuntimeLoadResult(
      loadedViews: result?['loadedViews'] as int? ?? 0,
      archivePath: result?['archivePath'] as String? ?? archivePath,
    );
  }

  static Future<void> stop() => _channel.invokeMethod<void>('stop');

  static Future<void> refreshViews() =>
      _channel.invokeMethod<void>('refreshViews');

  static Future<bool> get isDynamicRuntimeSupported async {
    return await _channel.invokeMethod<bool>('isSupported') ?? false;
  }

  static Future<RuntimeInfo?> get currentRuntimeInfo async {
    _ensureInitialized();
    final result = await _channel.invokeMapMethod<String, Object?>(
      'getRuntimeInfo',
    );
    if (result == null || result['isolateId'] == null) return null;
    return RuntimeInfo.fromMap(result);
  }

  static void _ensureInitialized() {
    if (_initialized) return;
    _initialized = true;
    _channel.setMethodCallHandler((call) async {
      if (call.method != 'runtimeInfo') return;
      final arguments = Map<String, Object?>.from(
        call.arguments as Map<dynamic, dynamic>,
      );
      _runtimeInfoController.add(RuntimeInfo.fromMap(arguments));
    });
  }
}

@immutable
class RuntimeLoadResult {
  const RuntimeLoadResult({
    required this.loadedViews,
    required this.archivePath,
  });

  final int loadedViews;
  final String archivePath;
}

@immutable
class RuntimeInfo {
  const RuntimeInfo({required this.isolateId, required this.vmServiceUri});

  final String isolateId;
  final Uri vmServiceUri;

  factory RuntimeInfo.fromMap(Map<String, Object?> map) {
    return RuntimeInfo(
      isolateId: map['isolateId'] as String,
      vmServiceUri: Uri.parse(map['vmServiceUri'] as String),
    );
  }
}

class FlutterGoRuntimeView extends StatelessWidget {
  const FlutterGoRuntimeView({super.key});

  @override
  Widget build(BuildContext context) {
    if (defaultTargetPlatform != TargetPlatform.android) {
      return const Center(
        child: Text('The FlutterGo runtime is currently Android-only.'),
      );
    }
    return PlatformViewLink(
      viewType: 'fluttergo/runtime-view',
      surfaceFactory: (context, controller) => AndroidViewSurface(
        controller: controller as AndroidViewController,
        gestureRecognizers: {
          Factory<OneSequenceGestureRecognizer>(() => EagerGestureRecognizer()),
        },
        hitTestBehavior: PlatformViewHitTestBehavior.opaque,
      ),
      onCreatePlatformView: (params) {
        return PlatformViewsService.initExpensiveAndroidView(
            id: params.id,
            viewType: 'fluttergo/runtime-view',
            layoutDirection: TextDirection.ltr,
            creationParamsCodec: const StandardMessageCodec(),
          )
          ..addOnPlatformViewCreatedListener(params.onPlatformViewCreated)
          ..create();
      },
    );
  }
}
