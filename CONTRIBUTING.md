# Contributing To FlutterGo

Thanks for taking a look at FlutterGo. The project is early, but the bar for
changes should still be high: small, testable, and honest about tradeoffs.

## Project Priorities

For v0.1.x, the priority order is:

1. Reliable Android dynamic execution.
2. Clear setup and diagnostics.
3. Security guardrails for local development.
4. Better reload latency.
5. Development-client support for native plugins.
6. iOS research through generated development clients.

Please keep pull requests aligned with those priorities unless an issue says
otherwise.

## Development Setup

Use Flutter `3.38.7` stable.

```bash
dart pub global activate --source path packages/fluttergo_cli
fluttergo install-host
cd examples/counter_app
fluttergo start
```

For Android E2E verification on Windows:

```powershell
.\tool\e2e_android.ps1
```

## Before Opening A Pull Request

Run the relevant checks for the packages you touched. For broad changes, run
the full set:

```bash
cd packages/fluttergo_protocol && dart analyze && dart test
cd packages/fluttergo_cli && dart analyze && dart test
cd packages/fluttergo_runtime && flutter analyze && flutter test
cd apps/fluttergo_mobile && flutter analyze && flutter test
cd examples/counter_app && flutter analyze && flutter test
```

If your change affects runtime loading, host installation, reload behavior, or
the protocol, also run:

```powershell
.\tool\e2e_android.ps1
```

## Pull Request Rules

- Keep PRs focused. One behavioral change per PR is ideal.
- Include the motivation, user impact, and verification steps.
- Add or update tests when behavior changes.
- Do not weaken runtime verification, token checks, extraction safety, or debug
  host restrictions.
- Do not introduce production-runtime claims. FlutterGo v0.1.0 is a local
  development tool.
- Prefer clear diagnostics over silent fallback.
- Keep generated files, build outputs, and local artifacts out of commits.

## Code Style

- Follow the existing Dart and Flutter style.
- Keep platform-specific behavior isolated to the package that owns it.
- Prefer small explicit helpers over broad abstractions.
- Avoid unrelated refactors in feature PRs.
- Use ASCII in source files unless a file already requires otherwise.

## Good Issues

A good issue includes:

- Environment: OS, Flutter version, Android API level, emulator/device model.
- Exact command or user flow.
- Expected behavior.
- Actual behavior.
- Logs or screenshots when relevant.
- Whether `fluttergo doctor` reports native plugins.

## Security Issues

Please do not open a public issue for a vulnerability that would make it easier
to execute untrusted code outside the intended local-development model. Use a
private disclosure channel once the repository is connected to GitHub security
advisories. Until then, contact the maintainer directly.

## Maintainer Bias

FlutterGo should stay useful because it is specific. The project is not trying
to become a production app runtime, a low-code renderer, or a replacement for
Flutter's official tools. It is a fast preview workflow for real Flutter code.
