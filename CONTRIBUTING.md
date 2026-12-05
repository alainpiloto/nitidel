# Contributing

Thank you for your interest in contributing to this project!

> **Maintenance:** For now, this project is maintained by a single person (`@alainpiloto`). Reviews may take some time, and only changes aligned with the app's scope and simplicity will be accepted — please open an issue before working on large changes.

## Development Requirements

- macOS 14 or later
- Apple Silicon Mac (`arm64`)
- Xcode Command Line Tools (`xcode-select --install`)

## Building & Local Verification

```bash
swift build -c release
.build/release/Nitidel --selftest /tmp/sstest
```

`--selftest` requires neither Screen Recording nor Accessibility permissions and validates tool rendering, OCR, sensitive-data redaction, editing actions, and scrolling capture stitching.

To package the app locally (ad-hoc signed if you do not have an Apple signing certificate):

```bash
./build.sh
```

## Technical Principles

- **Zero third-party dependencies:** the app exclusively uses public Apple SDK frameworks (`AppKit`, `ScreenCaptureKit`, `Vision`, `CoreGraphics`, `CoreImage`, `Carbon.HIToolbox`, `ApplicationServices`, `ServiceManagement`, `UniformTypeIdentifiers`).
- **No private macOS APIs:** private symbols or private frameworks are not allowed.
- **Privacy & hygiene:** never include personal data, credentials, tokens, or real certificates in code, comments, or tests.

## Contribution Workflow

1. Before implementing large changes or new features, open an issue to discuss the approach.
2. Fork the repository and create a branch from `main`.
3. Follow the existing code style and add or update self-test coverage when changing core behavior.
4. Make sure `swift build -c release` and `.build/release/Nitidel --selftest /tmp/sstest` pass cleanly.
5. Update [README.md](README.md) if your change affects users, shortcuts, or requirements.
6. Open a Pull Request clearly describing what changed and how it was tested.

## Contribution Licensing

Pursuant to Section 5 of [LICENSE](LICENSE), any contribution intentionally submitted for inclusion in this project is licensed under the terms of the **Apache License 2.0**, without any additional terms or conditions.
