import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:archive/archive_io.dart';
import 'package:crypto/crypto.dart';
import 'package:fluttergo_protocol/fluttergo_protocol.dart';
import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';

import 'project.dart';

class RuntimeArtifact {
  const RuntimeArtifact({
    required this.file,
    required this.revision,
    required this.sha256,
    required this.signature,
    required this.manifest,
    required this.type,
    required this.baseRevision,
  });

  final File file;
  final int revision;
  final String sha256;
  final String signature;
  final RuntimeManifest manifest;
  final RuntimeArtifactType type;
  final int? baseRevision;
}

class RuntimeArtifactBuilder {
  final FlutterProject project;
  final _ResidentKernelCompiler _residentCompiler;
  final bool enableResidentCompiler;
  bool _building = false;
  bool _buildAgain = false;
  int _requestedRevision = 0;
  List<String> _requestedChangedPaths = const [];

  RuntimeArtifactBuilder._(
    this.project,
    this._residentCompiler, {
    required this.enableResidentCompiler,
  });

  factory RuntimeArtifactBuilder.create(
    FlutterProject project, {
    bool enableResidentCompiler = false,
  }) {
    return RuntimeArtifactBuilder._(
      project,
      _ResidentKernelCompiler(project),
      enableResidentCompiler: enableResidentCompiler,
    );
  }

  Future<void> dispose() => _residentCompiler.dispose();

  Future<RuntimeArtifact?> requestBuild(
    int revision, {
    required void Function(String message) onLog,
    required String flutterVersion,
    required String engineRevision,
    required ProjectCapabilities capabilities,
    required List<int> signingKey,
    required List<String> changedPaths,
  }) async {
    _requestedRevision = revision;
    _requestedChangedPaths = List.unmodifiable(changedPaths);
    if (_building) {
      _buildAgain = true;
      return null;
    }

    RuntimeArtifact? artifact;
    do {
      _buildAgain = false;
      _building = true;
      final targetRevision = _requestedRevision;
      final targetChangedPaths = _requestedChangedPaths;
      artifact = await _build(
        targetRevision,
        onLog: onLog,
        flutterVersion: flutterVersion,
        engineRevision: engineRevision,
        capabilities: capabilities,
        signingKey: signingKey,
        changedPaths: targetChangedPaths,
      );
      _building = false;
    } while (_buildAgain);
    return artifact;
  }

  Future<RuntimeArtifact> _build(
    int revision, {
    required void Function(String message) onLog,
    required String flutterVersion,
    required String engineRevision,
    required ProjectCapabilities capabilities,
    required List<int> signingKey,
    required List<String> changedPaths,
  }) async {
    final canPatch =
        revision > 0 &&
        revision % 10 != 0 &&
        changedPaths.isNotEmpty &&
        changedPaths.every((path) => path.endsWith('.dart'));
    if (canPatch && enableResidentCompiler) {
      final patch = await _tryBuildKernelPatch(
        revision,
        onLog: onLog,
        flutterVersion: flutterVersion,
        engineRevision: engineRevision,
        capabilities: capabilities,
        signingKey: signingKey,
        changedPaths: changedPaths,
      );
      if (patch != null) return patch;
    }
    return _buildFull(
      revision,
      onLog: onLog,
      flutterVersion: flutterVersion,
      engineRevision: engineRevision,
      capabilities: capabilities,
      signingKey: signingKey,
      changedPaths: changedPaths,
      useKernelPatchArtifact: canPatch,
    );
  }

  Future<RuntimeArtifact?> _tryBuildKernelPatch(
    int revision, {
    required void Function(String message) onLog,
    required String flutterVersion,
    required String engineRevision,
    required ProjectCapabilities capabilities,
    required List<int> signingKey,
    required List<String> changedPaths,
  }) async {
    try {
      onLog('Compiling resident kernel patch for revision $revision...');
      final outputDirectory = Directory(
        p.join(project.root.path, '.dart_tool', 'fluttergo'),
      )..createSync(recursive: true);
      final kernel = await _residentCompiler.recompile(
        outputDirectory: outputDirectory,
        revision: revision,
        changedPaths: changedPaths,
        onLog: onLog,
      );
      final manifest = RuntimeManifest(
        schemaVersion: 2,
        projectName: project.name,
        revision: revision,
        flutterVersion: flutterVersion,
        engineRevision: engineRevision,
        entrypoint: 'main',
        assetBundlePath: 'flutter_assets',
        createdAt: DateTime.now().toUtc(),
        capabilities: capabilities.capabilities,
        nativePlugins: capabilities.nativePlugins,
        requiresDevelopmentClient: capabilities.requiresDevelopmentClient,
        artifactType: RuntimeArtifactType.kernelPatch,
        baseRevision: revision - 1,
      );
      return _packageArtifact(
        outputDirectory: outputDirectory,
        revision: revision,
        manifest: manifest,
        signingKey: signingKey,
        files: [kernel],
        bundleRoot: kernel.parent,
        onLog: onLog,
      );
    } catch (error) {
      onLog('Resident kernel patch unavailable; falling back: $error');
      await _residentCompiler.dispose();
      return null;
    }
  }

