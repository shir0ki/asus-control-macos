import Foundation
import SwiftUI
import AppKit
import ASUSControlCore

@MainActor
public final class AppViewModel: ObservableObject {
    @Published public var snapshot: DiagnosticSnapshot
    @Published public var bridgeSnapshot: AsusBridgeClient.RawSnapshot?
    @Published public var hardwareVerification: HardwareVerificationReport
    @Published public var settings: ASUSControlSettings
    @Published public var displayBrightnessPercent: Double = 75.0
    @Published public var rgbColorSwiftUI: Color = Color(red: 1.0, green: 0.67, blue: 0.0)
    @Published public var statusBannerMessage: String = "华硕控制台 — 就绪"
    @Published public var statusBannerIsError: Bool = false
    @Published public var kernelLogText: String = ""
    @Published public var smartState: SmartModeRuntimeState = SmartModeRuntimeState()
    @Published public var currentRefreshHz: Int? = nil
    @Published public var supportedRefreshRatesHz: [Int] = []
    @Published public var gpuBoostEnabled: Bool? = nil
    @Published public var gpuBoostFilePresent: Bool = false
    @Published public var privilegeAuthorized: Bool = false
    @Published public var newHeavyAppKeyword: String = ""
    @Published public var resourceSnapshot: SystemResourceSnapshot = SystemResourceSnapshot()
    @Published public var lowPowerModeEnabled: Bool? = nil
    @Published public var lowPowerModeBattery: Bool? = nil
    @Published public var lowPowerModeAC: Bool? = nil
    @Published public var launchAtLoginEnabled: Bool = LoginLaunchAgentManager.isEnabled()
    @Published public var bootProtectInstalled: Bool = BootProtectDaemonManager.isInstalled()

    // Editable 8-point curves in UI
    @Published public var editCPUTemps: [Double] = [50, 56, 62, 66, 70, 74, 78, 82]
    @Published public var editCPUDuties: [Double] = [14, 18, 25, 32, 40, 50, 62, 75]
    @Published public var editGPUTemps: [Double] = [50, 56, 62, 66, 70, 74, 78, 82]
    @Published public var editGPUDuties: [Double] = [10, 15, 22, 30, 38, 48, 60, 72]

    // Editable PPT sliders
    @Published public var editPL1Watts: Double = 45
    @Published public var editPL2Watts: Double = 65

    private let matrix = FX707ZMCapabilityMatrix()
    private let bridge = AsusBridgeClient()
    private let brightnessCtrl = DisplayBrightnessController()
    private let lightingCtrl = TufKeyboardLightingController()
    private let displayRefreshCtrl = DisplayRefreshController()
    private let boostCtrl = NullMothBoostController()
    private let lowPowerCtrl = MacOSLowPowerController()
    private let resourceMonitor = SystemResourceMonitor()
    private let workerQueue = DispatchQueue(label: "org.asuscontrol.app.worker", qos: .userInitiated)
    private var refreshTimer: Timer?
    private var isRefreshing = false
    private var pendingRefresh = false
    private var brightnessDebounceItem: DispatchWorkItem?
    private var rgbDebounceItem: DispatchWorkItem?
    private var ipcDebounceItem: DispatchWorkItem?
    private let ipcRelay = SettingsChangeRelay(ignoreSelf: true)

