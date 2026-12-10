import Foundation

/// Persistent user configuration for ASUS Control for macOS (`FX707ZM`).
public struct ASUSControlSettings: Codable, Sendable, Equatable {
    public var batteryChargeLimitPercent: Int
    public var thermalProfile: ThermalProfile
    public var acPreferredProfile: ThermalProfile
    public var batteryPreferredProfile: ThermalProfile
    public var autoSwitchProfileOnPowerChange: Bool
    public var restoreOnWake: Bool

    public var customFanCurveEnabled: Bool
    public var customCPUFanTemps: [UInt8]
    public var customCPUFanDuties: [UInt8]
    public var customGPUFanTemps: [UInt8]
    public var customGPUFanDuties: [UInt8]

    public var customPPTEnabled: Bool
    public var cpuPL1SPLWatts: Int
    public var cpuPL2SPPTWatts: Int

    public var lastDisplayBrightnessPercent: Double
    public var keyboardBrightness: KeyboardBrightnessLevel
    public var rgbMode: TufRGBMode
    public var rgbRed: UInt8
    public var rgbGreen: UInt8
    public var rgbBlue: UInt8
    public var rgbSpeed: TufRGBSpeed

    // MARK: - Smart Mode (Windows-like Dynamic Power / GPU / Refresh Regulation)
    public var smartModeEnabled: Bool
    public var smartRefreshPolicy: SmartRefreshPolicy
    public var smartControlGPUBoost: Bool
    public var smartControlLowPowerMode: Bool
    public var smartControlKeyboardOnBattery: Bool
    public var smartTurnOffKeyboardWhenLocked: Bool
    public var smartThermalGuardEnabled: Bool
    public var smartQuietFanCurveEnabled: Bool
    public var menuBarShowResourceMetrics: Bool
    public var smartACQuietPL1Watts: Int
    public var smartACQuietPL2Watts: Int
    public var smartACBoostPL1Watts: Int
    public var smartACBoostPL2Watts: Int
    public var smartBatteryPL1Watts: Int
    public var smartBatteryPL2Watts: Int
    public var smartThermalThrottleTempC: Int
    public var smartThermalRecoverTempC: Int
    public var smartCPUBoostThresholdPercent: Int
    public var smartCustomHeavyApps: [String]

