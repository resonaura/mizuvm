import Foundation

/// Maps macOS virtual key codes (Carbon/AppKit `NSEvent.keyCode`) to:
/// 1. QEMU RFB Extended Key Event XT scancodes (`QEMUExtendedKeyEvent`, encoding -258).
///    In QEMU's RFB extension, standard Set-1 make codes are 0x01..0x7F, and E0-prefixed
///    extended scancodes are encoded with bit 7 set (`0x80 | code`), matching QEMU's `ui/vnc.c`.
/// 2. Standard X11 KeySyms as a fallback when a server does not advertise `-258`.
public enum KeyCodeMap: Sendable {
    public struct MappedKey: Equatable, Sendable {
        public let xtScancode: UInt32
        public let fallbackKeysym: UInt32

        public init(xtScancode: UInt32, fallbackKeysym: UInt32) {
            self.xtScancode = xtScancode
            self.fallbackKeysym = fallbackKeysym
        }
    }

    public static func map(macKeyCode: UInt16, unicodeScalar: UInt32? = nil) -> MappedKey? {
        if let entry = table[macKeyCode] {
            if let scalar = unicodeScalar, entry.fallbackKeysym == 0 {
                return MappedKey(xtScancode: entry.xtScancode, fallbackKeysym: keysym(forUnicode: scalar))
            }
            return entry
        }
        if let scalar = unicodeScalar {
            return MappedKey(xtScancode: 0, fallbackKeysym: keysym(forUnicode: scalar))
        }
        return nil
    }

    public static func keysym(forUnicode scalar: UInt32) -> UInt32 {
        if scalar >= 0x20 && scalar <= 0x7E {
            return scalar
        }
        if scalar >= 0xA0 && scalar <= 0xFF {
            return scalar
        }
        if scalar > 0xFF {
            return 0x0100_0000 | scalar
        }
        return 0
    }

