<img src="https://raw.githubusercontent.com/resonaura/mizuvm/main/icons/app.png" width="64" alt="MizuVM Icon" />

# MizuVM

[![Version](https://img.shields.io/badge/Version-0.1.0-blue.svg)](scripts/bundle-app.sh)
[![License](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)
[![CI](https://github.com/resonaura/mizuvm/actions/workflows/ci.yml/badge.svg)](https://github.com/resonaura/mizuvm/actions/workflows/ci.yml)
[![Native UI](https://img.shields.io/badge/UI-Swift%206%20%7C%20SwiftUI%20%7C%20Liquid%20Glass-F05138.svg?logo=swift&logoColor=white)](#technical-architecture)
[![Virtualization](https://img.shields.io/badge/Engine-QEMU%20%7C%20Aero%203D%20Metal-FF6600.svg)](#aero-3d-metal-acceleration)
[![Guests](https://img.shields.io/badge/Guests-Windows%203.11%20%E2%80%93%2011%20%7C%20Linux-0078D6.svg)](#supported-guest-profiles)
[![Platform](https://img.shields.io/badge/Platform-macOS%2012%2B%20(Apple%20Silicon%20%7C%20Intel)-lightgrey.svg)](#installation--getting-started)

[![Sponsor on GitHub](https://img.shields.io/badge/Sponsor%20on%20GitHub-EA4AAA?logo=github-sponsors&logoColor=white)](https://github.com/sponsors/resonaura)
[![Buy Me A Coffee](https://img.shields.io/badge/Buy%20Me%20A%20Coffee-FFDD00?logo=buy-me-a-coffee&logoColor=black)](https://buymeacoffee.com/resonaura)

Native macOS virtual machine manager for **Apple Silicon**, built around QEMU with a custom zero-dependency display window, first-class **Windows Vista / XP / 98 / ME 3D Metal acceleration** (`VMVGA + DXVK + MoltenVK`), retro **Windows 95 RTM** tuning, and seamless UTM `.utm` bundle compatibility.

Built as a focused, offline-first desktop workstation for running and preserving classic x86 Windows environments alongside ARM64 Linux guests without wrestling with shell scripts, broken SDL windows, or orphaned QEMU disk locks. 3D acceleration and guest boot stability depend on the installed QEMU / Aero runtime and guest drivers; see [Supported Guest Profiles](#supported-guest-profiles) for verified configurations.

---

## Overview

Running retro Windows operating systems on Apple Silicon typically splits your workflow across mismatched tools: UTM for everyday management, hand-written shell scripts for patched 3D QEMU builds, and raw terminal monitors for snapshots or CD swaps.

**MizuVM** brings these workflows into one native macOS application while keeping the virtualization core cleanly separated from the SwiftUI interface:

- A **headless Swift 6 engine (`MizuCore`)** owning VM definitions, deterministic QEMU argument generation, POSIX Unix-socket QMP RPC, a zero-dependency RFB 3.8 display client, APFS copy-on-write cloning, and process lifecycle fencing.
- A **native macOS SwiftUI + AppKit interface (`MizuApp`)** adapting to macOS Light and Dark themes with system semantic surfaces, macOS 26+ Liquid Glass controls (with material fallbacks on macOS 14–15), optical progressive-blur hero cards, and contextual **Touch Bar** controls.
- A **built-in native display window** streaming frames directly from QEMU over local Unix domain sockets (`-display none -vnc unix:...`) with 32-bit BGRA presentation, XT Set-1 scancode forwarding, dynamic resolution negotiation, and seamless mouse capture.
- **Drop-in UTM `.utm` bundle compatibility** supporting both zero-copy APFS disk clones and in-place disk linking with automatic `snapshots.plist` suspend-state synchronization.

---

> [!IMPORTANT]
> ### Early Release & External Runtimes
> MizuVM orchestrates QEMU as an external process and does **not** bundle QEMU or proprietary OS/driver images in this repository.
>
> - Standard x86 / i386 / ARM64 VMs use Homebrew QEMU (`brew install qemu`).
> - Optional 3D Metal acceleration for Windows Vista / XP / 98 / ME uses an external [`aero-on-apple-silicon`](https://github.com/The-Sequence/aero-on-apple-silicon) runtime (`qemu-vmvga` + DXVK + MoltenVK) auto-detected on disk.

---

## Key Highlights

- **Custom Native Display Window**: Built-in RFB 3.8 client over Unix domain sockets with 32-bit BGRA `CALayer` rendering, `Fit / 1:1 / Fill` scaling, hardware XT Set-1 scancode forwarding (`QEMUExtendedKeyEvent`), dynamic guest resolution (`SetDesktopSize` -> `VMVGA_DYNAMIC_RES`), seamless absolute + captured relative mouse (`⌃⌥` release), and host-to-guest clipboard transfer.
- **Aero 3D Metal Acceleration**: Auto-detects patched `qemu-system-x86_64` with `vmvga` + DXVK + MoltenVK, configures VMware SMBIOS (`vmport=on`, `hpet=on`), AHCI boot storage, and Metal pipeline caching for Windows Vista Aero Glass / Direct3D 9, Windows XP SVGA 3D, and Windows 98 / ME (`vmdisp9x`).
- **Contextual Touch Bar Support**: Dedicated Touch Bar layouts for both the main manager window (VM switcher, `Overview | Console`, Start/Stop, Snapshots, Settings) and the live VM display window — including a one-tap **Retro F-Keys strip** (`Esc`, `Win`, `Alt+Tab`, `Alt+F4`, `PrtSc`, `F1`–`F12`, `Ctrl+Alt+Del`) for MacBooks without physical function keys.
- **Resilient Process Lifecycle**: Synchronous `SIGTERM` and app-quit shutdown flushes QEMU cleanly before exit; surviving sessions from an abrupt crash are automatically re-attached when live QMP/VNC sockets exist, and socketless disk-lock orphans trigger a one-click recovery prompt instead of silently corrupting sockets.
- **Live QMP Operations & Snapshots**: Graceful ACPI shutdown (`system_powerdown`), reset, `Ctrl+Alt+Del`, live CD/ISO hot-swap (`blockdev-change-medium` with HMP fallback), live screenshots (`screendump` -> PNG), and live `qcow2` snapshot management (`savevm` / `loadvm` / `delvm`).
- **UTM-Style Ergonomics**: Drag-and-drop sidebar reordering, inline rename, APFS copy-on-write cloning, 70 bundled OS icons + custom image drop picker, live UTM `SuspendIdentifier` sync, and a built-in QEMU / DXVK live log console.
- **Native macOS Appearance**: Strictly uses Apple system semantic colors (`GroupBox`, `quaternarySystemFill`, `underPageBackgroundColor`, `systemRed` / `systemOrange` strictly reserved for destructive/warning actions) and subtle `Reduce Motion`-aware animations.

---

## Supported Guest Profiles

| Guest OS | Architectures | Graphics / 3D | Audio & Network | Storage & Firmware | Notes |
| --- | --- | --- | --- | --- | --- |
| **Windows 11** | `ARM64` (HVF) • `x86_64` | `ramfb` / `vmvga` Aero 3D | `intel-hda` • `virtio-net` / `e1000` | VirtIO / AHCI • UEFI (EDK2) | Native Apple Silicon HVF on ARM64; native Intel HVF on x86_64 |
| **Windows 10** | `ARM64` (HVF) • `x86_64` | `ramfb` / `vmvga` Aero 3D | `intel-hda` • `virtio-net` / `e1000` | VirtIO / AHCI • UEFI (EDK2) | Native HVF on matching host; Aero 3D Metal on emulated x86_64 |
| **Windows 8 / 8.1** | `x86_64` • `i386` | `vmvga` Aero 3D (Metal / DXVK) | `intel-hda` • `e1000` | AHCI (`writeback` AIO) | Dynamic guest resize + SPICE clipboard |
| **Windows 7** | `x86_64` • `i386` | `vmvga` Aero 3D (Metal / DXVK) | `intel-hda` • `e1000` | AHCI (`writeback` AIO) | WDDM 1.1 Aero Glass + Direct3D 9 |
| **Windows Vista** | `x86_64` • `i386` | `vmvga` Aero 3D (Metal / DXVK) | `usb-audio` • `e1000` | AHCI (`writeback` AIO) | WDDM 1.0 Aero Glass + Direct3D 9 |
| **Windows XP SP3** | `x86_64` • `i386` | `vmvga` SVGA 3D (Metal) | `ac97` • `rtl8139` | IDE (`writeback` AIO) | VMware SVGA 3D XDDM + OpenGL |
| **Windows 2000 SP4** | `i386` | `vmvga` SVGA 3D / `vmware-svga` | `ac97` • `rtl8139` | IDE (`writeback` AIO) | Pentium III + USB Tablet |
| **Windows NT 4.0** | `i386` | `vmvga` / `stdVGA` | `sb16` • `pcnet` | IDE (`writeback` AIO) | Pentium II + floppy image support |
| **Windows ME / 98 SE** | `i386` | `vmvga` (`vmdisp9x` 3D Metal) | `ac97` • `rtl8139` | IDE (`writeback` AIO) | DirectX 9.0c + OpenGL 2.1 via `vmdisp9x` |
| **Windows 95 (RTM/OSR2)** | `i386` (`pentium`) | `vmvga` (`vmdisp9x` 3D Metal) / `cirrus` | `sb16` • `pcnet` | IDE (`writeback` AIO) | Hardware 3D via Aero `vmvga` + `vmdisp9x` |
| **Windows 3.11** | `i386` (`486`) | `cirrus-vga` | `sb16` • `pcnet` | IDE + Floppy | 32 MB RAM classic Workgroups preset |
| **Linux** | `ARM64` • `x86_64` | `virtio-gpu-pci` / `virtio-vga` | `intel-hda` • `virtio-net` | VirtIO • UEFI (EDK2) | Native Apple Hypervisor (`-accel hvf`) |

---

## Technical Architecture

```text
MizuApp (SwiftUI + AppKit) ── QMP Unix socket ──▶ QEMU (Homebrew or Aero 3D Metal)
  ├── Main Window + Touch Bar   ◀── RFB/VNC Unix ──   ├── vmvga / cirrus / stdVGA / virtio
  ├── Native Display Window                           ├── AHCI / IDE / VirtIO storage
  ├── VMStore & UtmImporter (APFS CoW)                ├── AC97 / SB16 / usb-audio & NICs
  └── ProcessRunner (PID fencing & sync quit)         └── qcow2 live snapshots & CD hot-swap
```

### `MizuCore` (Headless Swift 6 Library)
Zero SwiftUI/AppKit UI dependency. Contains `VMConfig` and built-in `VMPreset` profiles, `RuntimeLocator`, deterministic `QemuArgBuilder`, POSIX Unix-socket `QmpClient`, zero-dependency `RfbClient` / `RfbWire` / `KeyCodeMap`, `ProcessRunner` (with live `findRunningQemu`, `attachExternal`, PID-fenced exit handling, and synchronous `stopAllSync`), `VMStore`, and `UtmImporter`.

### `MizuApp` (Native macOS Interface)
Strict Swift 6 concurrency desktop client built with `NavigationSplitView`, macOS 26+ Liquid Glass modifiers (`LiquidGlass.swift`), `ProgressiveBlurHero`, native `GroupBox` hardware summaries, `VMCanvasNSView` (`CALayer`-backed direct framebuffer rendering), `VMSettingsSheet`, `IconPickerSheet`, `SnapshotsSheet`, and `TouchBarViews`.

### `MizuSelfTest` & `MizuCoreTests`
Automated verification suite covering QEMU argument & Aero environment synthesis, shell argument splitting, synthetic `.utm` bundle import and live suspend-state sync, `VMStore` JSON & custom icon round-trips, snapshot parsing, live Unix-socket QMP handshake & reachability, live RFB 3.8 loopback frame decoding, and `ProcessRunner` external re-attach + synchronous termination.

---

## Installation & Getting Started

### macOS Installation & Gatekeeper Note

MizuVM is an independent open-source project built without an Apple Developer ID certificate. Because ad-hoc signed builds are not notarized by Apple, macOS Gatekeeper may display a warning dialog on first launch (*"MizuVM is damaged and can't be opened"* or *"Cannot open because developer cannot be verified"*).

To remove the macOS quarantine attribute after copying `MizuVM.app` to `/Applications`:

#### Option 1: Terminal Command (Instant)
```bash
xattr -cr /Applications/MizuVM.app
```

#### Option 2: Finder Right-Click
1. Open `/Applications` in Finder and locate `MizuVM.app`.
2. **Right-click (or Control-click)** `MizuVM.app` and select **Open**.
3. Click **Open Anyway** in the confirmation prompt.

---

## Building from Source

### Prerequisites

- **macOS 12.0 Monterey or newer** — Apple Silicon (`arm64`) and Intel Mac (`x86_64`); macOS 26+ enables native Liquid Glass chrome
- **Swift 6.0+** (Xcode 16+ or Xcode Command Line Tools)
- **QEMU** for standard VMs:
  ```bash
  brew install qemu
  ```
- **Optional Aero 3D Metal Runtime** (Windows 95 / 98 / ME / 2000 / XP / Vista / 7 / 8 / 10 / 11 3D acceleration):
  - Place [`aero-on-apple-silicon`](https://github.com/The-Sequence/aero-on-apple-silicon) in `~/Downloads/aero-on-apple-silicon` or `~/Library/Application Support/MizuVM/aero-on-apple-silicon`
  - Install runtime dependencies:
    ```bash
    brew install molten-vk vulkan-loader sdl2-compat
    ```

### Build, Test & Package

```bash
# Clone the repository
git clone https://github.com/resonaura/mizuvm.git
cd mizuvm

# Run XCTest unit suite (requires full Xcode)
swift test

# Run standalone self-test suite (works with Xcode or Command Line Tools)
swift run MizuSelfTest

# Build native bundle for current Mac architecture
./scripts/bundle-app.sh

# Build Universal binary (Apple Silicon + Intel, macOS 12+)
./scripts/bundle-app.sh --arch universal --min-macos 12.0 --out build/MizuVM-universal.app

# Build Legacy Intel binary (macOS 12 Monterey / 13 Ventura)
./scripts/bundle-app.sh --arch x86_64 --min-macos 12.0 --compat-ui --out build/MizuVM-legacy-intel.app

# Launch MizuVM
open build/MizuVM.app
```

---

## 🤝 Contributing

Contributions, retro-Windows driver notes, QEMU tuning improvements, and bug reports are warmly welcomed!

### Areas Where You Can Help
- **Guest Hardware Profiles & Drivers**: Verified QEMU device flags and driver combinations for Windows 95/98/ME/2000/XP/Vista/7, Haiku, OS/2, and classic Linux distributions.
- **RFB Display & Input**: Extended keymap layouts (ISO/JIS/Cyrillic), audio/clipboard improvements, and HiDPI scaling refinements.
- **Native macOS UX**: Keyboard shortcuts, Accessibility / VoiceOver polish, and Touch Bar refinements.

### Workflow
1. Fork the repository and create a feature branch (`git checkout -b feat/my-improvement`).
2. Verify changes locally:
   ```bash
   swift test
   swift run MizuSelfTest
   ./scripts/bundle-app.sh
   ```
3. Commit using clear, focused messages (Conventional Commits preferred) and open a Pull Request explaining what changed and how it was tested.

---

## 📄 License & Third-Party Notices

MizuVM is licensed under the **[MIT License](LICENSE)**.

- **100% Local & Offline-First**: No subscriptions, no telemetry, and no online activation.
- **Third-Party Assets & Runtimes**: Bundled operating system icons in `Sources/MizuApp/Resources/OSIcons/` are derived from [UTM](https://github.com/utmapp/UTM) under the **Apache License 2.0**. QEMU and optional Aero/DXVK runtimes are launched externally and remain under their respective licenses. See **[THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)** for full attribution.

---

## Author & Support

Created and maintained by **Andrii Vynohradov ([@resonaura](https://github.com/resonaura))**.

- **Personal Portfolio**: [vynohradov.ca](https://vynohradov.ca) • [rsnra.link](https://rsnra.link)
- **LinkedIn**: [linkedin.com/in/resonaura](https://linkedin.com/in/resonaura)
- **Email**: [andrii.vynohradov@gmail.com](mailto:andrii.vynohradov@gmail.com)

If you find MizuVM useful, consider supporting ongoing development:

[![Sponsor on GitHub](https://img.shields.io/badge/Sponsor%20on%20GitHub-EA4AAA?logo=github-sponsors&logoColor=white)](https://github.com/sponsors/resonaura)
[![Buy Me A Coffee](https://img.shields.io/badge/Buy%20Me%20A%20Coffee-FFDD00?logo=buy-me-a-coffee&logoColor=black)](https://buymeacoffee.com/resonaura)
