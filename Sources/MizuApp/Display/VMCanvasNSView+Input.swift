import AppKit
import CoreGraphics

extension VMCanvasNSView {
    // MARK: - Mouse Capture & Pointer Mapping

    func setMouseCapture(_ capture: Bool) {
        guard capture != mouseCaptured else { return }
        mouseCaptured = capture
        session?.isMouseCaptured = capture
        relAccumX = 0
        relAccumY = 0

        if capture {
            window?.makeFirstResponder(self)
            warpCursorToCanvasCenter()
            captureGraceUntil = CFAbsoluteTimeGetCurrent() + 0.05
            CGAssociateMouseAndMouseCursorPosition(0)
            if !cursorIsHidden {
                NSCursor.hide()
                cursorIsHidden = true
            }
            layoutCursorLayer()
        } else {
            if buttonMask != 0, let session, session.isConnected {
                buttonMask = 0
                if effectiveAbsolutePointer {
                    session.sendPointer(x: Int(round(lastAbsoluteX)), y: Int(round(lastAbsoluteY)), buttonMask: 0)
                } else {
                    session.sendRelativePointer(dx: 0, dy: 0, buttonMask: 0)
                }
            }
            CGAssociateMouseAndMouseCursorPosition(1)
            if cursorIsHidden {
                NSCursor.unhide()
                cursorIsHidden = false
            }
            layoutCursorLayer()
        }
    }

    func releaseMouseCapture() {
        setMouseCapture(false)
    }

    /// Moves the host cursor inside the display canvas before disassociating so clicks
    /// initiated from the toolbar or Touch Bar immediately route to this view.
    private func warpCursorToCanvasCenter() {
        guard let win = window, let primaryScreen = NSScreen.screens.first else { return }
        let localCenter = NSPoint(x: bounds.midX, y: bounds.midY)
        let winPt = convert(localCenter, to: nil)
        let screenPt = win.convertPoint(toScreen: winPt)
        let cgPt = CGPoint(x: screenPt.x, y: primaryScreen.frame.height - screenPt.y)
        CGWarpMouseCursorPosition(cgPt)
    }

    func absoluteGuestPoint(from event: NSEvent, requireInsideRect: Bool) -> (Int, Int)? {
        let rect = displayRect
        guard rect.width > 0, rect.height > 0 else { return nil }
        let pt = convert(event.locationInWindow, from: nil)
        if requireInsideRect && !rect.contains(pt) {
            return nil
        }
        let gw = Double(max(1, renderedGuestWidth))
        let gh = Double(max(1, renderedGuestHeight))
        let nx = max(0.0, min(1.0, (Double(pt.x) - Double(rect.minX)) / Double(rect.width)))
        let ny = max(0.0, min(1.0, (Double(pt.y) - Double(rect.minY)) / Double(rect.height)))
        let gx = Int(round(nx * (gw - 1)))
        let gy = Int(round(ny * (gh - 1)))
        lastAbsoluteX = Double(gx)
        lastAbsoluteY = Double(gy)
        return (gx, gy)
    }

    func sendPointerMotion(_ event: NSEvent, isDrag: Bool) {
        guard let session, session.isConnected else { return }

        if effectiveAbsolutePointer {
            if mouseCaptured {
                if CFAbsoluteTimeGetCurrent() < captureGraceUntil { return }
                let gw = Double(max(1, renderedGuestWidth))
                let gh = Double(max(1, renderedGuestHeight))
                let scaleX = displayRect.width > 0 ? (gw / Double(displayRect.width)) : 1.0
                let scaleY = displayRect.height > 0 ? (gh / Double(displayRect.height)) : 1.0
                lastAbsoluteX = max(0, min(gw - 1, lastAbsoluteX + Double(event.deltaX) * scaleX))
                lastAbsoluteY = max(0, min(gh - 1, lastAbsoluteY + Double(event.deltaY) * scaleY))
                session.sendPointer(x: Int(round(lastAbsoluteX)), y: Int(round(lastAbsoluteY)), buttonMask: buttonMask)
                layoutCursorLayer()
            } else if let (gx, gy) = absoluteGuestPoint(from: event, requireInsideRect: !isDrag) {
                session.sendPointer(x: gx, y: gy, buttonMask: buttonMask)
            }
            return
        }

        // Relative PS/2 pointer mode (Windows 95 / 98 / ME, BIOS, DOS, games):
        // Never emit pointer motion until captured so the guest cursor never drifts away.
        guard mouseCaptured else { return }
        if CFAbsoluteTimeGetCurrent() < captureGraceUntil { return }
        relAccumX += Double(event.deltaX)
        relAccumY += Double(event.deltaY)
        let dx = Int(relAccumX.rounded(.towardZero))
        let dy = Int(relAccumY.rounded(.towardZero))
        if dx != 0 || dy != 0 {
            relAccumX -= Double(dx)
            relAccumY -= Double(dy)
            session.sendRelativePointer(dx: dx, dy: dy, buttonMask: buttonMask)
        }
    }

