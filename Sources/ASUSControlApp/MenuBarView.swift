import SwiftUI
import AppKit
import ASUSControlCore

public struct MenuBarView: View {
    @ObservedObject var viewModel: AppViewModel
    @Environment(\.openWindow) private var openWindow

    public init(viewModel: AppViewModel) {
        self.viewModel = viewModel
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            // Header Bar
            HStack(alignment: .center, spacing: 10) {
                Image(systemName: "laptopcomputer.and.iphone")
                    .font(.title2)
                    .foregroundStyle(.orange)
                VStack(alignment: .leading, spacing: 2) {
                    Text(viewModel.snapshot.host.systemProduct)
                        .font(.headline)
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Text("\(viewModel.snapshot.host.boardProduct) • \(viewModel.snapshot.host.biosVersion)")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                HStack(spacing: 5) {
                    Circle()
                        .fill(viewModel.snapshot.battery.externalConnected ? Color.green : Color.orange)
                        .frame(width: 7, height: 7)
                    Text(viewModel.snapshot.battery.externalConnected ? "外接电源" : "电池供电")
                        .font(.caption.bold())
                        .foregroundStyle(viewModel.snapshot.battery.externalConnected ? Color.green : Color.orange)
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(Color(nsColor: .controlBackgroundColor))
                .clipShape(Capsule())
                .overlay(Capsule().stroke(Color.secondary.opacity(0.2), lineWidth: 1))
            }

            Divider()

            // Live Telemetry Cards
            HStack(spacing: 6) {
                telemetryCard(
                    icon: "thermometer.high",
                    title: "温度/功耗",
                    value: "\(viewModel.hardwareVerification.cpuTempCelsius)°C",
                    sub: "PL1: \(viewModel.hardwareVerification.verifiedPL1Watts)W",
                    color: viewModel.hardwareVerification.cpuTempCelsius >= 80 ? .red : .orange
                )
                telemetryCard(
                    icon: "fanblades.fill",
                    title: "风扇转速",
                    value: "\(viewModel.hardwareVerification.cpuFanRPM)",
                    sub: "GPU: \(viewModel.hardwareVerification.gpuFanRPM)",
                    color: .cyan
                )
                let bat = viewModel.snapshot.battery
                let limitReached = bat.isChargeLimitReached(limitPercent: viewModel.hardwareVerification.verifiedChargeLimit)
                let powerVal: String = {
                    if !bat.externalConnected {
                        return String(format: "%.1fW", bat.powerWatts)
                    } else if bat.isCharging && bat.powerWatts >= 0.5 {
                        return String(format: "+%.1fW", bat.powerWatts)
                    }
                    return "0.0W"
                }()
                let powerSub = !bat.externalConnected
                    ? "整机放电"
                    : (bat.isCharging ? "电池充电" : (limitReached ? "已达上限停充" : (bat.adapterWatts.map { "直供 \($0)W" } ?? "电源直供")))
                telemetryCard(
                    icon: "bolt.fill",
                    title: "实时功率",
                    value: powerVal,
                    sub: powerSub,
                    color: !bat.externalConnected ? .yellow : (bat.isCharging ? .green : .secondary)
                )
                telemetryCard(
                    icon: limitReached ? "battery.100percent.bolt" : "battery.100.bolt",
                    title: "电量",
                    value: String(format: "%.0f%%", bat.chargePercent),
                    sub: limitReached ? "已充饱·限\(viewModel.hardwareVerification.verifiedChargeLimit)%" : "限\(viewModel.hardwareVerification.verifiedChargeLimit)%",
                    color: .green
                )
            }

            // Compact Resource Utilization Strip (CPU / RTX 4060 / RAM / Network)
            HStack(spacing: 6) {
                let res = viewModel.resourceSnapshot
                resourceMiniCard(
                    title: "CPU",
                    value: String(format: "%.0f%%", res.cpu.totalPercent),
                    progress: res.cpu.totalPercent / 100.0,
                    color: res.cpu.totalPercent >= 70 ? .red : .orange
                )
                resourceMiniCard(
                    title: "4060",
                    value: res.gpu.coreUtilizationPercent.map { "\($0)%\(res.gpu.temperatureCelsius.map { "·\($0)°" } ?? "")" } ?? "--",
                    progress: Double(res.gpu.coreUtilizationPercent ?? 0) / 100.0,
                    color: .purple
                )
                resourceMiniCard(
                    title: "内存",
                    value: String(format: "%.1f/%.0fG", res.memory.usedGB, res.memory.totalGB),
                    progress: res.memory.usedPercent / 100.0,
                    color: res.memory.usedPercent >= 85 ? .red : .cyan
                )
                resourceMiniCard(
                    title: "网速↓",
                    value: formatRateCompact(res.network.rxBytesPerSec),
                    progress: min(1.0, res.network.rxBytesPerSec / 10_485_760.0),
                    color: .green
                )
            }

            // Thermal Profile Selector + Smart Mode Toggle
            VStack(alignment: .leading, spacing: 7) {
                HStack {
                    Text("性能与温控模式")
                        .font(.caption.bold())
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text(viewModel.settings.smartModeEnabled
                         ? "智能: \(viewModel.smartState.activeTier.zhName)"
                         : "手动: \(viewModel.hardwareVerification.verifiedProfile.zhShortName)")
                        .font(.caption2.monospaced())
                        .foregroundStyle(viewModel.settings.smartModeEnabled ? .cyan : .orange)
                }
                HStack(spacing: 6) {
                    let isSmart = viewModel.settings.smartModeEnabled
                    Button {
                        viewModel.toggleSmartMode(!isSmart)
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "sparkles")
                                .font(.caption2.bold())
                            Text("智能")
                                .font(.caption.bold())
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 7)
                        .background(isSmart ? Color.cyan : Color(nsColor: .controlBackgroundColor))
                        .foregroundStyle(isSmart ? Color.black : Color.primary)
                        .clipShape(RoundedRectangle(cornerRadius: 7))
                        .overlay(
                            RoundedRectangle(cornerRadius: 7)
                                .stroke(isSmart ? Color.cyan : Color.secondary.opacity(0.25), lineWidth: 1)
                        )
                    }
                    .buttonStyle(.plain)

                    ForEach(ThermalProfile.allCases) { profile in
                        let isSelected = !viewModel.settings.smartModeEnabled && viewModel.settings.thermalProfile == profile
                        let disabled = (profile == .turbo && !viewModel.snapshot.battery.externalConnected)
                        Button {
                            viewModel.setThermalProfile(profile)
                        } label: {
                            HStack(spacing: 3) {
                                if isSelected {
                                    Image(systemName: "checkmark")
                                        .font(.caption2.bold())
                                }
                                Text(profile.zhShortName)
                                    .font(.caption.bold())
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 7)
                            .background(isSelected ? Color.orange : Color(nsColor: .controlBackgroundColor))
                            .foregroundStyle(isSelected ? Color.black : (disabled ? Color.secondary.opacity(0.5) : Color.primary))
                            .clipShape(RoundedRectangle(cornerRadius: 7))
                            .overlay(
                                RoundedRectangle(cornerRadius: 7)
                                    .stroke(isSelected ? Color.orange : Color.secondary.opacity(0.25), lineWidth: 1)
                            )
                        }
                        .buttonStyle(.plain)
                        .disabled(disabled)
                    }
                }

                // Compact live status strip for GPU Boost, Refresh Rate & Low Power Mode
                HStack(spacing: 6) {
                    let boostStr = viewModel.gpuBoostFilePresent
                        ? (viewModel.gpuBoostEnabled == true ? "GPU Boost:开" : (viewModel.gpuBoostEnabled == false ? "GPU:省电" : "GPU:?"))
                        : "GPU:无"
                    Text(boostStr)
                        .font(.caption2)
                        .foregroundStyle(viewModel.gpuBoostEnabled == true ? .orange : .green)
                    Text("•")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Text("\(viewModel.currentRefreshHz.map { "\($0)Hz" } ?? "?")")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Spacer()
                    let anyLPM = (viewModel.lowPowerModeEnabled == true) || (viewModel.lowPowerModeBattery == true) || (viewModel.lowPowerModeAC == true)
                    if anyLPM {
                        Button("关闭低功耗") {
                            viewModel.toggleMacOSLowPowerMode(false)
                        }
                        .font(.caption2.bold())
                        .buttonStyle(.borderedProminent)
                        .controlSize(.mini)
                        .tint(.yellow)
                        .foregroundStyle(.black)
                    } else {
                        Text("低功耗:关")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    if viewModel.settings.smartModeEnabled && !viewModel.privilegeAuthorized && viewModel.gpuBoostFilePresent {
                        Button("授权") {
                            viewModel.authorizeSmartPrivileges()
                        }
                        .font(.caption2.bold())
                        .buttonStyle(.borderedProminent)
                        .controlSize(.mini)
                        .tint(.cyan)
                    }
                }
            }

            // Battery Charge Limit Selector
            VStack(alignment: .leading, spacing: 7) {
                HStack {
                    Text("电池充电上限")
                        .font(.caption.bold())
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text("当前上限: \(viewModel.hardwareVerification.verifiedChargeLimit)%")
                        .font(.caption2.monospaced())
                        .foregroundStyle(.green)
                }
                HStack(spacing: 8) {
                    ForEach([60, 80, 100], id: \.self) { limit in
                        let isSelected = viewModel.settings.batteryChargeLimitPercent == limit
                        Button {
                            viewModel.setChargeLimit(limit)
                        } label: {
                            HStack(spacing: 4) {
                                if isSelected {
                                    Image(systemName: "checkmark")
                                        .font(.caption2.bold())
                                }
                                Text("\(limit)%")
                                    .font(.caption.bold().monospacedDigit())
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 6)
                            .background(isSelected ? Color.green : Color(nsColor: .controlBackgroundColor))
                            .foregroundStyle(isSelected ? Color.black : Color.primary)
                            .clipShape(RoundedRectangle(cornerRadius: 7))
                            .overlay(
                                RoundedRectangle(cornerRadius: 7)
                                    .stroke(isSelected ? Color.green : Color.secondary.opacity(0.25), lineWidth: 1)
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            // Display Brightness Slider
            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Image(systemName: "sun.max.fill")
                        .foregroundStyle(.yellow)
                        .font(.caption)
                    Text("屏幕亮度")
                        .font(.caption.bold())
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text(String(format: "%.0f%%", viewModel.displayBrightnessPercent))
                        .font(.caption.bold().monospacedDigit())
                        .foregroundStyle(.primary)
                }
                HStack(spacing: 8) {
                    Button {
                        viewModel.stepDisplayBrightness(up: false)
                    } label: {
                        Image(systemName: "minus")
                            .font(.caption2.bold())
                            .frame(width: 22, height: 20)
                            .background(Color(nsColor: .controlBackgroundColor))
                            .clipShape(RoundedRectangle(cornerRadius: 4))
                            .overlay(RoundedRectangle(cornerRadius: 4).stroke(Color.secondary.opacity(0.25), lineWidth: 1))
                    }
                    .buttonStyle(.plain)

                    Slider(
                        value: Binding(
                            get: { viewModel.displayBrightnessPercent },
                            set: { viewModel.setDisplayBrightness($0) }
                        ),
                        in: 0...100
                    )
                    .tint(.orange)

                    Button {
                        viewModel.stepDisplayBrightness(up: true)
                    } label: {
                        Image(systemName: "plus")
                            .font(.caption2.bold())
                            .frame(width: 22, height: 20)
                            .background(Color(nsColor: .controlBackgroundColor))
                            .clipShape(RoundedRectangle(cornerRadius: 4))
                            .overlay(RoundedRectangle(cornerRadius: 4).stroke(Color.secondary.opacity(0.25), lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                }
            }

            // Keyboard Backlight Brightness & RGB Quick Row
            VStack(alignment: .leading, spacing: 7) {
                HStack {
                    Image(systemName: "keyboard")
                        .foregroundStyle(.orange)
                        .font(.caption)
                    Text("键盘背光与灯效")
                        .font(.caption.bold())
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text(viewModel.settings.rgbMode.zhName)
                        .font(.caption2.bold())
                        .foregroundStyle(.orange)
                }

                // Brightness Level (Off, 1, 2, 3)
                HStack(spacing: 6) {
                    ForEach(KeyboardBrightnessLevel.allCases) { lvl in
                        let isSel = viewModel.settings.keyboardBrightness == lvl
                        Button {
                            viewModel.applyRGBSettings(brightness: lvl)
                        } label: {
                            Text(lvl == .off ? "关闭" : "\(lvl.rawValue) 档")
                                .font(.caption2.bold())
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 5)
                                .background(isSel ? Color.orange : Color(nsColor: .controlBackgroundColor))
                                .foregroundStyle(isSel ? Color.black : Color.primary)
                                .clipShape(RoundedRectangle(cornerRadius: 6))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 6)
                                        .stroke(isSel ? Color.orange : Color.secondary.opacity(0.25), lineWidth: 1)
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }

                // Quick RGB Effect Mode Switcher
                HStack(spacing: 6) {
                    ForEach(TufRGBMode.allCases) { mode in
                        let isSel = viewModel.settings.rgbMode == mode
                        Button {
                            viewModel.applyRGBSettings(mode: mode)
                        } label: {
                            Text(mode.zhName)
                                .font(.caption2.bold())
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 4)
                                .background(isSel ? Color.cyan : Color(nsColor: .controlBackgroundColor))
                                .foregroundStyle(isSel ? Color.black : Color.primary)
                                .clipShape(RoundedRectangle(cornerRadius: 6))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 6)
                                        .stroke(isSel ? Color.cyan : Color.secondary.opacity(0.25), lineWidth: 1)
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            Divider()

            // Footer Actions
            HStack(spacing: 10) {
                Button {
                    NSApp.setActivationPolicy(.regular)
                    NSApp.activate(ignoringOtherApps: true)
                    openWindow(id: "dashboard")
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "gauge.with.dots.needle.67percent")
                        Text("打开完整控制台")
                    }
                    .font(.caption.bold())
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 7)
                    .background(Color.orange)
                    .foregroundStyle(Color.black)
                    .clipShape(RoundedRectangle(cornerRadius: 7))
                }
                .buttonStyle(.plain)

                Button {
                    NSApplication.shared.terminate(nil)
                } label: {
                    Text("退出")
                        .font(.caption.bold())
                        .padding(.horizontal, 14)
                        .padding(.vertical, 7)
                        .background(Color(nsColor: .controlBackgroundColor))
                        .foregroundStyle(Color.primary)
                        .clipShape(RoundedRectangle(cornerRadius: 7))
                        .overlay(RoundedRectangle(cornerRadius: 7).stroke(Color.secondary.opacity(0.25), lineWidth: 1))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(16)
        .frame(width: 380)
    }

    private func telemetryCard(icon: String, title: String, value: String, sub: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.caption2)
                    .foregroundStyle(color)
                Text(title)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Text(value)
                .font(.system(size: 14, weight: .bold, design: .monospaced))
                .foregroundStyle(.primary)
            Text(sub)
                .font(.system(size: 9, weight: .regular, design: .monospaced))
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(8)
        .background(Color(nsColor: .controlBackgroundColor))
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(Color.secondary.opacity(0.18), lineWidth: 1)
        )
    }

    private func resourceMiniCard(title: String, value: String, progress: Double, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.secondary)
            Text(value)
                .font(.system(size: 11, weight: .bold, design: .monospaced))
                .foregroundStyle(.primary)
                .lineLimit(1)
            ProgressView(value: min(1.0, max(0.0, progress)))
                .progressViewStyle(.linear)
                .tint(color)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(6)
        .background(Color(nsColor: .controlBackgroundColor))
        .clipShape(RoundedRectangle(cornerRadius: 7))
        .overlay(RoundedRectangle(cornerRadius: 7).stroke(Color.secondary.opacity(0.18), lineWidth: 1))
    }

    private func formatRateCompact(_ bytesPerSec: Double) -> String {
        if bytesPerSec >= 1_048_576 {
            return String(format: "%.1fM/s", bytesPerSec / 1_048_576)
        } else if bytesPerSec >= 1024 {
            return String(format: "%.0fK/s", bytesPerSec / 1024)
        }
        return "0K/s"
    }
}