  Future<RuntimeArtifact> _buildFull(
    int revision, {
    required void Function(String message) onLog,
    required String flutterVersion,
    required String engineRevision,
    required ProjectCapabilities capabilities,
    required List<int> signingKey,
    required List<String> changedPaths,
    required bool useKernelPatchArtifact,
  }) async {
    onLog('Compiling Flutter debug kernel for revision $revision...');
    final process = await Process.start(
      'flutter',
      const ['build', 'bundle', '--debug'],
      workingDirectory: project.root.path,
      runInShell: true,
    );
    final output = StringBuffer();
    final subscriptions = <StreamSubscription<String>>[
      process.stdout
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .listen((line) {
            output.writeln(line);
            onLog(line);
          }),
      process.stderr
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .listen((line) {
            output.writeln(line);
            onLog(line);
          }),
    ];
    final exitCode = await process.exitCode;
    await Future.wait(
      subscriptions.map((subscription) => subscription.cancel()),
    );
    if (exitCode != 0) {
      throw StateError(
        'flutter build bundle failed with exit code $exitCode.\n$output',
      );
    }

    final bundle = Directory(
      p.join(project.root.path, 'build', 'flutter_assets'),
    );
    final kernel = File(p.join(bundle.path, 'kernel_blob.bin'));
    if (!kernel.existsSync()) {
      throw StateError(
        'The debug bundle did not contain kernel_blob.bin. '
        'FlutterGo requires a JIT/debug artifact.',
      );
    }

    final outputDirectory = Directory(
      p.join(project.root.path, '.dart_tool', 'fluttergo'),
    )..createSync(recursive: true);
    final artifactType = useKernelPatchArtifact
        ? RuntimeArtifactType.kernelPatch
        : RuntimeArtifactType.full;
    final manifest = RuntimeManifest(
      schemaVersion: 2,
      projectName: project.name,
      revision: revision,
      flutterVersion: flutterVersion,
      engineRevision: engineRevision,
      entrypoint: 'main',
      assetBundlePath: 'flutter_assets',
      createdAt: DateTime.now().toUtc(),
      capabilities: capabilities.capabilities,
      nativePlugins: capabilities.nativePlugins,
      requiresDevelopmentClient: capabilities.requiresDevelopmentClient,
      artifactType: artifactType,
      baseRevision: useKernelPatchArtifact ? revision - 1 : null,
    );
    final files = useKernelPatchArtifact
        ? <File>[kernel]
        : bundle.listSync(recursive: true).whereType<File>().toList();
    return _packageArtifact(
      outputDirectory: outputDirectory,
      revision: revision,
      manifest: manifest,
      signingKey: signingKey,
      files: files,
      bundleRoot: bundle,
      onLog: onLog,
    );
  }

  Future<RuntimeArtifact> _packageArtifact({
    required Directory outputDirectory,
    required int revision,
    required RuntimeManifest manifest,
    required List<int> signingKey,
    required List<File> files,
    required Directory bundleRoot,
    required void Function(String message) onLog,
  }) async {
    final runtimeFile = File(
      p.join(outputDirectory.path, 'runtime-$revision.apk'),
    );
    final encoder = ZipFileEncoder()..create(runtimeFile.path);
    encoder.addArchiveFile(
      ArchiveFile.string('fluttergo-manifest.json', manifest.encode()),
    );
    for (final file in files) {
      final relative = p
          .relative(file.path, from: bundleRoot.path)
          .replaceAll(r'\', '/');
      if (relative == 'isolate_snapshot_data' ||
          relative == 'vm_snapshot_data') {
        continue;
      }
      encoder.addFileSync(file, 'assets/flutter_assets/$relative');
    }
    await encoder.close();
    final digest = await sha256.bind(runtimeFile.openRead()).first;
    final signature = await Hmac(
      sha256,
      signingKey,
    ).bind(runtimeFile.openRead()).first;
    onLog(
      'Runtime revision $revision ready (${runtimeFile.lengthSync()} bytes).',
    );
    _deleteOldArtifacts(outputDirectory, keep: 12);
    return RuntimeArtifact(
      file: runtimeFile,
      revision: revision,
      sha256: digest.toString(),
      signature: signature.toString(),
      manifest: manifest,
      type: manifest.artifactType,
      baseRevision: manifest.baseRevision,
    );
  }

  void _deleteOldArtifacts(Directory directory, {required int keep}) {
    final artifacts =
        directory
            .listSync()
            .whereType<File>()
            .where((file) => p.basename(file.path).startsWith('runtime-'))
            .toList()
          ..sort(
            (left, right) =>
                right.lastModifiedSync().compareTo(left.lastModifiedSync()),
          );
    for (final artifact in artifacts.skip(keep)) {
      artifact.deleteSync();
    }
  }
}

class _ResidentKernelCompiler {
  _ResidentKernelCompiler(this.project);

