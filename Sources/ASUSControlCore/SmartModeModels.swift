import Foundation

/// Policy controlling automatic internal panel refresh rate transitions in Smart Mode.
public enum SmartRefreshPolicy: String, Codable, CaseIterable, Sendable, Identifiable {
    /// Drop to 60Hz on battery, restore 144Hz whenever plugged in.
    case ac144Battery60 = "ac144_battery60"
    /// Stay at 60Hz for quiet light desktop work even on AC; raise to 144Hz during heavy/game mode.
    case autoAll = "auto_all"
    /// Never alter display refresh rate automatically.
    case manual = "manual"

    public var id: String { rawValue }
}

/// Active Smart Mode operating tier chosen by `SmartModePolicyEngine`.
public enum SmartTier: String, Codable, Sendable {
    case batteryEco = "battery_eco"
    case acQuiet = "ac_quiet"
    case acBoost = "ac_boost"
    case thermalThrottle = "thermal_throttle"
    case manual = "manual"
}

/// Input telemetry sample fed into `SmartModePolicyEngine`.
public struct SmartModeSample: Sendable {
    public var onACPower: Bool
    public var cpuTempCelsius: Int
    public var cpuLoadPercent: Double
    public var frontmostAppName: String
    public var frontmostBundleID: String
    public var activeHeavyAppMatch: String?
    public var now: Date

    public init(
        onACPower: Bool,
        cpuTempCelsius: Int,
        cpuLoadPercent: Double,
        frontmostAppName: String = "",
        frontmostBundleID: String = "",
        activeHeavyAppMatch: String? = nil,
        now: Date = Date()
    ) {
        self.onACPower = onACPower
        self.cpuTempCelsius = cpuTempCelsius
        self.cpuLoadPercent = cpuLoadPercent
        self.frontmostAppName = frontmostAppName
        self.frontmostBundleID = frontmostBundleID
        self.activeHeavyAppMatch = activeHeavyAppMatch
        self.now = now
    }
}

/// Output hardware target produced by `SmartModePolicyEngine`.
public struct SmartModeDecision: Equatable, Sendable {
    public var tier: SmartTier
    public var targetThermalProfile: ThermalProfile
    public var targetPL1Watts: Int
    public var targetPL2Watts: Int
    public var targetGPUBoost: Bool
    public var targetLowPowerMode: Bool
    public var targetRefreshRateHz: Int?
    public var targetKeyboardDimOnBattery: Bool
    public var targetUseUltraQuietFanCurve: Bool
    public var reason: String

    public init(
        tier: SmartTier,
        targetThermalProfile: ThermalProfile,
        targetPL1Watts: Int,
        targetPL2Watts: Int,
        targetGPUBoost: Bool,
        targetLowPowerMode: Bool,
        targetRefreshRateHz: Int?,
        targetKeyboardDimOnBattery: Bool,
        targetUseUltraQuietFanCurve: Bool = false,
        reason: String
    ) {
        self.tier = tier
        self.targetThermalProfile = targetThermalProfile
        self.targetPL1Watts = targetPL1Watts
        self.targetPL2Watts = targetPL2Watts
        self.targetGPUBoost = targetGPUBoost
        self.targetLowPowerMode = targetLowPowerMode
        self.targetRefreshRateHz = targetRefreshRateHz
        self.targetKeyboardDimOnBattery = targetKeyboardDimOnBattery
        self.targetUseUltraQuietFanCurve = targetUseUltraQuietFanCurve
        self.reason = reason
    }
}

/// Live runtime status persisted by `asusctld` for `ASUSControlApp` and `asusctl`.
public struct SmartModeRuntimeState: Codable, Equatable, Sendable {
    public var smartModeEnabled: Bool
    public var activeTier: SmartTier
    public var reason: String
    public var gpuBoostFilePresent: Bool
    public var gpuBoostEnabled: Bool?
    public var privilegeHelperInstalled: Bool
    public var currentRefreshHz: Int?
    public var lowPowerModeEnabled: Bool?
    public var appliedProfile: ThermalProfile
    public var appliedPL1Watts: Int
    public var appliedPL2Watts: Int
    public var cpuLoadPercent: Double
    public var frontmostAppName: String
    public var updatedAtISO8601: String

