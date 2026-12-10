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

    /// Drives software-timed Breathing / Color Cycle / Strobe effects over HID LampArray
    /// ONLY while `mode != .staticColor` and `effectiveBrightness != .off` (zero CPU in Static/Off).
    final class KeyboardRGBAnimator: @unchecked Sendable {
        private let lamp = HIDLampArrayController()
        private let available: Bool
        private var timer: Timer?
        private var phase: Double = 0
        private var settings: ASUSControlSettings = SettingsStore.shared.load()
        private var forcedOff: Bool = false
        private var lastStaticSignature: String = ""

        init() {
            self.available = lamp.isAvailable()
        }

        func sync(settings: ASUSControlSettings, forcedOff: Bool) {
            self.settings = settings
            self.forcedOff = forcedOff
            guard available else { return }

            let effectiveLevel: KeyboardBrightnessLevel = forcedOff ? .off : settings.keyboardBrightness
            if effectiveLevel == .off || settings.rgbMode == .staticColor {
                timer?.invalidate()
                timer = nil
                let sig = "\(effectiveLevel.rawValue)-\(settings.rgbMode.rawValue)-\(settings.rgbRed)-\(settings.rgbGreen)-\(settings.rgbBlue)"
                if sig != lastStaticSignature {
                    lastStaticSignature = sig
                    _ = lamp.applyFrame(
                        red: settings.rgbRed,
                        green: settings.rgbGreen,
                        blue: settings.rgbBlue,
                        intensity: HIDLampArrayController.intensityByte(for: effectiveLevel)
                    )
                }
                return
            }
            lastStaticSignature = ""

            if timer == nil {
                timer = Timer.scheduledTimer(withTimeInterval: 0.06, repeats: true) { [weak self] _ in
                    self?.tick()
                }
                if let timer {
                    RunLoop.main.add(timer, forMode: .common)
                }
            }
        }

        private func tick() {
            let effectiveLevel: KeyboardBrightnessLevel = forcedOff ? .off : settings.keyboardBrightness
            let maxIntensity = Double(HIDLampArrayController.intensityByte(for: effectiveLevel))
            guard effectiveLevel != .off, maxIntensity > 0 else {
                timer?.invalidate()
                timer = nil
                return
            }

            let dt = 0.06
            let period: Double = {
                switch settings.rgbSpeed {
                case .slow:   return 4.8
                case .medium: return 2.4
                case .fast:   return 1.1
                }
            }()
            phase = (phase + dt / period).truncatingRemainder(dividingBy: 1.0)

            switch settings.rgbMode {
            case .staticColor:
                timer?.invalidate()
                timer = nil
            case .breathe:
                let wave = 0.10 + 0.90 * (0.5 - 0.5 * cos(phase * 2.0 * .pi))
                let inten = UInt8(clamping: Int((maxIntensity * wave).rounded()))
                _ = lamp.applyFrame(red: settings.rgbRed, green: settings.rgbGreen, blue: settings.rgbBlue, intensity: inten)
            case .colorCycle:
                let (r, g, b) = hsvToRGB(h: phase * 360.0)
                _ = lamp.applyFrame(red: r, green: g, blue: b, intensity: UInt8(clamping: Int(maxIntensity)))
            case .strobe:
                let on = phase < 0.35
                let inten: UInt8 = on ? UInt8(clamping: Int(maxIntensity)) : 0
                _ = lamp.applyFrame(red: settings.rgbRed, green: settings.rgbGreen, blue: settings.rgbBlue, intensity: inten)
            }
        }

        private func hsvToRGB(h: Double) -> (UInt8, UInt8, UInt8) {
            let c = 1.0
            let x = 1.0 - abs((h / 60.0).truncatingRemainder(dividingBy: 2.0) - 1.0)
            let (rf, gf, bf): (Double, Double, Double)
            switch h {
            case 0..<60:    (rf, gf, bf) = (c, x, 0)
            case 60..<120:  (rf, gf, bf) = (x, c, 0)
            case 120..<180: (rf, gf, bf) = (0, c, x)
            case 180..<240: (rf, gf, bf) = (0, x, c)
            case 240..<300: (rf, gf, bf) = (x, 0, c)
            default:        (rf, gf, bf) = (c, 0, x)
            }
            return (UInt8((rf * 255).rounded()), UInt8((gf * 255).rounded()), UInt8((bf * 255).rounded()))
        }
    }

    final class ScreenLockMonitor: NSObject, @unchecked Sendable {
        var isScreenLocked: Bool = ScreenLockDetector.isScreenLockedNow()
        var isDisplayAsleep: Bool = false
        private var onStateChange: () -> Void = {}

        func bind(_ handler: @escaping () -> Void) {
            self.onStateChange = handler
        }

        func shouldSuppressLights(settings: ASUSControlSettings) -> Bool {
            guard settings.smartTurnOffKeyboardWhenLocked else { return false }
            return isScreenLocked || isDisplayAsleep || ScreenLockDetector.isScreenLockedNow()
        }

        @objc func handleScreenLocked(_ note: Notification) {
            isScreenLocked = true
            AsusCtlDaemonMain.log("Screen locked — suppressing keyboard lighting.")
            onStateChange()
        }

        @objc func handleScreenUnlocked(_ note: Notification) {
            isScreenLocked = ScreenLockDetector.isScreenLockedNow()
            isDisplayAsleep = false
            AsusCtlDaemonMain.log("Screen unlocked (locked=\(isScreenLocked)) — syncing keyboard lighting.")
            onStateChange()
        }
    }

    final class SmartModeCoordinator: @unchecked Sendable {
        private let bridge = AsusBridgeClient()
        private let inspector = IORegistryInspector()
        private let cpuSampler = CPULoadSampler()
        private let appDetector = FrontmostAppDetector()
        private let boostCtrl = NullMothBoostController()
        private let lowPowerCtrl = MacOSLowPowerController()
        private let displayCtrl = DisplayRefreshController()
        private let engine = SmartModePolicyEngine()

        private var lastTier: SmartTier?
        private var lastAppliedPL1: Int?
        private var lastAppliedPL2: Int?
        private var appliedSmartFanCurve = false
        var keyboardDimmedBySmart = false
        private let lightingCtrl = TufKeyboardLightingController()
        private var lastSmartOnAC: Bool?
        private var lastSmartControlLowPower: Bool?
        private var didSetLowPowerBySmart = false
        private var cachedLowPowerMode: Bool?
        private var lastLowPowerSampleTime: Date = .distantPast

        func resetEngine() {
            engine.reset()
            lastTier = nil
            lastAppliedPL1 = nil
            lastAppliedPL2 = nil
            lastSmartOnAC = nil
            if didSetLowPowerBySmart {
                _ = lowPowerCtrl.setLowPowerMode(false, force: true)
                didSetLowPowerBySmart = false
                cachedLowPowerMode = false
            }
            if appliedSmartFanCurve {
                _ = try? bridge.resetFanCurveToAuto(fanIndex: 0, persist: false)
                Thread.sleep(forTimeInterval: 0.15)
                _ = try? bridge.resetFanCurveToAuto(fanIndex: 1, persist: false)
                appliedSmartFanCurve = false
            }
        }

        func evaluateAndApply(force: Bool = false, lockSuppressed: Bool = false) {
            if force {
                lastTier = nil
                lastAppliedPL1 = nil
                lastAppliedPL2 = nil
            }

            let settings = SettingsStore.shared.load()
            let now = Date()
            let snap = try? bridge.fetchSnapshot()
            let onAC = inspector.inspectBattery().externalConnected
            let cpuLoad = cpuSampler.samplePercent()
            let front = appDetector.currentFrontmost(customKeywords: settings.smartCustomHeavyApps)
            let boostState = boostCtrl.readState()
            let hasPrivilege = boostCtrl.hasPasswordlessPrivilege()
            let currentHz = displayCtrl.currentRefreshRateHz()

            if cachedLowPowerMode == nil || force || now.timeIntervalSince(lastLowPowerSampleTime) >= 16 {
                cachedLowPowerMode = lowPowerCtrl.isLowPowerModeEnabled()
                lastLowPowerSampleTime = now
            }

            let iso = ISO8601DateFormatter().string(from: now)

            guard settings.smartModeEnabled else {
                if keyboardDimmedBySmart {
                    lightingCtrl.applyHardwareOnly(
                        red: settings.rgbRed,
                        green: settings.rgbGreen,
                        blue: settings.rgbBlue,
                        brightness: settings.keyboardBrightness,
                        mode: settings.rgbMode,
                        speed: settings.rgbSpeed
                    )
                    keyboardDimmedBySmart = false
                }
                if appliedSmartFanCurve {
                    _ = try? bridge.resetFanCurveToAuto(fanIndex: 0, persist: false)
                    Thread.sleep(forTimeInterval: 0.15)
                    _ = try? bridge.resetFanCurveToAuto(fanIndex: 1, persist: false)
                    appliedSmartFanCurve = false
                }
                if didSetLowPowerBySmart {
                    _ = lowPowerCtrl.setLowPowerMode(false, force: true)
                    didSetLowPowerBySmart = false
                    cachedLowPowerMode = false
                }
                lastSmartOnAC = nil
                lastSmartControlLowPower = settings.smartControlLowPowerMode
                engine.reset()
                lastTier = nil
                let liveProf = ThermalProfile(wmiCode: snap?.currentThermalProfile ?? settings.thermalProfile.wmiCode) ?? settings.thermalProfile
                let livePL1 = Int(snap?.currentPL1Watts ?? 0) > 0 ? Int(snap?.currentPL1Watts ?? 0) : settings.cpuPL1SPLWatts
                let livePL2 = Int(snap?.currentPL2Watts ?? 0) > 0 ? Int(snap?.currentPL2Watts ?? 0) : settings.cpuPL2SPPTWatts
                SmartStateStore.shared.saveIfMeaningfullyChanged(
                    SmartModeRuntimeState(
                        smartModeEnabled: false,
                        activeTier: .manual,
                        reason: "当前处于手动模式（\(liveProf.displayName)）",
                        gpuBoostFilePresent: boostState.filePresent,
                        gpuBoostEnabled: boostState.enabled,
                        privilegeHelperInstalled: hasPrivilege,
                        currentRefreshHz: currentHz,
                        lowPowerModeEnabled: cachedLowPowerMode,
                        appliedProfile: liveProf,
                        appliedPL1Watts: livePL1,
                        appliedPL2Watts: livePL2,
                        cpuLoadPercent: cpuLoad,
                        frontmostAppName: front.name,
                        updatedAtISO8601: iso
                    )
                )
                return
            }

            let tempC = Int(snap?.cpuTempCelsius ?? 0)
            let sample = SmartModeSample(
                onACPower: onAC,
                cpuTempCelsius: tempC,
                cpuLoadPercent: cpuLoad,
                frontmostAppName: front.name,
                frontmostBundleID: front.bundleID,
                activeHeavyAppMatch: front.heavyMatch,
                now: now
            )
            let decision = engine.evaluate(sample: sample, settings: settings)
            let tierChanged = (lastTier != decision.tier)

            var didApplyProfile = false
            let liveProfWMI = snap?.currentThermalProfile
            if bridge.isAvailable() && (liveProfWMI != decision.targetThermalProfile.wmiCode || tierChanged) {
                do {
                    try bridge.setThermalProfile(decision.targetThermalProfile, persist: false)
                    didApplyProfile = true
                    Thread.sleep(forTimeInterval: 0.15)
                } catch {
                    AsusCtlDaemonMain.log("SmartMode setThermalProfile error: \(error.localizedDescription)")
                }
            }

            let livePL1 = Int(snap?.currentPL1Watts ?? 0)
            let livePL2 = Int(snap?.currentPL2Watts ?? 0)
            let needsPPTWrite = didApplyProfile
                || lastAppliedPL1 != decision.targetPL1Watts
                || lastAppliedPL2 != decision.targetPL2Watts
                || (livePL1 > 0 && livePL1 != decision.targetPL1Watts)
                || (livePL2 > 0 && livePL2 != decision.targetPL2Watts)
            if bridge.isAvailable() && needsPPTWrite {
                do {
                    try bridge.setCPUPowerLimits(
                        pl1SPLWatts: decision.targetPL1Watts,
                        pl2SPPTWatts: decision.targetPL2Watts,
                        persist: false
                    )
                    lastAppliedPL1 = decision.targetPL1Watts
                    lastAppliedPL2 = decision.targetPL2Watts
                } catch {
                    AsusCtlDaemonMain.log("SmartMode setCPUPowerLimits error: \(error.localizedDescription)")
                }
            }

            if bridge.isAvailable() {
                if decision.targetUseUltraQuietFanCurve {
                    if didApplyProfile || !appliedSmartFanCurve || (snap?.customFanActive ?? 0) == 0 {
                        Thread.sleep(forTimeInterval: 0.15)
                        do {
                            try bridge.writeCustomFanCurve(
                                fanIndex: 0,
                                temperatures: SmartModePolicyEngine.ultraQuietCPUTemps,
                                dutiesPercent: SmartModePolicyEngine.ultraQuietCPUDuties,
                                persist: false
                            )
                            Thread.sleep(forTimeInterval: 0.15)
                            try bridge.writeCustomFanCurve(
                                fanIndex: 1,
                                temperatures: SmartModePolicyEngine.ultraQuietGPUTemps,
                                dutiesPercent: SmartModePolicyEngine.ultraQuietGPUDuties,
                                persist: false
                            )
                            appliedSmartFanCurve = true
                        } catch {
                            AsusCtlDaemonMain.log("SmartMode quiet fan curve error: \(error.localizedDescription)")
                        }
                    }
                } else if appliedSmartFanCurve {
                    Thread.sleep(forTimeInterval: 0.15)
                    _ = try? bridge.resetFanCurveToAuto(fanIndex: 0, persist: false)
                    Thread.sleep(forTimeInterval: 0.15)
                    _ = try? bridge.resetFanCurveToAuto(fanIndex: 1, persist: false)
                    appliedSmartFanCurve = false
                }
            }

            if settings.smartControlGPUBoost && boostState.filePresent && hasPrivilege {
                if boostState.enabled != decision.targetGPUBoost {
                    if boostCtrl.setBoostEnabled(decision.targetGPUBoost) {
                        AsusCtlDaemonMain.log("SmartMode GPU boost -> \(decision.targetGPUBoost ? "ON" : "OFF")")
                    }
                }
            }

            if settings.smartControlLowPowerMode && hasPrivilege {
                let powerChanged = (lastSmartOnAC != onAC)
                let controlJustEnabled = (lastSmartControlLowPower == false)
                if powerChanged || controlJustEnabled || force {
                    if decision.targetLowPowerMode {
                        if lowPowerCtrl.setLowPowerMode(true, force: false) {
                            didSetLowPowerBySmart = true
                            cachedLowPowerMode = true
                            lastLowPowerSampleTime = now
                            AsusCtlDaemonMain.log("SmartMode lowpowermode -> 1 (on battery transition)")
                        }
                    } else if didSetLowPowerBySmart || powerChanged {
                        if lowPowerCtrl.setLowPowerMode(false, force: false) {
                            didSetLowPowerBySmart = false
                            cachedLowPowerMode = false
                            lastLowPowerSampleTime = now
                            AsusCtlDaemonMain.log("SmartMode lowpowermode -> 0 (on AC transition)")
                        }
                    }
                }
            } else if lastSmartControlLowPower == true && !settings.smartControlLowPowerMode && didSetLowPowerBySmart && hasPrivilege {
                if lowPowerCtrl.setLowPowerMode(false, force: true) {
                    didSetLowPowerBySmart = false
                    cachedLowPowerMode = false
                    lastLowPowerSampleTime = now
                    AsusCtlDaemonMain.log("SmartMode lowpowermode -> 0 (auto-LPM disabled by user)")
                }
            }
            lastSmartOnAC = onAC
            lastSmartControlLowPower = settings.smartControlLowPowerMode

            if let targetHz = decision.targetRefreshRateHz, currentHz != targetHz {
                if displayCtrl.setRefreshRate(targetHz: targetHz) {
                    AsusCtlDaemonMain.log("SmartMode display refresh -> \(targetHz)Hz")
                }
            }

            if settings.smartControlKeyboardOnBattery {
                if decision.targetKeyboardDimOnBattery && !keyboardDimmedBySmart && settings.keyboardBrightness != .off {
                    lightingCtrl.applyHardwareOnly(
                        red: settings.rgbRed,
                        green: settings.rgbGreen,
                        blue: settings.rgbBlue,
                        brightness: .off,
                        mode: settings.rgbMode,
                        speed: settings.rgbSpeed
                    )
                    keyboardDimmedBySmart = true
                } else if !decision.targetKeyboardDimOnBattery && keyboardDimmedBySmart {
                    if !lockSuppressed {
                        lightingCtrl.applyHardwareOnly(
                            red: settings.rgbRed,
                            green: settings.rgbGreen,
                            blue: settings.rgbBlue,
                            brightness: settings.keyboardBrightness,
                            mode: settings.rgbMode,
                            speed: settings.rgbSpeed
                        )
                    }
                    keyboardDimmedBySmart = false
                }
            } else if keyboardDimmedBySmart {
                if !lockSuppressed {
                    lightingCtrl.applyHardwareOnly(
                        red: settings.rgbRed,
                        green: settings.rgbGreen,
                        blue: settings.rgbBlue,
                        brightness: settings.keyboardBrightness,
                        mode: settings.rgbMode,
                        speed: settings.rgbSpeed
                    )
                }
                keyboardDimmedBySmart = false
            }

            if tierChanged {
                AsusCtlDaemonMain.log("SmartMode tier -> \(decision.tier.rawValue) (\(decision.targetThermalProfile.displayName), PL1=\(decision.targetPL1Watts)W/PL2=\(decision.targetPL2Watts)W, GPU=\(decision.targetGPUBoost), Hz=\(decision.targetRefreshRateHz.map(String.init) ?? "keep")) | \(decision.reason)")
            }
            lastTier = decision.tier

            let updatedBoost = boostCtrl.readState()
            let updatedHz = displayCtrl.currentRefreshRateHz()
            SmartStateStore.shared.saveIfMeaningfullyChanged(
                SmartModeRuntimeState(
                    smartModeEnabled: true,
                    activeTier: decision.tier,
                    reason: decision.reason,
                    gpuBoostFilePresent: updatedBoost.filePresent,
                    gpuBoostEnabled: updatedBoost.enabled,
                    privilegeHelperInstalled: hasPrivilege,
                    currentRefreshHz: updatedHz,
                    lowPowerModeEnabled: cachedLowPowerMode,
                    appliedProfile: decision.targetThermalProfile,
                    appliedPL1Watts: decision.targetPL1Watts,
                    appliedPL2Watts: decision.targetPL2Watts,
                    cpuLoadPercent: cpuLoad,
                    frontmostAppName: front.name,
                    updatedAtISO8601: iso
                )
            )
        }
    }

    static func handlePowerSourceChange(onAC: Bool, smartCoordinator: SmartModeCoordinator, lockSuppressed: Bool) {
        let s = SettingsStore.shared.load()
        if s.smartModeEnabled {
            log("Power source changed: \(onAC ? "AC Connected" : "On Battery") — triggering SmartMode evaluation.")
            smartCoordinator.evaluateAndApply(force: true, lockSuppressed: lockSuppressed)
            return
        }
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

    static func runBootApply(configPath: String?) {
        let bridge = AsusBridgeClient()
        let lightingCtrl = TufKeyboardLightingController()
        let customURL = configPath.map { URL(fileURLWithPath: $0) }
        let settings = SettingsStore(customURL: customURL).load()

        log("Starting pre-login --boot-apply (config=\(configPath ?? "default"), ChargeLimit=\(settings.batteryChargeLimitPercent)%, LockLightsOff=\(settings.smartTurnOffKeyboardWhenLocked))")

        // Wait up to 15s for AsusBridge.kext to finish ACPI/ATKD matching at early boot
        var ready = bridge.isAvailable()
        if !ready {
            for _ in 0..<15 {
                Thread.sleep(forTimeInterval: 1.0)
                if bridge.isAvailable() {
                    ready = true
                    break
                }
            }
        }

        if ready {
            do {
                _ = try bridge.setChargeLimit(settings.batteryChargeLimitPercent, persist: false)
                log("Boot-applied battery charge limit -> \(settings.batteryChargeLimitPercent)%")
            } catch {
                log("Boot-apply setChargeLimit failed: \(error.localizedDescription)")
            }

            if settings.smartModeEnabled {
                _ = try? bridge.setThermalProfile(.silent, persist: false)
                let pl1 = min(max(settings.smartACQuietPL1Watts, 15), 65)
                let pl2 = min(max(settings.smartACQuietPL2Watts, max(25, pl1)), 85)
                _ = try? bridge.setCPUPowerLimits(pl1SPLWatts: pl1, pl2SPPTWatts: pl2, persist: false)
                log("Boot-applied quiet thermal limits -> Silent (\(pl1)W/\(pl2)W)")
            }
        } else {
            log("WARNING: AsusBridge not available within 15s during boot-apply.")
        }

        if settings.smartTurnOffKeyboardWhenLocked {
            let lamp = HIDLampArrayController()
            if !lamp.isAvailable() {
                for _ in 0..<6 {
                    Thread.sleep(forTimeInterval: 0.5)
                    if lamp.isAvailable() { break }
                }
            }
            lightingCtrl.applyHardwareOnly(
                red: settings.rgbRed,
                green: settings.rgbGreen,
                blue: settings.rgbBlue,
                brightness: .off,
                mode: settings.rgbMode,
                speed: settings.rgbSpeed
            )
            log("Boot-apply suppressed keyboard lighting for login/lock screen.")
        }
    }

    static func main() {
        let args = CommandLine.arguments
        if let bootIdx = args.firstIndex(of: "--boot-apply") {
            let cfg = (bootIdx + 1 < args.count) ? args[bootIdx + 1] : nil
            runBootApply(configPath: cfg)
            return
        }
        let runOnce = args.contains("--once")

        let bridge = AsusBridgeClient()
        let inspector = IORegistryInspector()
        let host = inspector.inspectHostIdentity()
        let brightnessCtrl = DisplayBrightnessController()
        let lightingCtrl = TufKeyboardLightingController()
        let smartCoordinator = SmartModeCoordinator()
        let rgbAnimator = KeyboardRGBAnimator()
        let lockMonitor = ScreenLockMonitor()

        log("Starting ASUS Control Daemon (asusctld v0.4.1) for \(host.boardProduct)...")
        ensureKextLoadedIfRoot()

        // Restore persisted hardware state on startup
        SettingsStore.shared.applySavedSettingsToHardware()
        Thread.sleep(forTimeInterval: 0.15)
        let startupSettings = SettingsStore.shared.load()
        let startupLockSuppressed = lockMonitor.shouldSuppressLights(settings: startupSettings)
        smartCoordinator.evaluateAndApply(force: true, lockSuppressed: startupLockSuppressed)
        rgbAnimator.sync(settings: startupSettings, forcedOff: smartCoordinator.keyboardDimmedBySmart || startupLockSuppressed)
        log("Restored saved settings: ChargeLimit=\(startupSettings.batteryChargeLimitPercent)%, SmartMode=\(startupSettings.smartModeEnabled), LockSuppressed=\(startupLockSuppressed), Profile=\(startupSettings.thermalProfile.displayName), RGB=\(startupSettings.rgbMode.displayName)")

        if runOnce {
            log("Completed --once initialization check.")
            return
        }

        let syncLockLighting: @Sendable () -> Void = {
            let s = SettingsStore.shared.load()
            let suppressed = lockMonitor.shouldSuppressLights(settings: s)
            smartCoordinator.evaluateAndApply(force: false, lockSuppressed: suppressed)
            rgbAnimator.sync(settings: s, forcedOff: smartCoordinator.keyboardDimmedBySmart || suppressed)
        }
        lockMonitor.bind {
            DispatchQueue.main.async {
                syncLockLighting()
            }
        }
        let dnc = DistributedNotificationCenter.default()
        dnc.addObserver(lockMonitor, selector: #selector(ScreenLockMonitor.handleScreenLocked(_:)), name: Notification.Name("com.apple.screenIsLocked"), object: nil, suspensionBehavior: .deliverImmediately)
        dnc.addObserver(lockMonitor, selector: #selector(ScreenLockMonitor.handleScreenUnlocked(_:)), name: Notification.Name("com.apple.screenIsUnlocked"), object: nil, suspensionBehavior: .deliverImmediately)

        // --------------------------------------------------------------------
        // Sleep / Wake / Display Sleep / Session events (NSWorkspace)
        // --------------------------------------------------------------------
        let wsCenter = NSWorkspace.shared.notificationCenter
        wsCenter.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { _ in
            lockMonitor.isDisplayAsleep = true
            syncLockLighting()
        }
        wsCenter.addObserver(forName: NSWorkspace.screensDidSleepNotification, object: nil, queue: .main) { _ in
            lockMonitor.isDisplayAsleep = true
            syncLockLighting()
        }
        wsCenter.addObserver(forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: .main) { _ in
            lockMonitor.isDisplayAsleep = false
            lockMonitor.isScreenLocked = ScreenLockDetector.isScreenLockedNow()
            syncLockLighting()
        }
        wsCenter.addObserver(forName: NSWorkspace.sessionDidResignActiveNotification, object: nil, queue: .main) { _ in
            lockMonitor.isScreenLocked = true
            syncLockLighting()
        }
        wsCenter.addObserver(forName: NSWorkspace.sessionDidBecomeActiveNotification, object: nil, queue: .main) { _ in
            lockMonitor.isScreenLocked = ScreenLockDetector.isScreenLockedNow()
            syncLockLighting()
        }
        wsCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { _ in
            lockMonitor.isDisplayAsleep = false
            lockMonitor.isScreenLocked = ScreenLockDetector.isScreenLockedNow()
            let s = SettingsStore.shared.load()
            guard s.restoreOnWake else {
                syncLockLighting()
                return
            }
            log("System woke from sleep — restoring \(host.boardProduct) hardware settings (locked=\(lockMonitor.isScreenLocked))...")
            SettingsStore.shared.applySavedSettingsToHardware()
            let suppressed = lockMonitor.shouldSuppressLights(settings: s)
            smartCoordinator.evaluateAndApply(force: true, lockSuppressed: suppressed)
            rgbAnimator.sync(settings: SettingsStore.shared.load(), forcedOff: smartCoordinator.keyboardDimmedBySmart || suppressed)
        }

        // --------------------------------------------------------------------
        // AC/Battery profile switching via IOPSNotificationCreateRunLoopSource
        // (IOKit.ps) — instant, deduplicated on real AC<->Battery transitions
        // --------------------------------------------------------------------
        let initialOnAC = inspector.inspectBattery().externalConnected
        let powerState = DaemonPowerState(
            lastOnAC: initialOnAC,
            lastAutoSwitch: startupSettings.autoSwitchProfileOnPowerChange
        )
        let powerBox = Unmanaged.passRetained(EventBox { [inspector, powerState, smartCoordinator, lockMonitor, rgbAnimator] in
            let onAC = inspector.inspectBattery().externalConnected
            guard onAC != powerState.lastOnAC else { return }
            powerState.lastOnAC = onAC
            let s = SettingsStore.shared.load()
            let suppressed = lockMonitor.shouldSuppressLights(settings: s)
            handlePowerSourceChange(onAC: onAC, smartCoordinator: smartCoordinator, lockSuppressed: suppressed)
            rgbAnimator.sync(settings: s, forcedOff: smartCoordinator.keyboardDimmedBySmart || suppressed)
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
        ipcRelay.rebind { [inspector, powerState, smartCoordinator, rgbAnimator, lockMonitor] in
            let s = SettingsStore.shared.load()
            log("Settings changed externally (org.asuscontrol.settingsChanged): ChargeLimit=\(s.batteryChargeLimitPercent)%, SmartMode=\(s.smartModeEnabled), Profile=\(s.thermalProfile.displayName)")
            let onAC = inspector.inspectBattery().externalConnected
            powerState.lastOnAC = onAC
            let autoJustEnabled = !powerState.lastAutoSwitch && s.autoSwitchProfileOnPowerChange
            powerState.lastAutoSwitch = s.autoSwitchProfileOnPowerChange
            let suppressed = lockMonitor.shouldSuppressLights(settings: s)
            if s.smartModeEnabled {
                smartCoordinator.evaluateAndApply(force: true, lockSuppressed: suppressed)
            } else if autoJustEnabled || (!onAC && s.thermalProfile == .turbo) {
                smartCoordinator.resetEngine()
                handlePowerSourceChange(onAC: onAC, smartCoordinator: smartCoordinator, lockSuppressed: suppressed)
            } else {
                smartCoordinator.evaluateAndApply(force: false, lockSuppressed: suppressed)
            }
            DispatchQueue.main.async {
                rgbAnimator.sync(settings: s, forcedOff: smartCoordinator.keyboardDimmedBySmart || suppressed)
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
            var lastCode: UInt32 = 0
            var lastHandledAt: Date = .distantPast
            init(lastHotkeySeq: UInt32) { self.lastHotkeySeq = lastHotkeySeq }
        }
        let hotkeyState = HotkeyLoopState(lastHotkeySeq: (try? bridge.fetchSnapshot().hotkeySequence) ?? 0)

        if bridge.isKextLoaded() {
            let hotkeyTimer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { _ in
                guard let snap = try? bridge.fetchSnapshot(), snap.hotkeySequence != hotkeyState.lastHotkeySeq else { return }
                hotkeyState.lastHotkeySeq = snap.hotkeySequence
                let code = snap.lastHotkeyCode
                let now = Date()
                // Debounce rapid ACPI repeat bursts for step-wise keyboard keys
                if (code == 0xC4 || code == 0xC5 || code == 0xB3),
                   hotkeyState.lastCode == code,
                   now.timeIntervalSince(hotkeyState.lastHandledAt) < 0.35 {
                    return
                }
                hotkeyState.lastCode = code
                hotkeyState.lastHandledAt = now

                let onAC = inspector.inspectBattery().externalConnected
                log(String(format: "Received ACPI hotkey notification code 0x%02X (seq=%u)", code, snap.hotkeySequence))
                switch code {
                case 0x86, 0x20, 0x87, 0x10:
                    if let newBrt = try? brightnessCtrl.handleHotkeyEvent(code: code) {
                        log(String(format: "Adjusted display brightness via hotkey 0x%02X -> %.1f%%", code, newBrt))
                    }
                case 0xC4, 0xC5:
                    let curSettings = SettingsStore.shared.load()
                    if lockMonitor.shouldSuppressLights(settings: curSettings) {
                        rgbAnimator.sync(settings: curSettings, forcedOff: true)
                    } else if let lvl = try? lightingCtrl.stepBrightness(up: code == 0xC4) {
                        rgbAnimator.sync(settings: SettingsStore.shared.load(), forcedOff: smartCoordinator.keyboardDimmedBySmart)
                        log("Adjusted keyboard backlight via Fn hotkey 0x\(String(format: "%02X", code)) -> \(lvl.displayName)")
                    }
                case 0xB3:
                    let curSettings = SettingsStore.shared.load()
                    if lockMonitor.shouldSuppressLights(settings: curSettings) {
                        rgbAnimator.sync(settings: curSettings, forcedOff: true)
                    } else if let mode = try? lightingCtrl.cycleMode() {
                        rgbAnimator.sync(settings: SettingsStore.shared.load(), forcedOff: smartCoordinator.keyboardDimmedBySmart)
                        log("Cycled TUF RGB mode via Fn+F4 -> \(mode.displayName)")
                    }
                case 0xAE:
                    let s = SettingsStore.shared.update { $0.smartModeEnabled = false }
                    let order: [ThermalProfile] = onAC ? [.silent, .balanced, .turbo] : [.silent, .balanced]
                    let idx = order.firstIndex(of: s.thermalProfile) ?? 0
                    let next = order[(idx + 1) % order.count]
                    _ = try? bridge.applyFullThermalProfile(next)
                    let suppressed = lockMonitor.shouldSuppressLights(settings: s)
                    smartCoordinator.evaluateAndApply(force: false, lockSuppressed: suppressed)
                    log("Cycled thermal profile via Fn+F5 -> \(next.displayName) (SmartMode paused)")
                default:
                    break
                }
            }
            RunLoop.main.add(hotkeyTimer, forMode: .common)
        } else {
            log("AsusBridge not live in-kernel; hotkey poll disabled (zero idle CPU wakeups).")
        }

        // Smart Mode 4-second adaptive regulation loop (lightweight telemetry, writes only on state transitions)
        let smartTimer = Timer.scheduledTimer(withTimeInterval: 4.0, repeats: true) { _ in
            let s = SettingsStore.shared.load()
            let suppressed = lockMonitor.shouldSuppressLights(settings: s)
            smartCoordinator.evaluateAndApply(force: false, lockSuppressed: suppressed)
            rgbAnimator.sync(settings: s, forcedOff: smartCoordinator.keyboardDimmedBySmart || suppressed)
        }
        RunLoop.main.add(smartTimer, forMode: .common)

        RunLoop.main.run()
    }
}
