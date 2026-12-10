import Foundation
import IOKit
import IOKit.hid

/// Controls ASUS TUF I2C-HID keyboard lighting (e.g. `FA507UV` `SMKB / ITE5570` `0x0B05:0x19B6`)
/// via the standard USB HID LampArray (`UsagePage 0x0059`, Reports `0x41..0x46`) interface.
public final class HIDLampArrayController: @unchecked Sendable {
    public static let asusVendorID = 0x0B05
    private static let lock = NSLock()

    public init() {}

    /// Returns `true` if an ASUS HID LampArray keyboard backlight device (`0x0B05`) is present.
    public func isAvailable() -> Bool {
        Self.lock.lock()
        defer { Self.lock.unlock() }
        return withLampArrayDevice { dev in
            var buf = [UInt8](repeating: 0, count: 64)
            buf[0] = 0x41
            var len = buf.count
            let kr = IOHIDDeviceGetReport(dev, kIOHIDReportTypeFeature, 0x41, &buf, &len)
            return kr == kIOReturnSuccess && len >= 3 && buf[0] == 0x41
        } ?? false
    }

    /// Maps `KeyboardBrightnessLevel` (0..3) to HID LampArray Intensity (`0..255`).
    public static func intensityByte(for level: KeyboardBrightnessLevel) -> UInt8 {
        switch level {
        case .off:    return 0
        case .low:    return 64
        case .medium: return 150
        case .high:   return 255
        }
    }

    /// Applies a single-frame RGB + intensity state to all lamps (`LampId 0..count-1`).
    /// When `brightness == .off`, turns LEDs off (`0,0,0,0`) under host control (`AutonomousMode = 0`).
    @discardableResult
    public func applyFrame(
        red: UInt8,
        green: UInt8,
        blue: UInt8,
        intensity: UInt8,
        autonomousFallback: Bool = false
    ) -> Bool {
        Self.lock.lock()
        defer { Self.lock.unlock() }
        return withLampArrayDevice { dev in
            // Read lamp count from Report 0x41 (default 1 zone)
            var attr = [UInt8](repeating: 0, count: 64)
            attr[0] = 0x41
            var attrLen = attr.count
            var maxLampId: UInt16 = 0
            if IOHIDDeviceGetReport(dev, kIOHIDReportTypeFeature, 0x41, &attr, &attrLen) == kIOReturnSuccess,
               attrLen >= 3 {
                let count = UInt16(attr[1]) | (UInt16(attr[2]) << 8)
                if count > 0 { maxLampId = count - 1 }
            }

            if autonomousFallback {
                let autoReport: [UInt8] = [0x46, 0x01]
                return IOHIDDeviceSetReport(dev, kIOHIDReportTypeFeature, 0x46, autoReport, autoReport.count) == kIOReturnSuccess
            }

            // Ensure host-controlled mode (AutonomousMode = 0)
            let ctrlReport: [UInt8] = [0x46, 0x00]
            let rCtrl = IOHIDDeviceSetReport(dev, kIOHIDReportTypeFeature, 0x46, ctrlReport, ctrlReport.count)
            guard rCtrl == kIOReturnSuccess else { return false }

            let effR: UInt8 = intensity == 0 ? 0 : red
            let effG: UInt8 = intensity == 0 ? 0 : green
            let effB: UInt8 = intensity == 0 ? 0 : blue
            let rangeReport: [UInt8] = [
                0x45,
                0x01, // UpdateComplete
                0x00, 0x00,
                UInt8(maxLampId & 0xFF), UInt8((maxLampId >> 8) & 0xFF),
                effR,
                effG,
                effB,
                intensity
            ]
            return IOHIDDeviceSetReport(dev, kIOHIDReportTypeFeature, 0x45, rangeReport, rangeReport.count) == kIOReturnSuccess
        } ?? false
    }

    private func withLampArrayDevice<T>(_ body: (IOHIDDevice) -> T) -> T? {
        let mgr = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        let match: [String: Any] = [kIOHIDVendorIDKey: Self.asusVendorID]
        IOHIDManagerSetDeviceMatching(mgr, match as CFDictionary)
        guard IOHIDManagerOpen(mgr, IOOptionBits(kIOHIDOptionsTypeNone)) == kIOReturnSuccess,
              let devices = IOHIDManagerCopyDevices(mgr) as? Set<IOHIDDevice> else {
            return nil
        }
        defer { IOHIDManagerClose(mgr, IOOptionBits(kIOHIDOptionsTypeNone)) }

        for dev in devices {
            guard IOHIDDeviceOpen(dev, IOOptionBits(kIOHIDOptionsTypeNone)) == kIOReturnSuccess else {
                continue
            }
            defer { IOHIDDeviceClose(dev, IOOptionBits(kIOHIDOptionsTypeNone)) }
            var buf = [UInt8](repeating: 0, count: 64)
            buf[0] = 0x41
            var len = buf.count
            if IOHIDDeviceGetReport(dev, kIOHIDReportTypeFeature, 0x41, &buf, &len) == kIOReturnSuccess,
               len >= 3, buf[0] == 0x41 {
                return body(dev)
            }
        }
        return nil
    }
}
