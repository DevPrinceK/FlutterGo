# fluttergo_runtime

Android runtime plugin used by the FlutterGo mobile host.

It owns the secondary `FlutterEngine`, external runtime `AssetManager`,
hybrid-composition preview view, runtime isolate reporting, and surface refresh
needed after VM-service bootstrap.

```dart
const FlutterGoRuntimeView()
```

The dynamic loader is debug-only and Android-only. Applications normally use
this package through `apps/fluttergo_mobile`.
