# fluttergo_mobile

Android FlutterGo preview host.

The app scans a `fluttergo start` QR code, registers with the local development
server, downloads signed runtime archives, and renders the target project in a
secondary Flutter engine through `fluttergo_runtime`.

For normal development, install it with:

```bash
fluttergo install-host
```

The host is debug-only and must use the same Flutter engine revision as the
served project.