    public init() {
        let initialSnap = FX707ZMCapabilityMatrix().captureSnapshot()
        let loadedSettings = SettingsStore.shared.load()
        let client = AsusBridgeClient()
        self.snapshot = initialSnap
        self.settings = loadedSettings
        self.bridgeSnapshot = try? client.fetchSnapshot()
        self.hardwareVerification = client.readLiveHardwareVerification()
        self.displayBrightnessPercent = (try? DisplayBrightnessController().getBrightnessPercent()) ?? loadedSettings.lastDisplayBrightnessPercent
        self.rgbColorSwiftUI = Color(
            red: Double(loadedSettings.rgbRed) / 255.0,
            green: Double(loadedSettings.rgbGreen) / 255.0,
            blue: Double(loadedSettings.rgbBlue) / 255.0
        )
        self.editCPUTemps = loadedSettings.customCPUFanTemps.map(Double.init)
        self.editCPUDuties = loadedSettings.customCPUFanDuties.map(Double.init)
        self.editGPUTemps = loadedSettings.customGPUFanTemps.map(Double.init)
        self.editGPUDuties = loadedSettings.customGPUFanDuties.map(Double.init)
        self.editPL1Watts = Double(loadedSettings.cpuPL1SPLWatts)
        self.editPL2Watts = Double(loadedSettings.cpuPL2SPPTWatts)
        self.kernelLogText = client.readKernelLogProperty() ?? ""
        self.smartState = SmartStateStore.shared.load()
        self.currentRefreshHz = DisplayRefreshController().currentRefreshRateHz()
        self.supportedRefreshRatesHz = DisplayRefreshController().supportedRefreshRatesHz()
        let bState = NullMothBoostController().readState()
        self.gpuBoostFilePresent = bState.filePresent
        self.gpuBoostEnabled = bState.enabled
        self.privilegeAuthorized = NullMothBoostController().hasPasswordlessPrivilege()
        self.lowPowerModeEnabled = lowPowerCtrl.isLowPowerModeEnabled()
        let lpmCustom = lowPowerCtrl.readCustomFlags()
        self.lowPowerModeBattery = lpmCustom.battery
        self.lowPowerModeAC = lpmCustom.ac
        self.resourceSnapshot = resourceMonitor.sample(includeTopProcesses: false)
        self.statusBannerMessage = "\(initialSnap.host.systemProduct) — 就绪"

        // Live IPC: coalesce external updates from asusctl / asusctld on main queue.
        ipcRelay.rebind { [weak self] in
            DispatchQueue.main.async {
                guard let self else { return }
                self.ipcDebounceItem?.cancel()
                let item = DispatchWorkItem { [weak self] in
                    self?.refreshTelemetry()
                }
                self.ipcDebounceItem = item
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: item)
            }
        }
        DistributedNotificationCenter.default().addObserver(
            ipcRelay,
            selector: #selector(SettingsChangeRelay.settingsChanged(_:)),
            name: Notification.Name(SettingsStore.settingsChangedNotification),
            object: nil,
            suspensionBehavior: .coalesce
        )

