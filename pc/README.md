# Kotone PC Edition

Kotone PC Edition is a native desktop YouTube Music client with synchronized lyrics (word-by-word karaoke, romanization, translation), Discord Rich Presence, mini player, floating lyrics pill, system tray integration, and low memory footprint (~140 MB).

> **License & Upstream Credit**
> Kotone PC Edition (`pc/`) is based on [`grapedjuice/ytm-rs`](https://github.com/grapedjuice/ytm-rs) and is licensed under **GNU GPL v3.0** (`GPL-3.0-only`).
> See [`LICENSE`](./LICENSE) and [`NOTICE`](./NOTICE) for full license terms and modification notices.
>
> Note: The mobile iOS / Android Flutter application in the repository root (`lib/`, etc.) is an independent codebase licensed under MIT and does not link against `pc/`.

## Build (Windows)

Requirements:
- Rust toolchain (Edition 2024 / stable MSVC)
- Visual Studio Build Tools 2022 (Desktop development with C++)
- Microsoft Edge WebView2 Runtime (pre-installed on Windows 10/11)

```powershell
# Run unit tests
cargo test --manifest-path pc/Cargo.toml

# Build release executable
cargo build --release --manifest-path pc/Cargo.toml
# Output: pc/target/release/kotone.exe
```

## Portable Mode

Place `installer/portable.txt` next to `kotone.exe` to store all settings and cache in a local `data/` folder beside the executable.

## Installer (Inno Setup)

```powershell
iscc pc/installer/kotone.iss
```

Languages, images, the ARM64 build and checks: [`installer/README.md`](./installer/README.md).