    public init(
        smartModeEnabled: Bool = false,
        activeTier: SmartTier = .manual,
        reason: String = "未启动智能调度",
        gpuBoostFilePresent: Bool = false,
        gpuBoostEnabled: Bool? = nil,
        privilegeHelperInstalled: Bool = false,
        currentRefreshHz: Int? = nil,
        lowPowerModeEnabled: Bool? = nil,
        appliedProfile: ThermalProfile = .balanced,
        appliedPL1Watts: Int = 45,
        appliedPL2Watts: Int = 65,
        cpuLoadPercent: Double = 0,
        frontmostAppName: String = "",
        updatedAtISO8601: String = ""
    ) {
        self.smartModeEnabled = smartModeEnabled
        self.activeTier = activeTier
        self.reason = reason
        self.gpuBoostFilePresent = gpuBoostFilePresent
        self.gpuBoostEnabled = gpuBoostEnabled
        self.privilegeHelperInstalled = privilegeHelperInstalled
        self.currentRefreshHz = currentRefreshHz
        self.lowPowerModeEnabled = lowPowerModeEnabled
        self.appliedProfile = appliedProfile
        self.appliedPL1Watts = appliedPL1Watts
        self.appliedPL2Watts = appliedPL2Watts
        self.cpuLoadPercent = cpuLoadPercent
        self.frontmostAppName = frontmostAppName
        self.updatedAtISO8601 = updatedAtISO8601
    }
}

/// Thread-safe store for `~/.config/asus-control/smart-state.json`.
public final class SmartStateStore: @unchecked Sendable {
    public static let shared = SmartStateStore()

    private let lock = NSLock()
    public let fileURL: URL

    public init(customURL: URL? = nil) {
        if let customURL {
            self.fileURL = customURL
        } else {
            let home = FileManager.default.homeDirectoryForCurrentUser
            let dir = home.appendingPathComponent(".config/asus-control", isDirectory: true)
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            self.fileURL = dir.appendingPathComponent("smart-state.json")
        }
    }

    public func load() -> SmartModeRuntimeState {
        lock.lock()
        defer { lock.unlock() }
        guard let data = try? Data(contentsOf: fileURL),
              let decoded = try? JSONDecoder().decode(SmartModeRuntimeState.self, from: data) else {
            return SmartModeRuntimeState()
        }
        return decoded
    }

    public func saveIfMeaningfullyChanged(_ state: SmartModeRuntimeState) {
        lock.lock()
        defer { lock.unlock() }
        if let existingData = try? Data(contentsOf: fileURL),
           let existing = try? JSONDecoder().decode(SmartModeRuntimeState.self, from: existingData) {
            var oldCmp = existing
            var newCmp = state
            oldCmp.updatedAtISO8601 = ""
            newCmp.updatedAtISO8601 = ""
            oldCmp.cpuLoadPercent = (oldCmp.cpuLoadPercent).rounded()
            newCmp.cpuLoadPercent = (newCmp.cpuLoadPercent).rounded()
            if oldCmp == newCmp {
                return
            }
        }
        let dir = fileURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? enc.encode(state) {
            try? data.write(to: fileURL, options: .atomic)
        }
    }
}

/// Pure deterministic policy engine for Windows-like Smart Power/Thermal/GPU regulation.
/// Encapsulates hysteresis, anti-flap boost cooldown, and thermal throttling so it can be unit-tested cleanly.
public final class SmartModePolicyEngine: @unchecked Sendable {
    public static let ultraQuietCPUTemps: [UInt8]  = [48, 56, 64, 68, 72, 76, 81, 86]
    public static let ultraQuietCPUDuties: [UInt8] = [0,  2,  6,  10, 15, 22, 34, 52]
    public static let ultraQuietGPUTemps: [UInt8]  = [46, 54, 62, 66, 70, 75, 80, 85]
    public static let ultraQuietGPUDuties: [UInt8] = [0,  2,  5,  9,  14, 21, 33, 50]