        refreshTelemetry()
        startPolling()
    }

    public func startPolling() {
        refreshTimer?.invalidate()
        refreshTimer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.refreshTelemetry()
            }
        }
    }

    public func refreshTelemetry() {
        if isRefreshing {
            pendingRefresh = true
            return
        }
        isRefreshing = true

        let matrix = self.matrix
        let bridge = self.bridge
        let brightnessCtrl = self.brightnessCtrl
        let displayRefreshCtrl = self.displayRefreshCtrl
        let boostCtrl = self.boostCtrl
        let lowPowerCtrl = self.lowPowerCtrl
        let resourceMonitor = self.resourceMonitor

        workerQueue.async { [weak self] in
            let snap = matrix.captureSnapshot()
            let loadedSettings = SettingsStore.shared.load()
            let bSnap = try? bridge.fetchSnapshot()
            let hwVerify = bridge.readLiveHardwareVerification()
            let brt = try? brightnessCtrl.getBrightnessPercent()
            let klog = bridge.readKernelLogProperty() ?? ""
            let sState = SmartStateStore.shared.load()
            let curHz = displayRefreshCtrl.currentRefreshRateHz()
            let supHz = displayRefreshCtrl.supportedRefreshRatesHz()
            let bState = boostCtrl.readState()
            let privOK = boostCtrl.hasPasswordlessPrivilege()
            let lpmActive = lowPowerCtrl.isLowPowerModeEnabled()
            let lpmCustom = lowPowerCtrl.readCustomFlags()
            let resSnap = resourceMonitor.sample(includeTopProcesses: true)

            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.snapshot = snap
                self.settings = loadedSettings
                if let bSnap { self.bridgeSnapshot = bSnap }
                self.hardwareVerification = hwVerify
                if let brt { self.displayBrightnessPercent = brt }
                self.kernelLogText = klog
                self.smartState = sState
                self.currentRefreshHz = curHz
                if !supHz.isEmpty { self.supportedRefreshRatesHz = supHz }
                self.gpuBoostFilePresent = bState.filePresent
                self.gpuBoostEnabled = bState.enabled
                self.privilegeAuthorized = privOK
                self.lowPowerModeEnabled = lpmActive
                self.lowPowerModeBattery = lpmCustom.battery
                self.lowPowerModeAC = lpmCustom.ac
                self.launchAtLoginEnabled = LoginLaunchAgentManager.isEnabled()
                self.bootProtectInstalled = BootProtectDaemonManager.isInstalled()
                self.resourceSnapshot = resSnap

                self.isRefreshing = false
                if self.pendingRefresh {
                    self.pendingRefresh = false
                    self.refreshTelemetry()
                }
            }
        }
    }

    private func showStatus(_ msg: String, isError: Bool = false) {
        self.statusBannerMessage = msg
        self.statusBannerIsError = isError
    }

    private func runHardwareWrite(
        _ work: @escaping @Sendable () throws -> String,
        onSuccessExtra: (@MainActor @Sendable (ASUSControlSettings) -> Void)? = nil
    ) {
        let bridge = self.bridge
        workerQueue.async { [weak self] in
            do {
                let msg = try work()
                let loaded = SettingsStore.shared.load()
                let bSnap = try? bridge.fetchSnapshot()
                let hwVerify = bridge.readLiveHardwareVerification()
                DispatchQueue.main.async { [weak self] in
                    guard let self else { return }
                    self.settings = loaded
                    if let bSnap { self.bridgeSnapshot = bSnap }
                    self.hardwareVerification = hwVerify
                    onSuccessExtra?(loaded)
                    self.showStatus(msg)
                }
            } catch {
                DispatchQueue.main.async { [weak self] in
                    self?.showStatus(error.localizedDescription, isError: true)
                }
            }
        }
    }

    // MARK: - Actions

    public func setChargeLimit(_ limit: Int) {
        let bridge = self.bridge
        runHardwareWrite {
            let raw = try bridge.setChargeLimit(limit)
            return String(format: "已将电池充电上限设为 %d%%（DEVS 0x00120057 = 0x%X）", limit, raw)
        }
    }

    public func setThermalProfile(_ profile: ThermalProfile) {
        let bridge = self.bridge
        runHardwareWrite({
            SettingsStore.shared.update { $0.smartModeEnabled = false }
            let _ = try bridge.applyFullThermalProfile(profile)
            return "已切换至手动「\(profile.zhName)」模式（智能模式已暂停）"
        }, onSuccessExtra: { [weak self] loaded in
            self?.editPL1Watts = Double(loaded.cpuPL1SPLWatts)
            self?.editPL2Watts = Double(loaded.cpuPL2SPPTWatts)
        })
    }

    // MARK: - Smart Mode Actions

    public func toggleSmartMode(_ enabled: Bool) {
        self.settings = SettingsStore.shared.update {
            $0.smartModeEnabled = enabled
        }
        showStatus(enabled ? "已开启智能自动调节（由后台守护按电源/温度/负载实时调度）" : "已关闭智能自动调节，切回手动模式")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
            self?.refreshTelemetry()
        }
    }

    public func setSmartRefreshPolicy(_ policy: SmartRefreshPolicy) {
        self.settings = SettingsStore.shared.update {
            $0.smartRefreshPolicy = policy
        }
        showStatus("屏幕智能刷新率策略已更新：\(policy.zhName)")
    }

    public func setSmartControlFlags(
        gpuBoost: Bool? = nil,
        lowPowerMode: Bool? = nil,
        kbdBattery: Bool? = nil,
        kbdLocked: Bool? = nil,
        thermalGuard: Bool? = nil,
        quietFanCurve: Bool? = nil,
        menuBarMetrics: Bool? = nil
    ) {
        self.settings = SettingsStore.shared.update {
            if let gpuBoost { $0.smartControlGPUBoost = gpuBoost }
            if let lowPowerMode { $0.smartControlLowPowerMode = lowPowerMode }
            if let kbdBattery { $0.smartControlKeyboardOnBattery = kbdBattery }
            if let kbdLocked { $0.smartTurnOffKeyboardWhenLocked = kbdLocked }
            if let thermalGuard { $0.smartThermalGuardEnabled = thermalGuard }
            if let quietFanCurve { $0.smartQuietFanCurveEnabled = quietFanCurve }
            if let menuBarMetrics { $0.menuBarShowResourceMetrics = menuBarMetrics }
        }
    }

    public func updateSmartPowerBudgets(
        batteryPL1: Int? = nil,
        batteryPL2: Int? = nil,
        acQuietPL1: Int? = nil,
        acQuietPL2: Int? = nil,
        acBoostPL1: Int? = nil,
        acBoostPL2: Int? = nil,
        throttleTempC: Int? = nil,
        cpuThresholdPct: Int? = nil
    ) {
        self.settings = SettingsStore.shared.update {
            if let batteryPL1 { $0.smartBatteryPL1Watts = min(max(batteryPL1, 15), 45) }
            if let batteryPL2 { $0.smartBatteryPL2Watts = min(max(batteryPL2, max(25, $0.smartBatteryPL1Watts)), 60) }
            if let acQuietPL1 { $0.smartACQuietPL1Watts = min(max(acQuietPL1, 15), 65) }
            if let acQuietPL2 { $0.smartACQuietPL2Watts = min(max(acQuietPL2, max(25, $0.smartACQuietPL1Watts)), 85) }
            if let acBoostPL1 { $0.smartACBoostPL1Watts = min(max(acBoostPL1, 25), 90) }
            if let acBoostPL2 { $0.smartACBoostPL2Watts = min(max(acBoostPL2, max(35, $0.smartACBoostPL1Watts)), 115) }
            if let throttleTempC {
                $0.smartThermalThrottleTempC = min(max(throttleTempC, 72), 95)
                $0.smartThermalRecoverTempC = max(55, $0.smartThermalThrottleTempC - 12)
            }
            if let cpuThresholdPct { $0.smartCPUBoostThresholdPercent = min(max(cpuThresholdPct, 20), 95) }
        }
        showStatus("已保存智能调度功耗与温控阈值")
    }

    public func addHeavyAppKeyword() {
        let trimmed = newHeavyAppKeyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        self.settings = SettingsStore.shared.update {
            if !$0.smartCustomHeavyApps.contains(where: { $0.caseInsensitiveCompare(trimmed) == .orderedSame }) {
                $0.smartCustomHeavyApps.append(trimmed)
            }
        }
        self.newHeavyAppKeyword = ""
        showStatus("已添加重载触发应用关键字：\(trimmed)")
    }

    public func removeHeavyAppKeyword(_ keyword: String) {
        self.settings = SettingsStore.shared.update {
            $0.smartCustomHeavyApps.removeAll { $0 == keyword }
        }
    }

    public func authorizeSmartPrivileges() {
        do {
            try SmartPrivilegeHelper.installViaAdminPrompt()
            self.privilegeAuthorized = boostCtrl.hasPasswordlessPrivilege()
            // Nudge daemon to apply GPU boost & low power mode immediately
            SettingsStore.shared.update { $0.smartModeEnabled = true }
            showStatus("已授权智能联动（GPU Boost 与系统低电量模式免密自动切换已就绪）")
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
                self?.refreshTelemetry()
            }
        } catch {
            showStatus("授权未完成：\(error.localizedDescription)", isError: true)
        }
    }

    public func switchDisplayRefreshRate(_ hz: Int) {
        let ctrl = self.displayRefreshCtrl
        workerQueue.async { [weak self] in
            let ok = ctrl.setRefreshRate(targetHz: hz)
            let nowHz = ctrl.currentRefreshRateHz()
            DispatchQueue.main.async { [weak self] in
                self?.currentRefreshHz = nowHz
                if ok {
                    self?.showStatus("已切换屏幕刷新率至 \(hz) Hz")
                } else {
                    self?.showStatus("未能切换至 \(hz) Hz", isError: true)
                }
            }
        }
    }

    public func toggleMacOSLowPowerMode(_ enable: Bool) {
        if !enable {
            self.settings = SettingsStore.shared.update {
                $0.smartControlLowPowerMode = false
            }
        }
        let ctrl = self.lowPowerCtrl
        workerQueue.async { [weak self] in
            let ok = ctrl.setLowPowerMode(enable, force: true)
            let active = ctrl.isLowPowerModeEnabled()
            let custom = ctrl.readCustomFlags()
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.lowPowerModeEnabled = active
                self.lowPowerModeBattery = custom.battery
                self.lowPowerModeAC = custom.ac
                if ok {
                    self.showStatus(enable ? "已开启 macOS 低功耗模式（插电与电池）" : "已彻底关闭 macOS 低功耗模式（并暂停自动开启低功耗）")
                } else {
                    self.showStatus("切换系统低功耗模式失败，请先点击「一键授权」", isError: true)
                }
            }
        }
    }

    public func toggleLaunchAtLogin(_ enabled: Bool) {
        do {
            try LoginLaunchAgentManager.setEnabled(enabled)
            self.launchAtLoginEnabled = LoginLaunchAgentManager.isEnabled()
            showStatus(enabled ? "已开启控制台开机自启动（登录后将静默驻留顶部菜单栏）" : "已关闭控制台开机自启动")
        } catch {
            showStatus("设置开机自启动失败：\(error.localizedDescription)", isError: true)
        }
    }

    public func installBootProtectDaemon() {
        do {
            try BootProtectDaemonManager.installViaAdminPrompt()
            self.bootProtectInstalled = BootProtectDaemonManager.isInstalled()
            showStatus("已安装系统级登录前保护（重启进入 macOS 登录界面即自动锁电 80% 并熄灭键盘灯）")
        } catch {
            showStatus("安装登录前保护失败：\(error.localizedDescription)", isError: true)
        }
    }

    public func removeBootProtectDaemon() {
        do {
            try BootProtectDaemonManager.removeViaAdminPrompt()
            self.bootProtectInstalled = BootProtectDaemonManager.isInstalled()
            showStatus("已卸载系统级登录前保护（LaunchDaemon 已移除）")
        } catch {
            showStatus("卸载登录前保护失败：\(error.localizedDescription)", isError: true)
        }
    }

    public func toggleAutoSwitchProfile(_ enabled: Bool) {
        self.settings = SettingsStore.shared.update {
            $0.autoSwitchProfileOnPowerChange = enabled
        }
        showStatus("电源/电池插拔自动切换性能模式：\(enabled ? "已开启" : "已关闭")")
    }

    public func setACPreferredProfile(_ profile: ThermalProfile) {
        self.settings = SettingsStore.shared.update {
            $0.acPreferredProfile = profile
        }
    }

    public func setBatteryPreferredProfile(_ profile: ThermalProfile) {
        let safe = profile == .turbo ? .balanced : profile
        self.settings = SettingsStore.shared.update {
            $0.batteryPreferredProfile = safe
        }
    }

    public func toggleRestoreOnWake(_ enabled: Bool) {
        self.settings = SettingsStore.shared.update {
            $0.restoreOnWake = enabled
        }
        showStatus("睡眠唤醒后自动恢复设置：\(enabled ? "已开启" : "已关闭")")
    }

    public func loadFirmwareFanPreset(profileIndex: Int) {
        let bridge = self.bridge
        let presetName = profileIndex == 0 ? "平衡" : (profileIndex == 1 ? "静音" : "增强")
        workerQueue.async { [weak self] in
            guard let cpuCurve = try? bridge.readFanCurve(fanIndex: 0, profileIndex: profileIndex),
                  let gpuCurve = try? bridge.readFanCurve(fanIndex: 1, profileIndex: profileIndex) else {
                return
            }
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.editCPUTemps = cpuCurve.temperaturesCelsius.map(Double.init)
                self.editCPUDuties = cpuCurve.dutyPercentEstimated.map { Double(max($0, 10)) }
                if self.editCPUDuties.count == 8 && self.editCPUDuties[7] < 40 {
                    self.editCPUDuties[7] = 45
                }
                self.editGPUTemps = gpuCurve.temperaturesCelsius.map(Double.init)
                self.editGPUDuties = gpuCurve.dutyPercentEstimated.map { Double(max($0, 10)) }
                if self.editGPUDuties.count == 8 && self.editGPUDuties[7] < 40 {
                    self.editGPUDuties[7] = 45
                }
                self.showStatus("已载入固件「\(presetName)」8 段风扇曲线到编辑器")
            }
        }
    }

    public func applyCustomFanCurves() {
        let cpuT = editCPUTemps.map { UInt8(clamping: Int($0.rounded())) }
        let cpuD = editCPUDuties.map { UInt8(clamping: Int($0.rounded())) }
        let gpuT = editGPUTemps.map { UInt8(clamping: Int($0.rounded())) }
        let gpuD = editGPUDuties.map { UInt8(clamping: Int($0.rounded())) }
        let bridge = self.bridge
        runHardwareWrite {
            try bridge.writeCustomFanCurve(fanIndex: 0, temperatures: cpuT, dutiesPercent: cpuD)
            try bridge.writeCustomFanCurve(fanIndex: 1, temperatures: gpuT, dutiesPercent: gpuD)
            return "已将自定义 8 段 CPU/GPU 风扇曲线写入 EC（0x00110024 / 0x00110025）"
        }
    }

    public func resetFanCurvesToAuto() {
        let bridge = self.bridge
        runHardwareWrite {
            try bridge.resetFanCurveToAuto(fanIndex: 0)
            try bridge.resetFanCurveToAuto(fanIndex: 1)
            return "已恢复 CPU/GPU 风扇为固件自动曲线（EC0.FMAE = 0）"
        }
    }

    public func applyCPUPowerLimits() {
        let pl1 = Int(editPL1Watts.rounded())
        let pl2 = Int(editPL2Watts.rounded())
        let bridge = self.bridge
        runHardwareWrite {
            SettingsStore.shared.update { $0.smartModeEnabled = false }
            try bridge.setCPUPowerLimits(pl1SPLWatts: pl1, pl2SPPTWatts: pl2)
            return "已应用手动 CPU 功耗上限：PL1 = \(pl1) W，PL2 = \(pl2) W（智能模式已暂停）"
        }
    }

    public func resetCPUPowerLimits() {
        let bridge = self.bridge
        let currentProfile = settings.thermalProfile
        self.editPL1Watts = 45
        self.editPL2Watts = 65
        runHardwareWrite {
            SettingsStore.shared.update {
                $0.customPPTEnabled = false
                $0.cpuPL1SPLWatts = 45
                $0.cpuPL2SPPTWatts = 65
            }
            _ = try? bridge.setThermalProfile(currentProfile)
            return "已恢复当前模式（\(currentProfile.zhName)）默认功耗限制"
        }
    }

    public func setDisplayBrightness(_ pct: Double) {
        self.displayBrightnessPercent = pct
        brightnessDebounceItem?.cancel()
        let brightnessCtrl = self.brightnessCtrl
        let item = DispatchWorkItem { [weak self] in
            self?.workerQueue.async {
                do {
                    let actual = try brightnessCtrl.setBrightnessPercent(pct)
                    DispatchQueue.main.async {
                        self?.displayBrightnessPercent = actual
                    }
                } catch {
                    DispatchQueue.main.async {
                        self?.showStatus(error.localizedDescription, isError: true)
                    }
                }
            }
        }
        brightnessDebounceItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08, execute: item)
    }

    public func stepDisplayBrightness(up: Bool) {
        let brightnessCtrl = self.brightnessCtrl
        workerQueue.async { [weak self] in
            do {
                let actual = up ? try brightnessCtrl.stepUp() : try brightnessCtrl.stepDown()
                DispatchQueue.main.async { [weak self] in
                    self?.displayBrightnessPercent = actual
                    self?.showStatus(String(format: "内屏亮度：%.1f%%", actual))
                }
            } catch {
                DispatchQueue.main.async { [weak self] in
                    self?.showStatus(error.localizedDescription, isError: true)
                }
            }
        }
    }

    public func applyRGBSettings(
        mode: TufRGBMode? = nil,
        red: UInt8? = nil,
        green: UInt8? = nil,
        blue: UInt8? = nil,
        speed: TufRGBSpeed? = nil,
        brightness: KeyboardBrightnessLevel? = nil
    ) {
        let lightingCtrl = self.lightingCtrl
        runHardwareWrite({
            let _ = try lightingCtrl.applyLighting(
                mode: mode,
                red: red,
                green: green,
                blue: blue,
                speed: speed,
                brightness: brightness
            )
            let s = SettingsStore.shared.load()
            let hex = TufKeyboardLightingController.formatHexColor(red: s.rgbRed, green: s.rgbGreen, blue: s.rgbBlue)
            return "已应用键盘灯效：\(s.rgbMode.zhName)（\(hex)，\(s.rgbSpeed.zhName)）• 背光：\(s.keyboardBrightness.zhName)"
        }, onSuccessExtra: { [weak self] loaded in
            self?.rgbColorSwiftUI = Color(
                red: Double(loaded.rgbRed) / 255.0,
                green: Double(loaded.rgbGreen) / 255.0,
                blue: Double(loaded.rgbBlue) / 255.0
            )
        })
    }

    public func updateRGBFromColorPicker(_ newColor: Color) {
        self.rgbColorSwiftUI = newColor
        guard let cgColor = newColor.cgColor,
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let converted = cgColor.converted(to: space, intent: .defaultIntent, options: nil),
              let comps = converted.components, comps.count >= 3 else {
            return
        }
        let r = UInt8(clamping: Int((comps[0] * 255.0).rounded()))
        let g = UInt8(clamping: Int((comps[1] * 255.0).rounded()))
        let b = UInt8(clamping: Int((comps[2] * 255.0).rounded()))

        // Debounce ColorPicker drags so continuous dragging doesn't flood ACPI WMI
        rgbDebounceItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            self?.applyRGBSettings(red: r, green: g, blue: b)
        }
        rgbDebounceItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: item)
    }

    public func stageKextV3UpdateInTerminal() {
        let defaultCmd = "curl -fsSL https://raw.githubusercontent.com/ixboss/asus-control-macos/main/scripts/stage-kext-update.sh | sudo bash"
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(defaultCmd, forType: .string)
        showStatus("已复制驱动更新命令到剪贴板")
    }
}