    public init(
        batteryChargeLimitPercent: Int = 80,
        thermalProfile: ThermalProfile = .balanced,
        acPreferredProfile: ThermalProfile = .balanced,
        batteryPreferredProfile: ThermalProfile = .silent,
        autoSwitchProfileOnPowerChange: Bool = true,
        restoreOnWake: Bool = true,
        customFanCurveEnabled: Bool = false,
        customCPUFanTemps: [UInt8] = [50, 56, 62, 66, 70, 74, 78, 82],
        customCPUFanDuties: [UInt8] = [14, 18, 25, 32, 40, 50, 62, 75],
        customGPUFanTemps: [UInt8] = [50, 56, 62, 66, 70, 74, 78, 82],
        customGPUFanDuties: [UInt8] = [10, 15, 22, 30, 38, 48, 60, 72],
        customPPTEnabled: Bool = false,
        cpuPL1SPLWatts: Int = 45,
        cpuPL2SPPTWatts: Int = 65,
        lastDisplayBrightnessPercent: Double = 75.0,
        keyboardBrightness: KeyboardBrightnessLevel = .medium,
        rgbMode: TufRGBMode = .staticColor,
        rgbRed: UInt8 = 255,
        rgbGreen: UInt8 = 170,
        rgbBlue: UInt8 = 0,
        rgbSpeed: TufRGBSpeed = .medium,
        smartModeEnabled: Bool = true,
        smartRefreshPolicy: SmartRefreshPolicy = .ac144Battery60,
        smartControlGPUBoost: Bool = true,
        smartControlLowPowerMode: Bool = true,
        smartControlKeyboardOnBattery: Bool = true,
        smartTurnOffKeyboardWhenLocked: Bool = true,
        smartThermalGuardEnabled: Bool = true,
        smartQuietFanCurveEnabled: Bool = true,
        menuBarShowResourceMetrics: Bool = true,
        smartACQuietPL1Watts: Int = 35,
        smartACQuietPL2Watts: Int = 45,
        smartACBoostPL1Watts: Int = 65,
        smartACBoostPL2Watts: Int = 85,
        smartBatteryPL1Watts: Int = 25,
        smartBatteryPL2Watts: Int = 35,
        smartThermalThrottleTempC: Int = 82,
        smartThermalRecoverTempC: Int = 70,
        smartCPUBoostThresholdPercent: Int = 45,
        smartCustomHeavyApps: [String] = []
    ) {
        self.batteryChargeLimitPercent = min(max(batteryChargeLimitPercent, 60), 100)
        self.thermalProfile = thermalProfile
        self.acPreferredProfile = acPreferredProfile
        self.batteryPreferredProfile = batteryPreferredProfile == .turbo ? .balanced : batteryPreferredProfile
        self.autoSwitchProfileOnPowerChange = autoSwitchProfileOnPowerChange
        self.restoreOnWake = restoreOnWake
        self.customFanCurveEnabled = customFanCurveEnabled
        self.customCPUFanTemps = customCPUFanTemps
        self.customCPUFanDuties = customCPUFanDuties
        self.customGPUFanTemps = customGPUFanTemps
        self.customGPUFanDuties = customGPUFanDuties
        self.customPPTEnabled = customPPTEnabled
        self.cpuPL1SPLWatts = cpuPL1SPLWatts
        self.cpuPL2SPPTWatts = cpuPL2SPPTWatts
        self.lastDisplayBrightnessPercent = lastDisplayBrightnessPercent
        self.keyboardBrightness = keyboardBrightness
        self.rgbMode = rgbMode
        self.rgbRed = rgbRed
        self.rgbGreen = rgbGreen
        self.rgbBlue = rgbBlue
        self.rgbSpeed = rgbSpeed
        self.smartModeEnabled = smartModeEnabled
        self.smartRefreshPolicy = smartRefreshPolicy
        self.smartControlGPUBoost = smartControlGPUBoost
        self.smartControlLowPowerMode = smartControlLowPowerMode
        self.smartControlKeyboardOnBattery = smartControlKeyboardOnBattery
        self.smartTurnOffKeyboardWhenLocked = smartTurnOffKeyboardWhenLocked
        self.smartThermalGuardEnabled = smartThermalGuardEnabled
        self.smartQuietFanCurveEnabled = smartQuietFanCurveEnabled
        self.menuBarShowResourceMetrics = menuBarShowResourceMetrics
        self.smartACQuietPL1Watts = smartACQuietPL1Watts
        self.smartACQuietPL2Watts = smartACQuietPL2Watts
        self.smartACBoostPL1Watts = smartACBoostPL1Watts
        self.smartACBoostPL2Watts = smartACBoostPL2Watts
        self.smartBatteryPL1Watts = smartBatteryPL1Watts
        self.smartBatteryPL2Watts = smartBatteryPL2Watts
        self.smartThermalThrottleTempC = smartThermalThrottleTempC
        self.smartThermalRecoverTempC = smartThermalRecoverTempC
        self.smartCPUBoostThresholdPercent = smartCPUBoostThresholdPercent
        self.smartCustomHeavyApps = smartCustomHeavyApps
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = ASUSControlSettings()
        self.batteryChargeLimitPercent = min(max(try c.decodeIfPresent(Int.self, forKey: .batteryChargeLimitPercent) ?? d.batteryChargeLimitPercent, 60), 100)
        self.thermalProfile = try c.decodeIfPresent(ThermalProfile.self, forKey: .thermalProfile) ?? d.thermalProfile
        self.acPreferredProfile = try c.decodeIfPresent(ThermalProfile.self, forKey: .acPreferredProfile) ?? d.acPreferredProfile
        let decodedBat = try c.decodeIfPresent(ThermalProfile.self, forKey: .batteryPreferredProfile) ?? d.batteryPreferredProfile
        self.batteryPreferredProfile = decodedBat == .turbo ? .balanced : decodedBat
        self.autoSwitchProfileOnPowerChange = try c.decodeIfPresent(Bool.self, forKey: .autoSwitchProfileOnPowerChange) ?? d.autoSwitchProfileOnPowerChange
        self.restoreOnWake = try c.decodeIfPresent(Bool.self, forKey: .restoreOnWake) ?? d.restoreOnWake
        self.customFanCurveEnabled = try c.decodeIfPresent(Bool.self, forKey: .customFanCurveEnabled) ?? d.customFanCurveEnabled
        self.customCPUFanTemps = try c.decodeIfPresent([UInt8].self, forKey: .customCPUFanTemps) ?? d.customCPUFanTemps
        self.customCPUFanDuties = try c.decodeIfPresent([UInt8].self, forKey: .customCPUFanDuties) ?? d.customCPUFanDuties
        self.customGPUFanTemps = try c.decodeIfPresent([UInt8].self, forKey: .customGPUFanTemps) ?? d.customGPUFanTemps
        self.customGPUFanDuties = try c.decodeIfPresent([UInt8].self, forKey: .customGPUFanDuties) ?? d.customGPUFanDuties
        self.customPPTEnabled = try c.decodeIfPresent(Bool.self, forKey: .customPPTEnabled) ?? d.customPPTEnabled
        self.cpuPL1SPLWatts = try c.decodeIfPresent(Int.self, forKey: .cpuPL1SPLWatts) ?? d.cpuPL1SPLWatts
        self.cpuPL2SPPTWatts = try c.decodeIfPresent(Int.self, forKey: .cpuPL2SPPTWatts) ?? d.cpuPL2SPPTWatts
        self.lastDisplayBrightnessPercent = try c.decodeIfPresent(Double.self, forKey: .lastDisplayBrightnessPercent) ?? d.lastDisplayBrightnessPercent
        self.keyboardBrightness = try c.decodeIfPresent(KeyboardBrightnessLevel.self, forKey: .keyboardBrightness) ?? d.keyboardBrightness
        self.rgbMode = try c.decodeIfPresent(TufRGBMode.self, forKey: .rgbMode) ?? d.rgbMode
        self.rgbRed = try c.decodeIfPresent(UInt8.self, forKey: .rgbRed) ?? d.rgbRed
        self.rgbGreen = try c.decodeIfPresent(UInt8.self, forKey: .rgbGreen) ?? d.rgbGreen
        self.rgbBlue = try c.decodeIfPresent(UInt8.self, forKey: .rgbBlue) ?? d.rgbBlue
        self.rgbSpeed = try c.decodeIfPresent(TufRGBSpeed.self, forKey: .rgbSpeed) ?? d.rgbSpeed
        self.smartModeEnabled = try c.decodeIfPresent(Bool.self, forKey: .smartModeEnabled) ?? d.smartModeEnabled
        self.smartRefreshPolicy = try c.decodeIfPresent(SmartRefreshPolicy.self, forKey: .smartRefreshPolicy) ?? d.smartRefreshPolicy
        self.smartControlGPUBoost = try c.decodeIfPresent(Bool.self, forKey: .smartControlGPUBoost) ?? d.smartControlGPUBoost
        self.smartControlLowPowerMode = try c.decodeIfPresent(Bool.self, forKey: .smartControlLowPowerMode) ?? d.smartControlLowPowerMode
        self.smartControlKeyboardOnBattery = try c.decodeIfPresent(Bool.self, forKey: .smartControlKeyboardOnBattery) ?? d.smartControlKeyboardOnBattery
        self.smartTurnOffKeyboardWhenLocked = try c.decodeIfPresent(Bool.self, forKey: .smartTurnOffKeyboardWhenLocked) ?? d.smartTurnOffKeyboardWhenLocked
        self.smartThermalGuardEnabled = try c.decodeIfPresent(Bool.self, forKey: .smartThermalGuardEnabled) ?? d.smartThermalGuardEnabled
        self.smartQuietFanCurveEnabled = try c.decodeIfPresent(Bool.self, forKey: .smartQuietFanCurveEnabled) ?? d.smartQuietFanCurveEnabled
        self.menuBarShowResourceMetrics = try c.decodeIfPresent(Bool.self, forKey: .menuBarShowResourceMetrics) ?? d.menuBarShowResourceMetrics
        self.smartACQuietPL1Watts = try c.decodeIfPresent(Int.self, forKey: .smartACQuietPL1Watts) ?? d.smartACQuietPL1Watts
        self.smartACQuietPL2Watts = try c.decodeIfPresent(Int.self, forKey: .smartACQuietPL2Watts) ?? d.smartACQuietPL2Watts
        self.smartACBoostPL1Watts = try c.decodeIfPresent(Int.self, forKey: .smartACBoostPL1Watts) ?? d.smartACBoostPL1Watts
        self.smartACBoostPL2Watts = try c.decodeIfPresent(Int.self, forKey: .smartACBoostPL2Watts) ?? d.smartACBoostPL2Watts
        self.smartBatteryPL1Watts = try c.decodeIfPresent(Int.self, forKey: .smartBatteryPL1Watts) ?? d.smartBatteryPL1Watts
        self.smartBatteryPL2Watts = try c.decodeIfPresent(Int.self, forKey: .smartBatteryPL2Watts) ?? d.smartBatteryPL2Watts
        self.smartThermalThrottleTempC = try c.decodeIfPresent(Int.self, forKey: .smartThermalThrottleTempC) ?? d.smartThermalThrottleTempC
        self.smartThermalRecoverTempC = try c.decodeIfPresent(Int.self, forKey: .smartThermalRecoverTempC) ?? d.smartThermalRecoverTempC
        self.smartCPUBoostThresholdPercent = try c.decodeIfPresent(Int.self, forKey: .smartCPUBoostThresholdPercent) ?? d.smartCPUBoostThresholdPercent
        self.smartCustomHeavyApps = try c.decodeIfPresent([String].self, forKey: .smartCustomHeavyApps) ?? d.smartCustomHeavyApps
    }
}