    public static let defaultHeavyAppKeywords: [String] = [
        "steam_osx",
        "crossover",
        "whisky",
        "wine",
        "parallels",
        "prl_client_app",
        "vmware",
        "blender",
        "davinci resolve",
        "final cut pro",
        "cinema 4d",
        "unity",
        "unreal",
        "obs",
        "minecraft",
        "dota2",
        "cs2",
        "cyberpunk",
        "genshin"
    ]

    private var thermalThrottled = false
    private var highLoadConsecutiveCount = 0
    private var boostHoldUntil: Date?

    public let boostHoldSeconds: TimeInterval
    public let requiredHighLoadSamples: Int

    public init(boostHoldSeconds: TimeInterval = 20.0, requiredHighLoadSamples: Int = 2) {
        self.boostHoldSeconds = boostHoldSeconds
        self.requiredHighLoadSamples = requiredHighLoadSamples
    }

    public func reset() {
        thermalThrottled = false
        highLoadConsecutiveCount = 0
        boostHoldUntil = nil
    }

    public static func matchHeavyApp(
        frontmostName: String,
        frontmostBundleID: String,
        runningNamesAndBundles: [(name: String, bundleID: String)],
        customKeywords: [String]
    ) -> String? {
        let allKeywords = (defaultHeavyAppKeywords + customKeywords)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
            .filter { !$0.isEmpty }

        let frontNameLower = frontmostName.lowercased()
        let frontBundleLower = frontmostBundleID.lowercased()
        for kw in allKeywords {
            if frontNameLower.contains(kw) || frontBundleLower.contains(kw) {
                return frontmostName.isEmpty ? kw : frontmostName
            }
        }
        // Also check active Steam/game background runner processes if frontmost is a helper/wine wrapper
        for app in runningNamesAndBundles {
            let n = app.name.lowercased()
            let b = app.bundleID.lowercased()
            // Do not keep permanent boost just because Steam launcher is idle in tray;
            // only non-launcher keywords (or active wine/game processes) trigger from background.
            if n == "steam" || b.contains("com.valvesoftware.steam") {
                continue
            }
            for kw in allKeywords where kw != "steam_osx" {
                if n.contains(kw) || b.contains(kw) {
                    return app.name.isEmpty ? kw : app.name
                }
            }
        }
        return nil
    }

