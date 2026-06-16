# FlutterGo

![FlutterGo logo](docs/assets/fluttergo-logo-concept.png)

**FlutterGo v0.1.0** is an Android public alpha for previewing Flutter apps
inside a preinstalled host, inspired by the Expo Go workflow.

The goal is simple: start a local server, scan a QR code, and run real Flutter
code on a device without rebuilding and reinstalling an APK for every edit.

This is not a widget renderer or a JSON-driven clone of Flutter. FlutterGo
loads a debug Flutter kernel and asset bundle, starts it in a secondary Android
Flutter engine, and uses the VM service for reloads.

## Current Status

FlutterGo v0.1.0 proves the core technical path:

- Android host app with QR/manual connection.
- Local Dart CLI and authenticated development server.
- Signed runtime archives with SHA-256 and session-keyed HMAC verification.
- Real downloaded Flutter/Dart execution in a secondary engine.
- Project assets rendered from the downloaded bundle.
- Touch input routed into the downloaded app.
- Dart hot reload with state preservation.
- Native-plugin detection and generated Android development clients.
- Scripted Android emulator E2E verification.

![FlutterGo hot reload proof](docs/assets/fluttergo-hot-reload.png)

In the screenshot above, the app title was edited on the development machine,
the counter state stayed at `3`, and the runtime chip reports a successful hot
reload.

## Quick Start

Requirements:

- Flutter `3.38.7` stable.
- Android SDK and `adb`.
- Android emulator or physical Android device on the same local network.
- Windows is the best-tested development environment for v0.1.0.

Install the CLI from this checkout:

```bash
dart pub global activate --source path packages/fluttergo_cli
```

Build and install the Android host:

```bash
fluttergo install-host
```

Start the example project:

```bash
cd examples/counter_app
fluttergo start
```

Open FlutterGo on the device and scan the QR code printed by the CLI. Edit
`examples/counter_app/lib/main.dart`; Dart-only changes are rebuilt and pushed
to the connected device.

For automated verification on Windows:

```powershell
.\tool\e2e_android.ps1
```

The script builds the host, installs it, starts the server, launches a session,
taps the counter, edits source, waits for hot reload, and captures the final
screenshot in `artifacts/`.

## CLI

```text
fluttergo start          Build, serve, watch, and print a connection QR
fluttergo doctor         Inspect project compatibility
fluttergo build-client   Build an Android host with project native plugins
fluttergo install-host   Build and adb-install the universal Android host
```

Experimental:

```bash
fluttergo start --experimental-resident-compiler
```

The resident compiler path can emit tiny incremental kernel artifacts for
Dart-only edits. It is off by default because the tested Android debug engine
rejected raw frontend-server deltas. The default path prioritizes reliable
dynamic execution.

## How It Works

```text
Flutter project
  -> fluttergo CLI
  -> local authenticated HTTP/WebSocket server
  -> FlutterGo Android host
  -> secondary FlutterEngine
  -> downloaded debug kernel + assets
```

The CLI compiles the target project with `flutter build bundle --debug`, signs
the runtime archive for the current session, and serves immutable runtime
revisions. The Android host downloads and verifies the archive, extracts it
safely, then asks a child Flutter engine to run the downloaded kernel and asset
bundle.

Subsequent Dart-only edits are sent as kernel-patch artifacts when possible.
The host calls `reloadSources` and `ext.flutter.reassemble` through the child
engine's VM service. If Flutter accepts the reload, widget state is preserved.

## Repository Layout

```text
apps/fluttergo_mobile       Android scanner and preview host
packages/fluttergo_cli      CLI, compiler, watcher, and local server
packages/fluttergo_protocol Shared authenticated protocol models
packages/fluttergo_runtime  Android secondary-engine runtime plugin
examples/counter_app        Demo app used by tests and screenshots
tool/e2e_android.ps1        Android emulator E2E verification script
docs/                       Architecture, policy, and contributor notes
branding/                   Logo source assets
```

## Security Model

FlutterGo intentionally executes downloaded debug Flutter code. That is the
point of the project, and it is also why v0.1.0 is a local development tool.

Current guardrails:

- Debuggable Android host only.
- Session-scoped random token in each QR payload.
- Constant-time token checks for HTTP and WebSocket registration.
- Token expiry through `--session-ttl-minutes`.
- SHA-256 and HMAC verification before runtime extraction.
- ZIP traversal, file-count, and expanded-size checks.
- Engine revision metadata in host and runtime manifests.
- Native plugins require a generated development client.

Do not use FlutterGo as a production runtime.

## Limits In v0.1.0

- Android only.
- Debug/JIT only.
- Host and served project must use the same Flutter engine revision.
- Universal host supports Dart-only Flutter projects.
- Native plugins require `fluttergo build-client`.
- iOS needs a separate development-client strategy.
- Reload latency is still above the long-term sub-second target.

## Roadmap

The next useful work is focused and practical:

- Tighten first-run setup and diagnostics.
- Expand Android device/API compatibility testing.
- Improve reload latency without sacrificing reliability.
- Make generated development clients easier to build and install.
- Add a trust prompt before connecting to a new server.
- Publish a plugin compatibility matrix.
- Explore iOS through generated development clients, not a universal App Store
  host.

See:

- [Runtime Architecture](docs/runtime-architecture.md)
- [Distribution And Security](docs/distribution-security.md)
- [iOS Strategy](docs/ios-strategy.md)
- [Initial Issues](docs/initial-issues.md)
- [Contributing](CONTRIBUTING.md)

## Contributing

FlutterGo is early, but the hard part is no longer theoretical. If you care
about Flutter tooling, Android embedding, VM service reload behavior, or
developer experience, there is room to help.

Good first areas:

- Android compatibility testing.
- CLI setup and error messages.
- Runtime diagnostics.
- Dev-client generation.
- Documentation from real devices.
- Reproducible examples for plugins.

Please read [CONTRIBUTING.md](CONTRIBUTING.md) before opening a pull request.