/// Selector-based relay for `DistributedNotificationCenter` (which has no
/// block-based observer API). Delivered on a background notification thread;
/// handlers must be thread-safe (`SettingsStore` / `AsusBridgeClient` are).
public final class SettingsChangeRelay: NSObject {
    private var onChange: () -> Void = {}
    private let ignoreSelf: Bool
    private let currentPID: Int32 = ProcessInfo.processInfo.processIdentifier

    public init(ignoreSelf: Bool = false) {
        self.ignoreSelf = ignoreSelf
        super.init()
    }

    public func rebind(_ handler: @escaping () -> Void) {
        onChange = handler
    }

    @objc public func settingsChanged(_ note: Notification) {
        if ignoreSelf,
           let senderPID = note.userInfo?["senderPID"] as? Int32,
           senderPID == currentPID {
            return
        }
        if ignoreSelf,
           let senderPIDNum = note.userInfo?["senderPID"] as? NSNumber,
           senderPIDNum.int32Value == currentPID {
            return
        }
        onChange()
    }
}

/// Thread-safe JSON store for reading/writing `ASUSControlSettings` and applying them to `AsusBridge.kext`.
public final class SettingsStore: @unchecked Sendable {
    public static let shared = SettingsStore()

    /// DistributedNotification name posted (coalescing) after every atomic save so
    /// `asusctl`, `asusctld`, and `ASUSControlApp` stay in live sync.
    public static let settingsChangedNotification = "org.asuscontrol.settingsChanged"

