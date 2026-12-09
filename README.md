# mizuVM

Native macOS SwiftUI virtual machine manager for **Apple Silicon** built around QEMU — combining **UTM-style ergonomics** with first-class **Windows Vista / 7 Aero 3D + DirectX 9 (Metal via VMVGA + DXVK + MoltenVK)** and retro x86 Windows (`95 / 98 / ME / XP`) support.

## Features

- **Native macOS Liquid Glass UI (macOS 26+):** Built with SwiftUI's native `.glassEffect`, `GlassEffectContainer`, `.buttonStyle(.glass)` / `.glassProminent`, and `.backgroundExtensionEffect()` (with automatic material fallbacks on macOS 14–15).
- **70 Bundled OS Icons + Custom Icon Picker:** Authentic icons for Windows 95/98/ME, XP, Vista/7, 11, MS-DOS, Ubuntu, Debian, Arch, Fedora, Alpine, NixOS, FreeBSD, macOS, Haiku, AmigaOS, and more (derived from UTM under Apache-2.0 — see [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)).
- **Aero 3D Metal Backend (`VMVGA + DXVK + MoltenVK`):** Auto-detects [`aero-on-apple-silicon`](https://github.com/The-Sequence/aero-on-apple-silicon) patched QEMU 9.2.2 + DXVK/MoltenVK libraries and launches Windows Vista / 7 with full Aero Glass, WDDM 3D acceleration, DirectX 9.0c, dynamic window resizing, and SPICE clipboard sharing.
- **Standard QEMU Backend (`Cocoa`):** Runs Windows 95, 98, ME, XP (`i386` / `x86_64` TCG with tunable MTTCG & JIT cache) and ARM64 Linux (`HVF`) using Homebrew QEMU.
- **Native UTM `.utm` Importer:** Imports existing UTM bundles (`config.plist`, disks, secondary drives, floppies, ISOs, screenshots), supports zero-copy APFS disk cloning (`cp -c`), and guards against launching UTM VMs that still have an active suspended state (`SuspendIdentifier`).
- **Live QMP Control:** Real Unix-domain socket QMP JSON-RPC client supporting graceful ACPI shutdown (`system_powerdown`), reset, `Ctrl+Alt+Del`, live CD/ISO hot-swapping, live VM screenshots (`screendump`), and live qcow2 snapshots (`savevm` / `loadvm` / `delvm`).
- **Live Console & DXVK Logs:** Inspect QEMU and DXVK output directly inside the app without terminal clutter, plus copy the exact generated QEMU command line.

## Architecture

- `Sources/MizuCore`: Pure Swift 6 engine library (zero SwiftUI dependency) — VM configuration & OS presets, runtime auto-discovery, deterministic QEMU argument/environment builder, POSIX Unix-socket QMP client, process manager, APFS-aware store, and `.utm` bundle importer.
- `Sources/MizuApp`: Native macOS SwiftUI + AppKit interface (`NavigationSplitView` sidebar, hero screenshot card, tabbed hardware editor, preset VM creator, live QMP snapshot manager).
- `Tests/MizuCoreTests`: Swift Testing suite covering QEMU argument/env generation, `.utm` bundle import, and a live Unix-socket QMP server handshake test.

## Requirements

- macOS 14.0+ (Apple Silicon recommended)
- Swift 6.0+ / Xcode Command Line Tools
- Standard VMs: `brew install qemu`
- Aero 3D VMs (Windows Vista / 7): `aero-on-apple-silicon` runtime in `~/Downloads/aero-on-apple-silicon` + `brew install molten-vk vulkan-loader sdl2-compat`

## Build & Run

```bash
# Run unit tests
swift test

# Build & package native mizuVM.app bundle
./scripts/bundle-app.sh

# Launch
open build/mizuVM.app
```

## License

MIT — see [LICENSE](LICENSE).
