import Foundation
import AppKit
import IOKit.ps
import ASUSControlCore

@main
struct AsusCtlDaemonMain {
    static func log(_ message: String) {
        let ts = ISO8601DateFormatter().string(from: Date())
        print("[\(ts)] [asusctld] \(message)")
        fflush(stdout)
    }

    static func ensureKextLoadedIfRoot() {
        let bridge = AsusBridgeClient()
        guard !bridge.isKextLoaded(), geteuid() == 0 else { return }

        let srcPath = "/Library/Application Support/ASUSControl/AsusBridge.kext"
        let dstPath = "/tmp/AsusBridge.kext"
        let fm = FileManager.default
        if fm.fileExists(atPath: srcPath) {
            try? fm.removeItem(atPath: dstPath)
            try? fm.copyItem(atPath: srcPath, toPath: dstPath)
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/usr/bin/kmutil")
            proc.arguments = ["load", "-p", dstPath]
            try? proc.run()
            proc.waitUntilExit()
        }
    }

    // MARK: - Sendable boxes for event callbacks
    final class EventBox: @unchecked Sendable {
        let handler: @Sendable () -> Void
        init(handler: @escaping @Sendable () -> Void) { self.handler = handler }
    }

    final class DaemonPowerState: @unchecked Sendable {
        var lastOnAC: Bool
        var lastAutoSwitch: Bool
        init(lastOnAC: Bool, lastAutoSwitch: Bool) {
            self.lastOnAC = lastOnAC
            self.lastAutoSwitch = lastAutoSwitch
        }
    }

    static func handlePowerSourceChange(onAC: Bool) {
        let s = SettingsStore.shared.load()
        let bridge = AsusBridgeClient()
        log("Power source changed: \(onAC ? "AC Connected" : "On Battery")")
        if s.autoSwitchProfileOnPowerChange {
            let target = onAC ? s.acPreferredProfile : s.batteryPreferredProfile
            if s.thermalProfile != target {
                do {
                    try bridge.setThermalProfile(target)
                    log("Auto-switched thermal profile to \(target.displayName)")
                } catch {
                    log("Failed to auto-switch profile: \(error.localizedDescription)")
                }
            }
        } else if !onAC && s.thermalProfile == .turbo {
            // Safety fallback: Turbo is not supported on battery
            _ = try? bridge.setThermalProfile(.balanced)
            log("Downgraded Turbo to Balanced on battery transition.")
        }
    }

