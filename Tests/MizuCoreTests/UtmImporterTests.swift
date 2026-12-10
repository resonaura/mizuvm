import Foundation
import XCTest
@testable import MizuCore

final class UtmImporterTests: XCTestCase {
    func testImportsSyntheticUtmBundle() throws {
        let fm = FileManager.default
        let bundle = "/tmp/mizuvm-test-\(UUID().uuidString).utm"
        let dataDir = "\(bundle)/Data"
        try fm.createDirectory(atPath: dataDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(atPath: bundle) }

        fm.createFile(atPath: "\(dataDir)/main.qcow2", contents: Data())
        fm.createFile(atPath: "\(dataDir)/extra.qcow2", contents: Data())
        fm.createFile(atPath: "\(dataDir)/drivers.iso", contents: Data())

        let configDict: [String: Any] = [
            "Information": ["Name": "Windows XP Test", "Icon": "windows-xp"],
            "System": [
                "Architecture": "x86_64",
                "Target": "pc",
                "CPU": "default",
                "CPUCount": 2,
                "ForceMulticore": true,
                "MemorySize": 1024,
                "JITCacheSize": 256,
            ],
            "Display": [["Hardware": "qxl-vga"]],
            "Sound": [["Hardware": "AC97"]],
            "Network": [["Hardware": "rtl8139", "MacAddress": "52:54:00:11:22:33"]],
            "Sharing": ["ClipboardSharing": true],
            "QEMU": ["RTCLocalTime": true, "Hypervisor": false],
            "Drive": [
                ["ImageType": "Disk", "Interface": "IDE", "ImageName": "main.qcow2", "ReadOnly": false],
                ["ImageType": "CD", "Interface": "IDE", "ImageName": "drivers.iso", "ReadOnly": true],
                ["ImageType": "Disk", "Interface": "IDE", "ImageName": "extra.qcow2", "ReadOnly": false],
            ],
        ]
        let plistData = try PropertyListSerialization.data(fromPropertyList: configDict, format: .xml, options: 0)
        try plistData.write(to: URL(fileURLWithPath: "\(bundle)/config.plist"))

        let snapDict: [String: Any] = ["SuspendIdentifier": "ABC-123", "Version": 1]
        let snapData = try PropertyListSerialization.data(fromPropertyList: snapDict, format: .xml, options: 0)
        try snapData.write(to: URL(fileURLWithPath: "\(bundle)/snapshots.plist"))

        let imported = try UtmImporter().importBundle(at: bundle)
        XCTAssertEqual(imported.name, "Windows XP Test")
        XCTAssertEqual(imported.osFamily, .windowsXP)
        XCTAssertEqual(imported.effectiveIconName, "windows-xp")
        XCTAssertEqual(imported.architecture, .x86_64)
        XCTAssertEqual(imported.cpuCores, 2)
        XCTAssertEqual(imported.memoryMB, 1024)
        XCTAssertEqual(imported.jitCacheMB, 256)
        XCTAssertEqual(imported.display, .stdVGA)
        XCTAssertEqual(imported.diskPath, "\(dataDir)/main.qcow2")
        XCTAssertEqual(imported.cdromISOPath, "\(dataDir)/drivers.iso")
        XCTAssertEqual(imported.extraDrives.count, 1)
        XCTAssertEqual(imported.extraDrives.first?.path, "\(dataDir)/extra.qcow2")
        XCTAssertTrue(imported.utmSuspendedWarning)
        XCTAssertTrue(UtmImporter.isBundleSuspended(at: bundle))

        // Clearing SuspendIdentifier in snapshots.plist immediately clears live suspended state
        let clearedData = try PropertyListSerialization.data(fromPropertyList: ["Version": 1], format: .xml, options: 0)
        try clearedData.write(to: URL(fileURLWithPath: "\(bundle)/snapshots.plist"))
        XCTAssertFalse(UtmImporter.isBundleSuspended(at: bundle))
    }

    func testCustomIconImportIntoManagedStore() throws {
        let dir = "/tmp/mizuvm-icon-test-\(UUID().uuidString)"
        defer { try? FileManager.default.removeItem(atPath: dir) }
        let store = VMStore(baseDir: dir)
        let src = "\(dir)/avatar.png"
        try Data([0x89, 0x50, 0x4E, 0x47]).write(to: URL(fileURLWithPath: src))
        let id = UUID()
        let copied = try store.importCustomIcon(from: src, for: id)
        XCTAssertTrue(copied.hasPrefix(store.iconsDir))
        XCTAssertTrue(FileManager.default.fileExists(atPath: copied))
    }
}