    private let lock = NSLock()
    public let configFileURL: URL

    public init(customURL: URL? = nil) {
        if let customURL {
            self.configFileURL = customURL
        } else {
            let home = FileManager.default.homeDirectoryForCurrentUser
            let dir = home.appendingPathComponent(".config/asus-control", isDirectory: true)
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            self.configFileURL = dir.appendingPathComponent("settings.json")
        }
    }

    public func load() -> ASUSControlSettings {
        lock.lock()
        defer { lock.unlock() }
        guard let data = try? Data(contentsOf: configFileURL),
              let decoded = try? JSONDecoder().decode(ASUSControlSettings.self, from: data) else {
            return ASUSControlSettings()
        }
        return decoded
    }

    public func save(_ settings: ASUSControlSettings) {
        lock.lock()
        let dir = configFileURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let encoded = try? encoder.encode(settings)
        let existingData = try? Data(contentsOf: configFileURL)
        let didChange = (encoded != nil) && (encoded != existingData)
        if didChange {
            try? encoded?.write(to: configFileURL, options: .atomic)
        }
        lock.unlock()

        // Live IPC: notify CLI / app / daemon only when persisted bytes actually changed.
        guard didChange, isUserFacingStore else { return }
        DistributedNotificationCenter.default().postNotificationName(
            Notification.Name(Self.settingsChangedNotification),
            object: nil,
            userInfo: ["senderPID": NSNumber(value: ProcessInfo.processInfo.processIdentifier)],
            deliverImmediately: false
        )
    }

    /// True when this store points at the shared user config (not a temp/test file).
    private var isUserFacingStore: Bool {
        configFileURL.path.contains(".config/asus-control")
    }

    @discardableResult
    public func update(_ mutate: (inout ASUSControlSettings) -> Void) -> ASUSControlSettings {
        var current = load()
        mutate(&current)
        save(current)
        return current
    }

