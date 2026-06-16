# fluttergo_protocol

Shared JSON messages used by the FlutterGo CLI and mobile host.

The package defines authenticated session payloads, device registration,
manifests, reload notifications, runtime-ready messages, logs, errors, and hot
reload results. Keeping these models in one Dart package prevents the server and
client from drifting.

```dart
final message = FlutterGoMessage.decode(source);
final session = FlutterGoSession.decode(qrPayload);
```

This package is internal to the FlutterGo monorepo.
