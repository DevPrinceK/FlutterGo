# Initial Issues

Use these as starter GitHub issues after the repository is connected.

## Good First Issues

### Improve `fluttergo doctor` output

Add clearer diagnostics for Flutter version, Android SDK, `adb`, connected
devices, host engine revision, project engine revision, and native plugin
detection.

Labels: `good first issue`, `cli`, `diagnostics`

### Add README screenshots for the scanner and logs tabs

Capture clean screenshots from a reliable device run and add them to
`docs/assets/`. Keep the README focused; put extra screenshots in `docs/demo.md`.

Labels: `good first issue`, `docs`

### Document a physical-device setup path

Add notes for Android phones on the same Wi-Fi network, including firewall
checks and common LAN discovery failures.

Labels: `good first issue`, `docs`, `android`

## Runtime And Android

### Investigate black first frame on plain host launch

On the tested emulator, launching the host directly can produce a black screen
even though Dart starts and the VM service is available. The deep-link E2E flow
renders correctly. Capture a minimal repro, compare Skia/Impeller behavior, and
decide whether this is emulator-specific or a host startup issue.

Labels: `bug`, `android`, `runtime`

### Build an Android compatibility matrix

Run the E2E script across API levels and emulator/device models. Record runtime
load, hot reload, asset loading, touch input, and renderer behavior.

Labels: `compatibility`, `android`, `runtime`

### Add a trust prompt before connecting to a new server

Before accepting a QR/deep-link session, show server IP, project name when
available, token expiry, and a clear local-network trust warning.

Labels: `security`, `mobile host`

## Performance

### Measure reload timings separately

Break reload time into build, package, download, extract, VM-service reload, and
Flutter reassemble phases. Write results into server logs and `/health`.

Labels: `performance`, `cli`, `runtime`

### Continue resident compiler research

The experimental resident compiler can produce tiny frontend-server deltas, but
the tested Android debug engine rejected those raw deltas. Investigate an
engine-compatible handoff or keep the path clearly gated.

Labels: `performance`, `runtime`, `research`

## Development Clients

### Improve native-plugin development client UX

Make `fluttergo build-client` and `fluttergo install-host` converge into a
single install story for projects with native plugins.

Labels: `enhancement`, `development clients`
