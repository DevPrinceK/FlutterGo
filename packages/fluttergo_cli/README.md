# fluttergo_cli

Command-line compiler and local development server for FlutterGo.

```bash
fluttergo start
fluttergo doctor
fluttergo build-client
fluttergo install-host
```

`start` watches a Flutter project, builds signed debug runtime archives, serves
them over authenticated HTTP, and coordinates reloads over WebSocket.

`start --experimental-resident-compiler` enables the prototype incremental
frontend-server path. The reliable default uses full debug bundle rebuilds plus
kernel-patch archives for Dart-only revisions.

`install-host` builds the universal Android host from the monorepo checkout and
installs it with `adb`.

This package is internal to the FlutterGo monorepo.