    static func main() {
        let args = CommandLine.arguments
        let runOnce = args.contains("--once")

        let bridge = AsusBridgeClient()
        let inspector = IORegistryInspector()
        let host = inspector.inspectHostIdentity()
        let brightnessCtrl = DisplayBrightnessController()
        let lightingCtrl = TufKeyboardLightingController()

        log("Starting ASUS Control Daemon (asusctld v0.4.1) for \(host.boardProduct)...")
        ensureKextLoadedIfRoot()

        // Restore persisted hardware state on startup
        SettingsStore.shared.applySavedSettingsToHardware()
        let initialSettings = SettingsStore.shared.load()
        log("Restored saved settings: ChargeLimit=\(initialSettings.batteryChargeLimitPercent)%, Profile=\(initialSettings.thermalProfile.displayName), RGB=\(initialSettings.rgbMode.displayName)")

        if runOnce {
            log("Completed --once initialization check.")
            return
        }

        // --------------------------------------------------------------------
        // Wake-from-sleep restoration (NSWorkspace, event-driven — no polling)
        // --------------------------------------------------------------------
        let wsCenter = NSWorkspace.shared.notificationCenter
        wsCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { _ in
            let s = SettingsStore.shared.load()
            guard s.restoreOnWake else { return }
            log("System woke from sleep — restoring \(host.boardProduct) hardware settings...")
            SettingsStore.shared.applySavedSettingsToHardware()
        }

        // --------------------------------------------------------------------
        // AC/Battery profile switching via IOPSNotificationCreateRunLoopSource
        // (IOKit.ps) — instant, deduplicated on real AC<->Battery transitions
        // --------------------------------------------------------------------
        let initialOnAC = inspector.inspectBattery().externalConnected
        let powerState = DaemonPowerState(
            lastOnAC: initialOnAC,
            lastAutoSwitch: initialSettings.autoSwitchProfileOnPowerChange
        )
        let powerBox = Unmanaged.passRetained(EventBox { [inspector, powerState] in
            let onAC = inspector.inspectBattery().externalConnected
            guard onAC != powerState.lastOnAC else { return }
            powerState.lastOnAC = onAC
            handlePowerSourceChange(onAC: onAC)
        }).toOpaque()
        if let powerSource = IOPSNotificationCreateRunLoopSource({ refcon in
            guard let refcon else { return }
            let box = Unmanaged<EventBox>.fromOpaque(refcon).takeUnretainedValue()
            box.handler()
        }, powerBox)?.takeRetainedValue() {
            CFRunLoopAddSource(CFRunLoopGetMain(), powerSource, .defaultMode)
            log("IOPS power-source notification source installed (event-driven, initial onAC=\(initialOnAC)).")
        } else {
            log("WARNING: IOPSNotificationCreateRunLoopSource failed; power events will follow wake notifications only.")
        }

        // --------------------------------------------------------------------
        // Live IPC: DistributedNotificationCenter "org.asuscontrol.settingsChanged"
        // Ignore self-posted updates and never re-apply profile on external manual
        // switches (prevents infinite notification/WMI write loops).
        // --------------------------------------------------------------------
        let ipcRelay = SettingsChangeRelay(ignoreSelf: true)
        ipcRelay.rebind { [inspector, powerState] in
            let s = SettingsStore.shared.load()
            log("Settings changed externally (org.asuscontrol.settingsChanged): ChargeLimit=\(s.batteryChargeLimitPercent)%, Profile=\(s.thermalProfile.displayName), AutoSwitch=\(s.autoSwitchProfileOnPowerChange)")
            let onAC = inspector.inspectBattery().externalConnected
            powerState.lastOnAC = onAC
            let autoJustEnabled = !powerState.lastAutoSwitch && s.autoSwitchProfileOnPowerChange
            powerState.lastAutoSwitch = s.autoSwitchProfileOnPowerChange
            if autoJustEnabled || (!onAC && s.thermalProfile == .turbo) {
                handlePowerSourceChange(onAC: onAC)
            }
        }
        DistributedNotificationCenter.default().addObserver(
            ipcRelay,
            selector: #selector(SettingsChangeRelay.settingsChanged(_:)),
            name: Notification.Name(SettingsStore.settingsChangedNotification),
            object: nil,
            suspensionBehavior: .deliverImmediately
        )

        // --------------------------------------------------------------------
        // ACPI/ATKD/EDP1 hotkey events: the kext has no user-space event push,
        // so snapshot polling remains — but at a relaxed 1 s interval and only
        // while AsusBridge is live in-kernel (0 wakeups when staged/AuxKC).
        // --------------------------------------------------------------------
        final class HotkeyLoopState: @unchecked Sendable {
            var lastHotkeySeq: UInt32
            init(lastHotkeySeq: UInt32) { self.lastHotkeySeq = lastHotkeySeq }
        }
        let hotkeyState = HotkeyLoopState(lastHotkeySeq: (try? bridge.fetchSnapshot().hotkeySequence) ?? 0)

        if bridge.isKextLoaded() {
            let hotkeyTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { _ in
                guard let snap = try? bridge.fetchSnapshot(), snap.hotkeySequence != hotkeyState.lastHotkeySeq else { return }
                hotkeyState.lastHotkeySeq = snap.hotkeySequence
                let code = snap.lastHotkeyCode
                let onAC = inspector.inspectBattery().externalConnected
                log(String(format: "Received ACPI hotkey notification code 0x%02X (seq=%u)", code, snap.hotkeySequence))
                switch code {
                case 0x86, 0x20, 0x87, 0x10:
                    if let newBrt = try? brightnessCtrl.handleHotkeyEvent(code: code) {
                        log(String(format: "Adjusted display brightness via hotkey 0x%02X -> %.1f%%", code, newBrt))
                    }
                case 0xB3:
                    if let mode = try? lightingCtrl.cycleMode() {
                        log("Cycled TUF RGB mode via Fn+F4 -> \(mode.displayName)")
                    }
                case 0xAE:
                    let s = SettingsStore.shared.load()
                    let order: [ThermalProfile] = onAC ? [.silent, .balanced, .turbo] : [.silent, .balanced]
                    let idx = order.firstIndex(of: s.thermalProfile) ?? 0
                    let next = order[(idx + 1) % order.count]
                    _ = try? bridge.setThermalProfile(next)
                    log("Cycled thermal profile via Fn+F5 -> \(next.displayName)")
                default:
                    break
                }
            }
            RunLoop.main.add(hotkeyTimer, forMode: .common)
        } else {
            log("AsusBridge not live in-kernel; hotkey poll disabled (zero idle CPU wakeups).")
        }

        RunLoop.main.run()
    }
}