  final FlutterProject project;
  Process? _process;
  StreamSubscription<String>? _stdoutSubscription;
  StreamSubscription<String>? _stderrSubscription;
  Completer<_CompilerResult>? _pendingResult;
  String? _boundaryKey;
  bool _sawDependenciesBoundary = false;
  final StringBuffer _diagnostics = StringBuffer();
  bool _initialized = false;
  File? _residentOutput;

  Future<File> recompile({
    required Directory outputDirectory,
    required int revision,
    required List<String> changedPaths,
    required void Function(String message) onLog,
  }) async {
    await _ensureStarted(outputDirectory, onLog: onLog);
    if (!_initialized) {
      await _sendCompile(onLog: onLog);
      _initialized = true;
      _accept();
    }
    final result = await _sendRecompile(changedPaths, onLog: onLog);
    if (result.errorCount > 0) {
      throw StateError(result.errorMessage ?? 'Compiler reported errors.');
    }
    _accept();
    final output = File(result.outputFilename);
    if (!output.existsSync()) {
      throw StateError('Resident compiler output is missing: ${output.path}');
    }
    final revisionKernel = File(
      p.join(outputDirectory.path, 'kernel-$revision', 'kernel_blob.bin'),
    );
    revisionKernel.parent.createSync(recursive: true);
    output.copySync(revisionKernel.path);
    return revisionKernel;
  }

  Future<void> _ensureStarted(
    Directory outputDirectory, {
    required void Function(String message) onLog,
  }) async {
    if (_process != null) return;
    final flutterRoot = await _flutterRoot();
    final platform = Platform.isWindows
        ? 'windows-x64'
        : Platform.isMacOS
        ? 'darwin-x64'
        : 'linux-x64';
    final executable = File(
      p.join(
        flutterRoot,
        'bin',
        'cache',
        'dart-sdk',
        'bin',
        Platform.isWindows ? 'dartaotruntime.exe' : 'dartaotruntime',
      ),
    );
    final frontendServer = _firstExistingFile([
      p.join(
        flutterRoot,
        'bin',
        'cache',
        'artifacts',
        'engine',
        platform,
        'frontend_server_aot.dart.snapshot',
      ),
      p.join(
        flutterRoot,
        'bin',
        'cache',
        'dart-sdk',
        'bin',
        'snapshots',
        'frontend_server_aot.dart.snapshot',
      ),
    ]);
    final sdkRoot = Directory(
      p.join(
        flutterRoot,
        'bin',
        'cache',
        'artifacts',
        'engine',
        'common',
        'flutter_patched_sdk',
      ),
    );
    if (!executable.existsSync()) {
      throw StateError('dartaotruntime was not found at ${executable.path}.');
    }
    if (!sdkRoot.existsSync()) {
      throw StateError('Flutter patched SDK was not found at ${sdkRoot.path}.');
    }
    final packages = File(
      p.join(project.root.path, '.dart_tool', 'package_config.json'),
    );
    if (!packages.existsSync()) {
      throw StateError('package_config.json is missing; run flutter pub get.');
    }
    _residentOutput = File(
      p.join(outputDirectory.path, 'resident-kernel.dill'),
    );
    final arguments = [
      frontendServer.path,
      '--sdk-root',
      '${sdkRoot.path}${p.separator}',
      '--incremental',
      '--target=flutter',
      '--experimental-emit-debug-metadata',
      '-Ddart.vm.profile=false',
      '-Ddart.vm.product=false',
      '--enable-asserts',
      '--track-widget-creation',
      '--packages',
      packages.path,
      '--output-dill',
      _residentOutput!.path,
      '--verbosity=error',
    ];
    onLog('Starting resident Flutter frontend server...');
    _process = await Process.start(
      executable.path,
      arguments,
      workingDirectory: project.root.path,
      runInShell: false,
    );
    _stdoutSubscription = _process!.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen(_handleStdout);
    _stderrSubscription = _process!.stderr
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen((line) {
          _diagnostics.writeln(line);
          onLog(line);
        });
    unawaited(
      _process!.exitCode.then((code) {
        if (code != 0 &&
            _pendingResult != null &&
            !_pendingResult!.isCompleted) {
          _pendingResult!.completeError(
            StateError('Resident compiler exited with code $code.'),
          );
        }
      }),
    );
  }

