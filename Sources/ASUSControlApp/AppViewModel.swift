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

        workerQueue.async { [weak self] in
            let snap = matrix.captureSnapshot()
            let loadedSettings = SettingsStore.shared.load()
            let bSnap = try? bridge.fetchSnapshot()
            let hwVerify = bridge.readLiveHardwareVerification()
            let brt = try? brightnessCtrl.getBrightnessPercent()
            let klog = bridge.readKernelLogProperty() ?? ""

            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.snapshot = snap
                self.settings = loadedSettings
                if let bSnap { self.bridgeSnapshot = bSnap }
                self.hardwareVerification = hwVerify
                if let brt { self.displayBrightnessPercent = brt }
                self.kernelLogText = klog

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
            let _ = try bridge.applyFullThermalProfile(profile)
            return "已切换至「\(profile.zhName)」模式"
        }, onSuccessExtra: { [weak self] loaded in
            self?.editPL1Watts = Double(loaded.cpuPL1SPLWatts)
            self?.editPL2Watts = Double(loaded.cpuPL2SPPTWatts)
        })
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
            try bridge.setCPUPowerLimits(pl1SPLWatts: pl1, pl2SPPTWatts: pl2)
            return "已应用 CPU 功耗上限：PL1 (长时) = \(pl1) W，PL2 (短时) = \(pl2) W"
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
