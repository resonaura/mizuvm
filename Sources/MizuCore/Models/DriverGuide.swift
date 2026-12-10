import Foundation

/// One user-facing installation step inside the guest OS.
public struct DriverGuideStep: Identifiable, Sendable, Equatable {
    public let id: Int
    public let title: String
    public let detail: String
    /// Path on the MizuVM driver CD (drive D:) the user should point Windows at, if any.
    public let cdPath: String?

    public init(id: Int, title: String, detail: String, cdPath: String? = nil) {
        self.id = id
        self.title = title
        self.detail = detail
        self.cdPath = cdPath
    }
}

/// Plain-language, OS- and hardware-aware guest driver instructions matching the
/// folder layout of the bundled `mizu-drivers-*.iso` images.
public struct DriverGuide: Sendable, Equatable {
    public let headline: String
    public let steps: [DriverGuideStep]
    public let note: String?

    public static func make(for config: VMConfig) -> DriverGuide? {
        let svga = config.display == .vmvga || config.display == .vmwareSVGA
        let adapterName = svga ? "VMWare SVGA-II PCI Adapter" : "QEMU STD VGA PCI Adapter"
        switch config.osFamily {
        case .windows95:
            return win95(adapterName: adapterName, audio: config.audio)
        case .windows98, .windowsME:
            return win98(adapterName: adapterName, audio: config.audio)
        case .windowsXP, .windows2000, .windowsNT4:
            return xp(audio: config.audio)
        case .windowsVista, .windows7, .windows8, .windows10, .windows11:
            return vista()
        case .windows311, .linux, .other:
            return nil
        }
    }

    private static func win95(adapterName: String, audio: VMAudioHardware) -> DriverGuide {
        var steps: [DriverGuideStep] = [
            DriverGuideStep(
                id: 1,
                title: "Open Display adapter settings",
                detail: "Right-click the desktop → Properties → Settings tab → Change Display Type… (Win95 OSR2: Advanced Properties → Adapter → Change…). Or open Control Panel → System → Device Manager → Display adapters → Properties → Driver → Change Driver…"
            ),
            DriverGuideStep(
                id: 2,
                title: "Install the graphics driver (vmdisp9x.inf)",
                detail: "Click Change… → Have Disk… → Browse to the folder below, pick vmdisp9x.inf → OK. Select “\(adapterName)” and click OK (answer Yes if asked to overwrite newer files).",
                cdPath: "D:\\01-Graphics-3D-Win95"
            ),
            DriverGuideStep(
                id: 3,
                title: "Restart and pick a resolution",
                detail: "After the reboot open Display Properties again and choose True Color (32-bit) and a resolution such as 1024 × 768."
            ),
            DriverGuideStep(
                id: 4,
                title: "Install DirectX 8.0a",
                detail: "Run dxsetup.exe from the folder below, then restart. This is the last official DirectX for Windows 95.",
                cdPath: "D:\\02-DirectX-8.0a\\dxsetup.exe"
            ),
        ]
        if audio == .sb16 {
            steps.append(DriverGuideStep(
                id: 5,
                title: "Sound",
                detail: "Sound Blaster 16 works out of the box. If there is no sound, run Control Panel → Add New Hardware and let Windows detect it."
            ))
        } else if audio == .ac97 {
            steps.append(DriverGuideStep(
                id: 5,
                title: "Sound (AC97)",
                detail: "Device Manager → PCI Multimedia Audio Device → Update Driver → point to the folder below.",
                cdPath: "D:\\05-Audio-AC97\\WDM"
            ))
        }
        return DriverGuide(
            headline: "Windows 95 boots in 16-color VGA until the display driver is installed.",
            steps: steps,
            note: "If “Have Disk” shows no adapter, Windows 95 has not detected the PCI bus yet: Device Manager → System devices → Plug and Play BIOS → Properties → Driver → Change Driver → Show all devices → “PCI bus”, then restart and repeat step 2."
        )
    }

    private static func win98(adapterName: String, audio: VMAudioHardware) -> DriverGuide {
        var steps: [DriverGuideStep] = []
        if audio == .ac97 {
            steps.append(DriverGuideStep(
                id: 1,
                title: "Sound (install first)",
                detail: "Device Manager → PCI Multimedia Audio Device → Update Driver → point to the folder below.",
                cdPath: "D:\\03-Audio-AC97\\WDM"
            ))
        }
        steps.append(contentsOf: [
            DriverGuideStep(
                id: 2,
                title: "Install DirectX 9.0c",
                detail: "Run DXSETUP.exe from the folder below, then restart.",
                cdPath: "D:\\02-DirectX-9.0c\\DXSETUP.exe"
            ),
            DriverGuideStep(
                id: 3,
                title: "Install the graphics driver",
                detail: "Device Manager → Display adapters → Properties → Driver → Update Driver → “Display a list…” → Have Disk… → folder below. Pick “\(adapterName)”.",
                cdPath: "D:\\01-Graphics-3D-Win98-ME"
            ),
            DriverGuideStep(
                id: 4,
                title: "Restart and pick a resolution",
                detail: "Display Properties → Settings → True Color (32-bit) and the resolution you like."
            ),
        ])
        return DriverGuide(
            headline: "Install sound and DirectX before the display driver.",
            steps: steps,
            note: "Network (AMD PCnet) is built in. Realtek RTL8139 drivers are in D:\\04-Network-RTL8139."
        )
    }

    private static func xp(audio: VMAudioHardware) -> DriverGuide {
        var steps: [DriverGuideStep] = [
            DriverGuideStep(
                id: 1,
                title: "Run the setup script",
                detail: "Open My Computer → CD drive and double-click SETUP-XP.CMD. It installs DirectX 9.0c and clipboard sharing.",
                cdPath: "D:\\SETUP-XP.CMD"
            ),
            DriverGuideStep(
                id: 2,
                title: "Install the 3D graphics driver",
                detail: "Device Manager → Video Controller → Update Driver → “Install from a specific location” → folder below.",
                cdPath: "D:\\01-Graphics-SVGA3D-XP"
            ),
        ]
        if audio == .ac97 {
            steps.append(DriverGuideStep(
                id: 3,
                title: "Sound (AC97)",
                detail: "Device Manager → Multimedia Audio Controller → Update Driver → folder below.",
                cdPath: "D:\\03-Audio-AC97\\WDM"
            ))
        }
        steps.append(DriverGuideStep(id: 4, title: "Restart", detail: "Restart Windows to activate the new drivers."))
        return DriverGuide(headline: "Windows XP / 2000 guest drivers.", steps: steps, note: "Realtek RTL8139 networking works out of the box.")
    }

    private static func vista() -> DriverGuide {
        DriverGuide(
            headline: "One script installs everything for Aero.",
            steps: [
                DriverGuideStep(
                    id: 1,
                    title: "Run SETUP.CMD as administrator",
                    detail: "Open Computer → CD drive, right-click SETUP.CMD → Run as administrator.",
                    cdPath: "D:\\SETUP.CMD"
                ),
                DriverGuideStep(id: 2, title: "Restart", detail: "Restart Windows. Aero turns on automatically with the 3D driver."),
                DriverGuideStep(
                    id: 3,
                    title: "Optional: speed tweaks",
                    detail: "Run TUNE.CMD as administrator to disable background services that waste the emulated CPU.",
                    cdPath: "D:\\TUNE.CMD"
                ),
            ],
            note: nil
        )
    }
}