    func sendPointerButtons(_ event: NSEvent) {
        guard let session, session.isConnected else { return }
        if effectiveAbsolutePointer {
            if mouseCaptured {
                session.sendPointer(x: Int(round(lastAbsoluteX)), y: Int(round(lastAbsoluteY)), buttonMask: buttonMask)
            } else if let (gx, gy) = absoluteGuestPoint(from: event, requireInsideRect: false) {
                session.sendPointer(x: gx, y: gy, buttonMask: buttonMask)
            }
        } else if mouseCaptured {
            session.sendRelativePointer(dx: 0, dy: 0, buttonMask: buttonMask)
        }
    }

    func handleButtonDown(_ bit: UInt8, event: NSEvent) {
        window?.makeFirstResponder(self)
        if !mouseCaptured {
            guard let session, session.isConnected else { return }
            if effectiveAbsolutePointer,
               let (gx, gy) = absoluteGuestPoint(from: event, requireInsideRect: false) {
                session.sendPointer(x: gx, y: gy, buttonMask: 0)
            }
            setMouseCapture(true)
            return
        }
        buttonMask |= bit
        sendPointerButtons(event)
    }

    func handleButtonUp(_ bit: UInt8, event: NSEvent) {
        guard (buttonMask & bit) != 0 else { return }
        guard effectiveAbsolutePointer || mouseCaptured else {
            buttonMask &= ~bit
            return
        }
        buttonMask &= ~bit
        sendPointerButtons(event)
    }

    func handleScrollWheel(_ event: NSEvent) {
        guard let session, session.isConnected else { return }
        let dy = event.scrollingDeltaY
        guard abs(dy) > 0.1 else { return }
        let wheelBit: UInt8 = dy > 0 ? 0x08 : 0x10

        if effectiveAbsolutePointer {
            if mouseCaptured {
                let x = Int(round(lastAbsoluteX))
                let y = Int(round(lastAbsoluteY))
                session.sendPointer(x: x, y: y, buttonMask: buttonMask | wheelBit)
                session.sendPointer(x: x, y: y, buttonMask: buttonMask)
            } else if let (gx, gy) = absoluteGuestPoint(from: event, requireInsideRect: true) {
                session.sendPointer(x: gx, y: gy, buttonMask: buttonMask | wheelBit)
                session.sendPointer(x: gx, y: gy, buttonMask: buttonMask)
            }
        } else if mouseCaptured {
            session.sendRelativePointer(dx: 0, dy: 0, buttonMask: buttonMask | wheelBit)
            session.sendRelativePointer(dx: 0, dy: 0, buttonMask: buttonMask)
        }
    }

    // MARK: - Keyboard Input

    func handlePerformKeyEquivalent(_ event: NSEvent) -> Bool {
        if !mouseCaptured && event.modifierFlags.contains(.command) {
            let chars = event.charactersIgnoringModifiers?.lowercased() ?? ""
            if ["q", "w", "m", "h", ","].contains(chars) {
                return false
            }
        }
        handleKeyDown(event)
        return true
    }

    func handleKeyDown(_ event: NSEvent) {
        let scalar = event.charactersIgnoringModifiers?.unicodeScalars.first?.value
        session?.sendKey(down: true, macKeyCode: event.keyCode, unicodeScalar: scalar)
    }

    func handleKeyUp(_ event: NSEvent) {
        let scalar = event.charactersIgnoringModifiers?.unicodeScalars.first?.value
        session?.sendKey(down: false, macKeyCode: event.keyCode, unicodeScalar: scalar)
    }

    func handleFlagsChanged(_ event: NSEvent) {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let wasCaptureCombo = activeModifierFlags.contains([.control, .option])
        let isCaptureCombo = flags.contains([.control, .option])

        if isCaptureCombo && !wasCaptureCombo, let session, session.isConnected {
            // Clear whichever of Control / Option went down first so it stays released in the guest.
            if activeModifierFlags.contains(.control) {
                session.sendKey(down: false, macKeyCode: 0x3B)
                session.sendKey(down: false, macKeyCode: 0x3E)
            }
            if activeModifierFlags.contains(.option) {
                session.sendKey(down: false, macKeyCode: 0x3A)
                session.sendKey(down: false, macKeyCode: 0x3D)
            }
            setMouseCapture(!mouseCaptured)
            suppressCaptureComboReleases = true
            activeModifierFlags = flags
            return
        }

        if suppressCaptureComboReleases {
            activeModifierFlags = flags
            if !flags.contains(.control) && !flags.contains(.option) {
                suppressCaptureComboReleases = false
            }
            return
        }

        let kc = event.keyCode
        let isDown: Bool
        switch kc {
        case 0x38, 0x3C: isDown = flags.contains(.shift)
        case 0x3B, 0x3E: isDown = flags.contains(.control)
        case 0x3A, 0x3D: isDown = flags.contains(.option)
        case 0x37, 0x36: isDown = flags.contains(.command)
        case 0x39:       isDown = flags.contains(.capsLock)
        default:
            isDown = flags.rawValue > activeModifierFlags.rawValue
        }
        activeModifierFlags = flags
        session?.sendKey(down: isDown, macKeyCode: kc)
    }
}