    /// Re-applies all persisted settings to the hardware via `AsusBridgeClient` (used on startup, AC/Battery change, and Sleep/Wake).
    @discardableResult
    public func applySavedSettingsToHardware(bridge: AsusBridgeClient = AsusBridgeClient()) -> [String] {
        var appliedLogs: [String] = []
        guard bridge.isAvailable() else {
            return ["AsusBridge.kext not available; skipped hardware apply."]
        }

        let settings = load()
        let onAC = IORegistryInspector().inspectBattery().externalConnected

        // 1. Battery Charge Limit
        do {
            try bridge.setChargeLimit(settings.batteryChargeLimitPercent)
            appliedLogs.append("Battery charge limit -> \(settings.batteryChargeLimitPercent)%")
        } catch {
            appliedLogs.append("Battery charge limit error: \(error.localizedDescription)")
        }

        // 2. Thermal Profile & Custom PPT (skipped when Smart Mode daemon manages them dynamically)
        if !settings.smartModeEnabled {
            let targetProfile: ThermalProfile
            if settings.autoSwitchProfileOnPowerChange {
                targetProfile = onAC ? settings.acPreferredProfile : settings.batteryPreferredProfile
            } else {
                targetProfile = onAC ? settings.thermalProfile : (settings.thermalProfile == .turbo ? .balanced : settings.thermalProfile)
            }
            do {
                try bridge.setThermalProfile(targetProfile)
                appliedLogs.append("Thermal profile -> \(targetProfile.displayName) (onAC=\(onAC))")
            } catch {
                appliedLogs.append("Thermal profile error: \(error.localizedDescription)")
            }
        }

        // 3. Custom Fan Curves (if enabled)
        if settings.customFanCurveEnabled {
            do {
                try bridge.writeCustomFanCurve(
                    fanIndex: 0,
                    temperatures: settings.customCPUFanTemps,
                    dutiesPercent: settings.customCPUFanDuties
                )
                try bridge.writeCustomFanCurve(
                    fanIndex: 1,
                    temperatures: settings.customGPUFanTemps,
                    dutiesPercent: settings.customGPUFanDuties
                )
                appliedLogs.append("CPU & GPU custom 8-point fan curves applied")
            } catch {
                appliedLogs.append("Custom fan curve error: \(error.localizedDescription)")
            }
        }

        // 4. Custom CPU PPT Limits (if enabled and Smart Mode is off)
        if !settings.smartModeEnabled && settings.customPPTEnabled {
            let safePL1 = onAC ? min(settings.cpuPL1SPLWatts, 90) : min(settings.cpuPL1SPLWatts, 45)
            let safePL2 = onAC ? min(settings.cpuPL2SPPTWatts, 115) : min(settings.cpuPL2SPPTWatts, 60)
            do {
                try bridge.setCPUPowerLimits(pl1SPLWatts: safePL1, pl2SPPTWatts: max(safePL1, safePL2))
                appliedLogs.append("CPU PPT limits -> PL1=\(safePL1)W, PL2=\(max(safePL1, safePL2))W")
            } catch {
                appliedLogs.append("CPU PPT error: \(error.localizedDescription)")
            }
        }

        // 5. TUF RGB Lighting (keep lights off if screen is locked and lock suppression is enabled)
        let lockedSuppressed = settings.smartTurnOffKeyboardWhenLocked && ScreenLockDetector.isScreenLockedNow()
        if lockedSuppressed {
            TufKeyboardLightingController().applyHardwareOnly(
                red: settings.rgbRed,
                green: settings.rgbGreen,
                blue: settings.rgbBlue,
                brightness: .off,
                mode: settings.rgbMode,
                speed: settings.rgbSpeed
            )
            appliedLogs.append("TUF RGB suppressed (screen locked / awaiting unlock)")
        } else {
            do {
                try TufKeyboardLightingController().applyLighting(
                    mode: settings.rgbMode,
                    red: settings.rgbRed,
                    green: settings.rgbGreen,
                    blue: settings.rgbBlue,
                    speed: settings.rgbSpeed,
                    brightness: settings.keyboardBrightness
                )
                appliedLogs.append(String(format: "TUF RGB -> %@ #%02X%02X%02X (%@, %@)",
                                          settings.rgbMode.displayName,
                                          settings.rgbRed, settings.rgbGreen, settings.rgbBlue,
                                          settings.rgbSpeed.displayName,
                                          settings.keyboardBrightness.displayName))
            } catch {
                appliedLogs.append("TUF RGB error: \(error.localizedDescription)")
            }
        }

        return appliedLogs
    }
}