    /// Complete US-ANSI + ISO + Navigation + Function + Numpad + Modifier mapping.
    private static let table: [UInt16: MappedKey] = [
        // Letters
        0x00: MappedKey(xtScancode: 0x1E, fallbackKeysym: 0x0061), // A
        0x0B: MappedKey(xtScancode: 0x30, fallbackKeysym: 0x0062), // B
        0x08: MappedKey(xtScancode: 0x2E, fallbackKeysym: 0x0063), // C
        0x02: MappedKey(xtScancode: 0x20, fallbackKeysym: 0x0064), // D
        0x0E: MappedKey(xtScancode: 0x12, fallbackKeysym: 0x0065), // E
        0x03: MappedKey(xtScancode: 0x21, fallbackKeysym: 0x0066), // F
        0x05: MappedKey(xtScancode: 0x22, fallbackKeysym: 0x0067), // G
        0x04: MappedKey(xtScancode: 0x23, fallbackKeysym: 0x0068), // H
        0x22: MappedKey(xtScancode: 0x17, fallbackKeysym: 0x0069), // I
        0x26: MappedKey(xtScancode: 0x24, fallbackKeysym: 0x006A), // J
        0x28: MappedKey(xtScancode: 0x25, fallbackKeysym: 0x006B), // K
        0x25: MappedKey(xtScancode: 0x26, fallbackKeysym: 0x006C), // L
        0x2E: MappedKey(xtScancode: 0x32, fallbackKeysym: 0x006D), // M
        0x2D: MappedKey(xtScancode: 0x31, fallbackKeysym: 0x006E), // N
        0x1F: MappedKey(xtScancode: 0x18, fallbackKeysym: 0x006F), // O
        0x23: MappedKey(xtScancode: 0x19, fallbackKeysym: 0x0070), // P
        0x0C: MappedKey(xtScancode: 0x10, fallbackKeysym: 0x0071), // Q
        0x0F: MappedKey(xtScancode: 0x13, fallbackKeysym: 0x0072), // R
        0x01: MappedKey(xtScancode: 0x1F, fallbackKeysym: 0x0073), // S
        0x11: MappedKey(xtScancode: 0x14, fallbackKeysym: 0x0074), // T
        0x20: MappedKey(xtScancode: 0x16, fallbackKeysym: 0x0075), // U
        0x09: MappedKey(xtScancode: 0x2F, fallbackKeysym: 0x0076), // V
        0x0D: MappedKey(xtScancode: 0x11, fallbackKeysym: 0x0077), // W
        0x07: MappedKey(xtScancode: 0x2D, fallbackKeysym: 0x0078), // X
        0x10: MappedKey(xtScancode: 0x15, fallbackKeysym: 0x0079), // Y
        0x06: MappedKey(xtScancode: 0x2C, fallbackKeysym: 0x007A), // Z

        // Number row
        0x12: MappedKey(xtScancode: 0x02, fallbackKeysym: 0x0031), // 1
        0x13: MappedKey(xtScancode: 0x03, fallbackKeysym: 0x0032), // 2
        0x14: MappedKey(xtScancode: 0x04, fallbackKeysym: 0x0033), // 3
        0x15: MappedKey(xtScancode: 0x05, fallbackKeysym: 0x0034), // 4
        0x17: MappedKey(xtScancode: 0x06, fallbackKeysym: 0x0035), // 5
        0x16: MappedKey(xtScancode: 0x07, fallbackKeysym: 0x0036), // 6
        0x1A: MappedKey(xtScancode: 0x08, fallbackKeysym: 0x0037), // 7
        0x1C: MappedKey(xtScancode: 0x09, fallbackKeysym: 0x0038), // 8
        0x19: MappedKey(xtScancode: 0x0A, fallbackKeysym: 0x0039), // 9
        0x1D: MappedKey(xtScancode: 0x0B, fallbackKeysym: 0x0030), // 0

        // Punctuation & Editing
        0x32: MappedKey(xtScancode: 0x29, fallbackKeysym: 0x0060), // ` ~
        0x1B: MappedKey(xtScancode: 0x0C, fallbackKeysym: 0x002D), // - _
        0x18: MappedKey(xtScancode: 0x0D, fallbackKeysym: 0x003D), // = +
        0x21: MappedKey(xtScancode: 0x1A, fallbackKeysym: 0x005B), // [ {
        0x1E: MappedKey(xtScancode: 0x1B, fallbackKeysym: 0x005D), // ] }
        0x2A: MappedKey(xtScancode: 0x2B, fallbackKeysym: 0x005C), // \ |
        0x29: MappedKey(xtScancode: 0x27, fallbackKeysym: 0x003B), // ; :
        0x27: MappedKey(xtScancode: 0x28, fallbackKeysym: 0x0027), // ' "
        0x2B: MappedKey(xtScancode: 0x33, fallbackKeysym: 0x002C), // , <
        0x2F: MappedKey(xtScancode: 0x34, fallbackKeysym: 0x002E), // . >
        0x2C: MappedKey(xtScancode: 0x35, fallbackKeysym: 0x002F), // / ?
        0x0A: MappedKey(xtScancode: 0x56, fallbackKeysym: 0x003C), // ISO Section (< >)

        // Control keys
        0x24: MappedKey(xtScancode: 0x1C, fallbackKeysym: 0xFF0D), // Return
        0x30: MappedKey(xtScancode: 0x0F, fallbackKeysym: 0xFF09), // Tab
        0x31: MappedKey(xtScancode: 0x39, fallbackKeysym: 0x0020), // Space
        0x33: MappedKey(xtScancode: 0x0E, fallbackKeysym: 0xFF08), // Backspace (Delete on Mac)
        0x35: MappedKey(xtScancode: 0x01, fallbackKeysym: 0xFF1B), // Escape
        0x75: MappedKey(xtScancode: 0xD3, fallbackKeysym: 0xFFFF), // Forward Delete (E0 53)
        0x72: MappedKey(xtScancode: 0xD2, fallbackKeysym: 0xFF63), // Help / Insert (E0 52)
        0x73: MappedKey(xtScancode: 0xC7, fallbackKeysym: 0xFF50), // Home (E0 47)
        0x77: MappedKey(xtScancode: 0xCF, fallbackKeysym: 0xFF57), // End (E0 4F)
        0x74: MappedKey(xtScancode: 0xC9, fallbackKeysym: 0xFF55), // Page Up (E0 49)
        0x79: MappedKey(xtScancode: 0xD1, fallbackKeysym: 0xFF56), // Page Down (E0 51)

        // Arrow keys (E0 prefixed -> 0x80 | code)
        0x7E: MappedKey(xtScancode: 0xC8, fallbackKeysym: 0xFF52), // Up (E0 48)
        0x7D: MappedKey(xtScancode: 0xD0, fallbackKeysym: 0xFF54), // Down (E0 50)
        0x7B: MappedKey(xtScancode: 0xCB, fallbackKeysym: 0xFF51), // Left (E0 4B)
        0x7C: MappedKey(xtScancode: 0xCD, fallbackKeysym: 0xFF53), // Right (E0 4D)

        // Modifiers
        0x38: MappedKey(xtScancode: 0x2A, fallbackKeysym: 0xFFE1), // Left Shift
        0x3C: MappedKey(xtScancode: 0x36, fallbackKeysym: 0xFFE2), // Right Shift
        0x3B: MappedKey(xtScancode: 0x1D, fallbackKeysym: 0xFFE3), // Left Control
        0x3E: MappedKey(xtScancode: 0x9D, fallbackKeysym: 0xFFE4), // Right Control (E0 1D)
        0x3A: MappedKey(xtScancode: 0x38, fallbackKeysym: 0xFFE9), // Left Option -> Left Alt
        0x3D: MappedKey(xtScancode: 0xB8, fallbackKeysym: 0xFFEA), // Right Option -> Right Alt (E0 38)
        0x37: MappedKey(xtScancode: 0xDB, fallbackKeysym: 0xFFEB), // Left Command -> Left Win (E0 5B)
        0x36: MappedKey(xtScancode: 0xDC, fallbackKeysym: 0xFFEC), // Right Command -> Right Win (E0 5C)
        0x39: MappedKey(xtScancode: 0x3A, fallbackKeysym: 0xFFE5), // Caps Lock

        // Function keys
        0x7A: MappedKey(xtScancode: 0x3B, fallbackKeysym: 0xFFBE), // F1
        0x78: MappedKey(xtScancode: 0x3C, fallbackKeysym: 0xFFBF), // F2
        0x63: MappedKey(xtScancode: 0x3D, fallbackKeysym: 0xFFC0), // F3
        0x76: MappedKey(xtScancode: 0x3E, fallbackKeysym: 0xFFC1), // F4
        0x60: MappedKey(xtScancode: 0x3F, fallbackKeysym: 0xFFC2), // F5
        0x61: MappedKey(xtScancode: 0x40, fallbackKeysym: 0xFFC3), // F6
        0x62: MappedKey(xtScancode: 0x41, fallbackKeysym: 0xFFC4), // F7
        0x64: MappedKey(xtScancode: 0x42, fallbackKeysym: 0xFFC5), // F8
        0x65: MappedKey(xtScancode: 0x43, fallbackKeysym: 0xFFC6), // F9
        0x6D: MappedKey(xtScancode: 0x44, fallbackKeysym: 0xFFC7), // F10
        0x67: MappedKey(xtScancode: 0x57, fallbackKeysym: 0xFFC8), // F11
        0x6F: MappedKey(xtScancode: 0x58, fallbackKeysym: 0xFFC9), // F12
        0x69: MappedKey(xtScancode: 0xB7, fallbackKeysym: 0xFF61), // F13 -> PrintScreen (E0 37)

        // Keypad
        0x52: MappedKey(xtScancode: 0x52, fallbackKeysym: 0xFFB0), // KP 0
        0x53: MappedKey(xtScancode: 0x4F, fallbackKeysym: 0xFFB1), // KP 1
        0x54: MappedKey(xtScancode: 0x50, fallbackKeysym: 0xFFB2), // KP 2
        0x55: MappedKey(xtScancode: 0x51, fallbackKeysym: 0xFFB3), // KP 3
        0x56: MappedKey(xtScancode: 0x4B, fallbackKeysym: 0xFFB4), // KP 4
        0x57: MappedKey(xtScancode: 0x4C, fallbackKeysym: 0xFFB5), // KP 5
        0x58: MappedKey(xtScancode: 0x4D, fallbackKeysym: 0xFFB6), // KP 6
        0x59: MappedKey(xtScancode: 0x47, fallbackKeysym: 0xFFB7), // KP 7
        0x5B: MappedKey(xtScancode: 0x48, fallbackKeysym: 0xFFB8), // KP 8
        0x5C: MappedKey(xtScancode: 0x49, fallbackKeysym: 0xFFB9), // KP 9
        0x41: MappedKey(xtScancode: 0x53, fallbackKeysym: 0xFFAE), // KP .
        0x43: MappedKey(xtScancode: 0x37, fallbackKeysym: 0xFFAA), // KP *
        0x45: MappedKey(xtScancode: 0x4E, fallbackKeysym: 0xFFAB), // KP +
        0x4E: MappedKey(xtScancode: 0x4A, fallbackKeysym: 0xFFAD), // KP -
        0x4B: MappedKey(xtScancode: 0xB5, fallbackKeysym: 0xFFAF), // KP / (E0 35)
        0x4C: MappedKey(xtScancode: 0x9C, fallbackKeysym: 0xFF8D), // KP Enter (E0 1C)
        0x47: MappedKey(xtScancode: 0x45, fallbackKeysym: 0xFF7F), // Clear -> NumLock
    ]
}