    public func evaluate(sample: SmartModeSample, settings: ASUSControlSettings) -> SmartModeDecision {
        // 1. Thermal Guard hysteresis (always takes priority over sustained boost)
        let highTemp = max(72, settings.smartThermalThrottleTempC)
        let recoverTemp = min(highTemp - 5, max(55, settings.smartThermalRecoverTempC))
        if settings.smartThermalGuardEnabled {
            if sample.cpuTempCelsius >= highTemp {
                thermalThrottled = true
            } else if sample.cpuTempCelsius <= recoverTemp {
                thermalThrottled = false
            }
        } else {
            thermalThrottled = false
        }

        if thermalThrottled {
            highLoadConsecutiveCount = 0
            boostHoldUntil = nil
            let safePL1 = sample.onACPower
                ? max(20, min(settings.smartACQuietPL1Watts, 30))
                : max(18, min(settings.smartBatteryPL1Watts, 22))
            let safePL2 = sample.onACPower ? max(safePL1, 40) : max(safePL1, 28)
            let dropBoost = !sample.onACPower || sample.cpuTempCelsius >= (highTemp + 5)
            let refreshTarget: Int? = {
                switch settings.smartRefreshPolicy {
                case .manual: return nil
                case .ac144Battery60: return sample.onACPower ? 144 : 60
                case .autoAll: return 60
                }
            }()
            return SmartModeDecision(
                tier: .thermalThrottle,
                targetThermalProfile: sample.onACPower ? .balanced : .silent,
                targetPL1Watts: safePL1,
                targetPL2Watts: safePL2,
                targetGPUBoost: !dropBoost && (sample.activeHeavyAppMatch != nil),
                targetLowPowerMode: !sample.onACPower,
                targetRefreshRateHz: refreshTarget,
                targetKeyboardDimOnBattery: !sample.onACPower,
                reason: "CPU 温度 \(sample.cpuTempCelsius)°C（≥\(highTemp)°C 阈值），触发降功降温保护，回落至 ≤\(recoverTemp)°C 恢复"
            )
        }

        // 2. Battery Power -> always Battery Eco
        if !sample.onACPower {
            highLoadConsecutiveCount = 0
            boostHoldUntil = nil
            let pl1 = min(max(settings.smartBatteryPL1Watts, 15), 45)
            let pl2 = min(max(settings.smartBatteryPL2Watts, max(25, pl1)), 60)
            let refreshTarget: Int? = settings.smartRefreshPolicy == .manual ? nil : 60
            return SmartModeDecision(
                tier: .batteryEco,
                targetThermalProfile: .silent,
                targetPL1Watts: pl1,
                targetPL2Watts: pl2,
                targetGPUBoost: false,
                targetLowPowerMode: true,
                targetRefreshRateHz: refreshTarget,
                targetKeyboardDimOnBattery: true,
                targetUseUltraQuietFanCurve: settings.smartQuietFanCurveEnabled,
                reason: "电池供电：启用静音低功耗档（\(pl1)W/\(pl2)W）、关闭 GPU 强制 Boost\(refreshTarget == 60 ? "、60Hz 省电" : "")"
            )
        }

        // 3. AC Power -> distinguish Quiet light-use vs Heavy/Game boost with hysteresis
        let loadThreshold = Double(max(20, min(settings.smartCPUBoostThresholdPercent, 95)))
        if sample.cpuLoadPercent >= loadThreshold {
            highLoadConsecutiveCount += 1
        } else {
            highLoadConsecutiveCount = 0
        }

        let heavyMatch = sample.activeHeavyAppMatch
        let triggeredBoostNow = (heavyMatch != nil) || (highLoadConsecutiveCount >= requiredHighLoadSamples)

        if triggeredBoostNow {
            boostHoldUntil = sample.now.addingTimeInterval(boostHoldSeconds)
        }

        let holdActive = boostHoldUntil.map { sample.now < $0 } ?? false
        if triggeredBoostNow || holdActive {
            let pl1 = min(max(settings.smartACBoostPL1Watts, 25), 90)
            let pl2 = min(max(settings.smartACBoostPL2Watts, max(35, pl1)), 115)
            let refreshTarget: Int? = settings.smartRefreshPolicy == .manual ? nil : 144
            let reason: String
            if let heavyMatch {
                reason = "检测到重载/游戏应用（\(heavyMatch)）：解锁 GPU Boost 与性能功耗墙（\(pl1)W/\(pl2)W）"
            } else if highLoadConsecutiveCount >= requiredHighLoadSamples {
                reason = String(format: "CPU 持续高负载（%.0f%% ≥ %.0f%%）：自动升至加速档（%dW/%dW）", sample.cpuLoadPercent, loadThreshold, pl1, pl2)
            } else {
                reason = "重载冷却保持期：维持性能响应，负载平稳后自动回落静音省电"
            }
            return SmartModeDecision(
                tier: .acBoost,
                targetThermalProfile: .balanced,
                targetPL1Watts: pl1,
                targetPL2Watts: pl2,
                targetGPUBoost: true,
                targetLowPowerMode: false,
                targetRefreshRateHz: refreshTarget,
                targetKeyboardDimOnBattery: false,
                reason: reason
            )
        }

        // 4. AC Quiet / Light Desktop
        let quietPL1 = min(max(settings.smartACQuietPL1Watts, 15), 65)
        let quietPL2 = min(max(settings.smartACQuietPL2Watts, max(25, quietPL1)), 85)
        let quietRefresh: Int? = {
            switch settings.smartRefreshPolicy {
            case .manual: return nil
            case .ac144Battery60: return 144
            case .autoAll: return 60
            }
        }()
        return SmartModeDecision(
            tier: .acQuiet,
            targetThermalProfile: .silent,
            targetPL1Watts: quietPL1,
            targetPL2Watts: quietPL2,
            targetGPUBoost: false,
            targetLowPowerMode: false,
            targetRefreshRateHz: quietRefresh,
            targetKeyboardDimOnBattery: false,
            targetUseUltraQuietFanCurve: settings.smartQuietFanCurveEnabled,
            reason: "插电轻载桌面：启用静音风扇曲线 + 温和功耗墙（\(quietPL1)W/\(quietPL2)W）并关闭 GPU 空载锁频"
        )
    }
}
