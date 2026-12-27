# Sendme

Peer-to-peer file and folder sharing client built with Flutter, Rust,
[Iroh](https://github.com/n0-computer/iroh), and
[`flutter_rust_bridge`](https://github.com/fzyzcjy/flutter_rust_bridge).

Select one or more files and/or folders, share the generated `BlobTicket` (text
or QR code), and transfer directly over QUIC/relay with no account and no
central file upload.

## Key behaviors

- **Multi-file & mixed batches**: Queue multiple files and folders into a single
  `BlobFormat::HashSeq` collection. Duplicate paths are skipped automatically,
  and distinct files/folders sharing a name are disambiguated deterministically
  (e.g., `report.pdf`, `report (2).pdf`).
- **Safe exports**: Received collections validate every path component, refuse
  symlinks, and open destination files with `create_new` so existing files are
  never overwritten.
- **Responsive progress**: Import, download, and file export emit cumulative
  throttled progress updates, and the Rust ring-buffer log stream is viewable in
  the Logs tab.

## Development & checks

```sh
# Rust backend
cargo fmt --manifest-path rust/Cargo.toml -- --check
cargo check --locked --manifest-path rust/Cargo.toml
cargo test --locked --manifest-path rust/Cargo.toml

# Flutter frontend
flutter pub get
dart format --output=none --set-exit-if-changed lib test integration_test test_driver
flutter analyze
flutter test

# Android debug APK
flutter build apk --debug
```

## Rust bridge bindings

The Dart package, Rust crate, and generated bindings must all use the same
`flutter_rust_bridge` version (`2.13.0`). After changing the bridge version or
Rust APIs, regenerate bindings with the matching generator:

```sh
FRB_VERSION=2.13.0
cargo install flutter_rust_bridge_codegen --version "$FRB_VERSION" --locked
flutter pub get
flutter_rust_bridge_codegen generate
```

Commit the generated files in `lib/src/rust/` and `rust/src/frb_generated.rs`.
A generator/runtime version mismatch stops startup at `RustLib.init()` before
the dashboard is displayed. After updating the bindings, rebuild the app with
`flutter run`; hot reload does not rebuild the native Rust library.