  Future<void> _sendCompile({
    required void Function(String message) onLog,
  }) async {
    final result = await _sendRequest(() {
      _process!.stdin.writeln('compile $_mainUri');
    });
    if (result.errorCount > 0) {
      throw StateError(
        result.errorMessage ?? 'Initial resident compile failed.',
      );
    }
    onLog('Resident compiler initialized.');
  }

  Future<_CompilerResult> _sendRecompile(
    List<String> changedPaths, {
    required void Function(String message) onLog,
  }) {
    return _sendRequest(() {
      final key = const Uuid().v4();
      _process!.stdin.writeln('recompile $_mainUri $key');
      for (final changedPath in changedPaths) {
        _process!.stdin.writeln(
          File(p.join(project.root.path, changedPath)).uri,
        );
      }
      _process!.stdin.writeln(key);
      onLog('Resident compiler invalidated ${changedPaths.length} file(s).');
    });
  }

  Future<_CompilerResult> _sendRequest(void Function() send) {
    if (_pendingResult != null && !_pendingResult!.isCompleted) {
      throw StateError('Resident compiler already has a pending request.');
    }
    _boundaryKey = null;
    _sawDependenciesBoundary = false;
    _diagnostics.clear();
    final completer = Completer<_CompilerResult>();
    _pendingResult = completer;
    send();
    return completer.future.timeout(const Duration(seconds: 30));
  }

  void _accept() {
    _process?.stdin.writeln('accept');
  }

  void _handleStdout(String line) {
    const resultPrefix = 'result ';
    if (_boundaryKey == null && line.startsWith(resultPrefix)) {
      _boundaryKey = line.substring(resultPrefix.length);
      return;
    }
    final boundary = _boundaryKey;
    final pending = _pendingResult;
    if (boundary != null && line.startsWith(boundary)) {
      if (!_sawDependenciesBoundary) {
        _sawDependenciesBoundary = true;
        return;
      }
      final delimiter = line.lastIndexOf(' ');
      if (delimiter <= boundary.length) {
        pending?.completeError(
          StateError('Resident compiler returned an invalid result line.'),
        );
        return;
      }
      final filename = line.substring(boundary.length + 1, delimiter);
      final errorCount = int.parse(line.substring(delimiter + 1).trim());
      pending?.complete(
        _CompilerResult(
          outputFilename: filename,
          errorCount: errorCount,
          errorMessage: _diagnostics.isEmpty ? null : _diagnostics.toString(),
        ),
      );
      return;
    }
    if (line.isNotEmpty && !line.startsWith('+') && !line.startsWith('-')) {
      _diagnostics.writeln(line);
    }
  }

  Uri get _mainUri => File(p.join(project.root.path, 'lib', 'main.dart')).uri;

  Future<String> _flutterRoot() async {
    final result = await Process.run('flutter', const [
      '--version',
      '--machine',
    ], runInShell: true);
    if (result.exitCode != 0) {
      throw StateError('Could not inspect Flutter root.\n${result.stderr}');
    }
    final json = jsonDecode(result.stdout as String) as Map<String, dynamic>;
    final flutterRoot = json['flutterRoot'] as String?;
    if (flutterRoot == null || flutterRoot.isEmpty) {
      throw StateError(
        'flutter --version --machine did not report flutterRoot.',
      );
    }
    return flutterRoot;
  }

  File _firstExistingFile(List<String> paths) {
    for (final path in paths) {
      final file = File(path);
      if (file.existsSync()) return file;
    }
    throw StateError('Flutter frontend_server snapshot was not found.');
  }

  Future<void> dispose() async {
    final process = _process;
    _process = null;
    _initialized = false;
    await _stdoutSubscription?.cancel();
    await _stderrSubscription?.cancel();
    _stdoutSubscription = null;
    _stderrSubscription = null;
    process?.kill();
  }
}

class _CompilerResult {
  const _CompilerResult({
    required this.outputFilename,
    required this.errorCount,
    required this.errorMessage,
  });

  final String outputFilename;
  final int errorCount;
  final String? errorMessage;
}
