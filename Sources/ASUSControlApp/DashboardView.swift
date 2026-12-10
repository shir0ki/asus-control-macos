import SwiftUI
import ASUSControlCore

public enum DashboardSection: String, CaseIterable, Identifiable {
    case overview = "概览与遥测"
    case performance = "性能与功耗限制"
    case fanCurves = "8 段风扇曲线"
    case battery = "电池健康管理"
    case displayAndRGB = "屏幕与键盘灯效"
    case diagnostics = "硬件诊断与能力矩阵"

    public var id: String { rawValue }

    public var iconName: String {
        switch self {
        case .overview: return "gauge.with.dots.needle.67percent"
        case .performance: return "bolt.shield.fill"
        case .fanCurves: return "fanblades.fill"
        case .battery: return "battery.100.bolt"
        case .displayAndRGB: return "keyboard.fill"
        case .diagnostics: return "checkmark.seal.fill"
        }
    }
}

public struct DashboardView: View {
    @ObservedObject var viewModel: AppViewModel
    @State private var selectedSection: DashboardSection = .overview

    public init(viewModel: AppViewModel) {
        self.viewModel = viewModel
    }

    public var body: some View {
        NavigationSplitView {
            List(DashboardSection.allCases, selection: $selectedSection) { section in
                NavigationLink(value: section) {
                    Label(section.rawValue, systemImage: section.iconName)
                        .font(.body)
                        .padding(.vertical, 4)
                }
            }
            .listStyle(.sidebar)
            .navigationSplitViewColumnWidth(min: 220, ideal: 240, max: 280)
            .safeAreaInset(edge: .bottom) {
                VStack(alignment: .leading, spacing: 4) {
                    Divider()
                    HStack(spacing: 6) {
                        Circle()
                            .fill(viewModel.hardwareVerification.kextLoaded ? Color.green : Color.red)
                            .frame(width: 8, height: 8)
                        Text(viewModel.hardwareVerification.kextLoaded ? "AsusBridge 已连接 (ABI v2)" : "AsusBridge 未连接")
                            .font(.caption.bold())
                    }
                    Text("当前机型: \(viewModel.snapshot.host.boardProduct)")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                .padding(14)
            }
        } detail: {
            VStack(spacing: 0) {
                // Top Header Bar
                HStack(alignment: .center) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(selectedSection.rawValue)
                            .font(.title2.bold())
                        Text(viewModel.statusBannerMessage)
                            .font(.caption)
                            .foregroundStyle(viewModel.statusBannerIsError ? .red : .secondary)
                            .lineLimit(1)
                    }
                    Spacer()
                    Button {
                        viewModel.refreshTelemetry()
                    } label: {
                        Label("刷新", systemImage: "arrow.clockwise")
                            .font(.caption.bold())
                    }
                    .buttonStyle(.bordered)
                }
                .padding(.horizontal, 24)
                .padding(.vertical, 14)
                .background(Color(nsColor: .windowBackgroundColor))

                Divider()

                ScrollView {
                    VStack(alignment: .leading, spacing: 22) {
                        switch selectedSection {
                        case .overview:
                            overviewSection
                        case .performance:
                            performanceSection
                        case .fanCurves:
                            fanCurvesSection
                        case .battery:
                            batterySection
                        case .displayAndRGB:
                            displayAndRGBSection
                        case .diagnostics:
                            diagnosticsSection
                        }
                    }
                    .padding(24)
                }
            }
        }
        .frame(minWidth: 960, minHeight: 660)
    }

    // MARK: - 1. Overview Section

    private var overviewSection: some View {
        VStack(alignment: .leading, spacing: 20) {
            // Metrics Row
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 16) {
                metricCard(
                    title: "CPU 封装温度",
                    value: "\(viewModel.hardwareVerification.cpuTempCelsius) °C",
                    subtitle: "EC0.CTMP (0x00120094)",
                    icon: "thermometer.high",
                    accent: viewModel.hardwareVerification.cpuTempCelsius >= 80 ? .red : .orange
                )
                metricCard(
                    title: "CPU 风扇转速",
                    value: "\(viewModel.hardwareVerification.cpuFanRPM) RPM",
                    subtitle: "DSTS 0x00110013",
                    icon: "fanblades.fill",
                    accent: .cyan
                )
                metricCard(
                    title: "GPU 风扇转速",
                    value: "\(viewModel.hardwareVerification.gpuFanRPM) RPM",
                    subtitle: "DSTS 0x00110014",
                    icon: "fanblades",
                    accent: .blue
                )
                let batCard = viewModel.snapshot.battery
                let batLimit = viewModel.hardwareVerification.verifiedChargeLimit
                let batLimitReached = batCard.isChargeLimitReached(limitPercent: batLimit)
                metricCard(
                    title: "电池与实时功率",
                    value: String(format: "%.0f%% · %.1f W", batCard.chargePercent, batCard.powerWatts),
                    subtitle: batCard.externalConnected
                        ? (batCard.isCharging
                           ? String(format: "充电中 (+%.1fW) · 上限 %d%%", batCard.powerWatts, batLimit)
                           : (batLimitReached ? "已充饱停充（已达 \(batLimit)% 硬件上限）" : "适配器直供（上限 \(batLimit)%）"))
                        : String(format: "整机放电功耗 %.1f W", batCard.powerWatts),
                    icon: "battery.100.bolt",
                    accent: .green
                )
            }

            // Live Resource Monitor (Windows Armoury Crate / Task Manager style)
            let res = viewModel.resourceSnapshot
            GroupBox("系统实时资源监控") {
                VStack(alignment: .leading, spacing: 14) {
                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 14) {
                        resourceDetailCard(
                            title: "CPU 总占用",
                            value: String(format: "%.1f%%", res.cpu.totalPercent),
                            subtitle: String(format: "用户 %.0f%% · 内核 %.0f%%", res.cpu.userPercent, res.cpu.systemPercent),
                            progress: res.cpu.totalPercent / 100.0,
                            accent: res.cpu.totalPercent >= 75 ? .red : .orange
                        )
                        resourceDetailCard(
                            title: "RTX 4060 显卡",
                            value: res.gpu.coreUtilizationPercent.map { "\($0)%" } ?? "--",
                            subtitle: "显存 \(res.gpu.memoryUtilizationPercent.map { "\($0)%" } ?? "-") / \(res.gpu.vramTotalMB ?? 8188)MB · \(res.gpu.temperatureCelsius.map { "\($0)°C" } ?? "--")",
                            progress: Double(res.gpu.coreUtilizationPercent ?? 0) / 100.0,
                            accent: .purple
                        )
                        resourceDetailCard(
                            title: "内存 (RAM)",
                            value: String(format: "%.1f / %.0f GB", res.memory.usedGB, res.memory.totalGB),
                            subtitle: String(format: "%.0f%% 已用 · 压缩 %.1fG · Swap %.0fM", res.memory.usedPercent, res.memory.compressedGB, res.memory.swapUsedMB),
                            progress: res.memory.usedPercent / 100.0,
                            accent: res.memory.usedPercent >= 85 ? .red : .cyan
                        )
                        resourceDetailCard(
                            title: "网络与电源功率",
                            value: !viewModel.snapshot.battery.externalConnected
                                ? String(format: "整机 -%.1f W", viewModel.snapshot.battery.powerWatts)
                                : (viewModel.snapshot.battery.isCharging ? String(format: "充电 +%.1f W", viewModel.snapshot.battery.powerWatts) : "电源直供 0 W"),
                            subtitle: String(format: "%.2fV %dmA · ↓%@ ↑%@", Double(viewModel.snapshot.battery.voltagemV) / 1000.0, viewModel.snapshot.battery.amperagemA, formatNetworkRate(res.network.rxBytesPerSec), formatNetworkRate(res.network.txBytesPerSec)),
                            progress: min(1.0, viewModel.snapshot.battery.powerWatts / 100.0),
                            accent: !viewModel.snapshot.battery.externalConnected ? .yellow : .green
                        )
                    }

                    if !res.topProcesses.isEmpty {
                        Divider()
                        VStack(alignment: .leading, spacing: 6) {
                            Text("高资源占用进程（Top 5）")
                                .font(.caption.bold())
                                .foregroundStyle(.secondary)
                            ForEach(res.topProcesses) { proc in
                                HStack {
                                    Text(proc.name)
                                        .font(.caption.monospaced())
                                        .lineLimit(1)
                                    Text("PID \(proc.pid)")
                                        .font(.caption2.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                    Spacer()
                                    Text(String(format: "%.0f MB", proc.rssMB))
                                        .font(.caption2.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                        .frame(width: 68, alignment: .trailing)
                                    Text(String(format: "%.1f%% CPU", proc.cpuPercent))
                                        .font(.caption.bold().monospacedDigit())
                                        .foregroundStyle(proc.cpuPercent >= 30 ? .orange : .primary)
                                        .frame(width: 82, alignment: .trailing)
                                }
                            }
                        }
                    }
                }
                .padding(10)
            }

            // Host Hardware Summary
            GroupBox("本机硬件与显示路由（\(viewModel.snapshot.host.boardProduct)）") {
                let dgpu = viewModel.snapshot.gpus.first(where: { $0.isDrivingInternalDisplay }) ?? viewModel.snapshot.gpus.first(where: { $0.vendorID == 0x10DE })
                let igpu = viewModel.snapshot.gpus.first(where: { $0.vendorID != 0x10DE })
                VStack(alignment: .leading, spacing: 12) {
                    infoRow("机型 / 主板", "\(viewModel.snapshot.host.systemProduct) (\(viewModel.snapshot.host.boardProduct)) — \(viewModel.snapshot.host.biosVersion)")
                    infoRow("处理器", "\(viewModel.snapshot.cpu.brandString) (\(viewModel.snapshot.cpu.activePhysicalCores) 核 / \(viewModel.snapshot.cpu.activeLogicalThreads) 线程)")
                    infoRow("主显示显卡 (dGPU)", dgpu.map { "\($0.name) (0x\(String(format: "%04X", $0.vendorID)):0x\(String(format: "%04X", $0.deviceID))) — \($0.driverName)" } ?? "检测中...")
                    infoRow("内置 eDP 屏幕", "\(viewModel.snapshot.brightness.internalPanelName) — 背光驱动: \(viewModel.snapshot.brightness.backlightDriverClass) (\(String(format: "%.0f%%", viewModel.displayBrightnessPercent)))")
                    infoRow("集成显卡 (iGPU)", igpu.map { "\($0.name) — \($0.driverName)" } ?? "macOS 下未启用 / 已屏蔽")
                }
                .padding(10)
            }

            // Quick Controls
            GroupBox("常用快捷控制") {
                HStack(spacing: 28) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("性能与温控模式")
                            .font(.subheadline.bold())
                        HStack(spacing: 8) {
                            let isSmart = viewModel.settings.smartModeEnabled
                            Button {
                                viewModel.toggleSmartMode(!isSmart)
                            } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: "sparkles").font(.caption2.bold())
                                    Text("智能")
                                }
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(isSmart ? .cyan : Color.secondary.opacity(0.2))
                            .foregroundStyle(isSmart ? Color.black : Color.primary)

                            ForEach(ThermalProfile.allCases) { prof in
                                let isSel = !viewModel.settings.smartModeEnabled && viewModel.settings.thermalProfile == prof
                                Button {
                                    viewModel.setThermalProfile(prof)
                                } label: {
                                    HStack(spacing: 4) {
                                        if isSel { Image(systemName: "checkmark").font(.caption2.bold()) }
                                        Text(prof.zhShortName)
                                    }
                                }
                                .buttonStyle(.borderedProminent)
                                .tint(isSel ? .orange : Color.secondary.opacity(0.2))
                                .foregroundStyle(isSel ? Color.black : Color.primary)
                                .disabled(prof == .turbo && !viewModel.snapshot.battery.externalConnected)
                            }
                        }
                    }

                    Divider()

                    VStack(alignment: .leading, spacing: 8) {
                        Text("电池充电上限")
                            .font(.subheadline.bold())
                        HStack(spacing: 8) {
                            ForEach([60, 80, 100], id: \.self) { lim in
                                let isSel = viewModel.settings.batteryChargeLimitPercent == lim
                                Button {
                                    viewModel.setChargeLimit(lim)
                                } label: {
                                    HStack(spacing: 4) {
                                        if isSel { Image(systemName: "checkmark").font(.caption2.bold()) }
                                        Text("\(lim)%")
                                    }
                                }
                                .buttonStyle(.borderedProminent)
                                .tint(isSel ? .green : Color.secondary.opacity(0.2))
                                .foregroundStyle(isSel ? Color.black : Color.primary)
                            }
                        }
                    }
                }
                .padding(10)
            }
        }
    }

    // MARK: - 2. Performance Section

    private var performanceSection: some View {
        VStack(alignment: .leading, spacing: 20) {
            GroupBox("智能功耗与温控调度（类似 Windows 自动调节）") {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(alignment: .center, spacing: 12) {
                        Toggle(
                            "启用智能自动调节（自动联动 CPU 功耗墙、GPU Boost、刷新率与高温保护）",
                            isOn: Binding(
                                get: { viewModel.settings.smartModeEnabled },
                                set: { viewModel.toggleSmartMode($0) }
                            )
                        )
                        .font(.subheadline.bold())
                        Spacer()
                        Text(viewModel.settings.smartModeEnabled ? viewModel.smartState.activeTier.zhName : "已暂停（手动）")
                            .font(.caption.bold())
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(viewModel.settings.smartModeEnabled ? Color.cyan.opacity(0.2) : Color.secondary.opacity(0.15))
                            .foregroundStyle(viewModel.settings.smartModeEnabled ? Color.cyan : Color.secondary)
                            .clipShape(Capsule())
                    }

                    if !viewModel.smartState.reason.isEmpty {
                        Text("当前策略状态：\(viewModel.smartState.reason)（CPU 负载 \(String(format: "%.0f%%", viewModel.smartState.cpuLoadPercent)) • 当前生效 \(viewModel.hardwareVerification.verifiedProfile.zhShortName) \(viewModel.hardwareVerification.verifiedPL1Watts)W/\(viewModel.hardwareVerification.verifiedPL2Watts)W • 刷新率 \(viewModel.currentRefreshHz.map { "\($0)Hz" } ?? "?")）")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    if !viewModel.privilegeAuthorized {
                        HStack(spacing: 12) {
                            Image(systemName: "lock.shield")
                                .foregroundStyle(.orange)
                            Text("尚未授权后台免密控制 GPU Boost（boost_daemon.sh）与系统低电量模式（pmset）。点击右侧按钮授权一次后即可全自动无缝切换。")
                                .font(.caption)
                                .foregroundStyle(.orange)
                            Spacer()
                            Button("一键授权") {
                                viewModel.authorizeSmartPrivileges()
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(.cyan)
                            .foregroundStyle(.black)
                        }
                        .padding(10)
                        .background(Color.orange.opacity(0.1))
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                    } else {
                        HStack(spacing: 10) {
                            Image(systemName: "checkmark.seal.fill")
                                .foregroundStyle(.green)
                            Text("免密调度权限已就绪（GPU Boost：\(viewModel.gpuBoostEnabled == true ? "开启" : (viewModel.gpuBoostEnabled == false ? "关闭" : "未知")) • 系统低功耗：插电 \(viewModel.lowPowerModeAC == true ? "开" : "关") / 电池 \(viewModel.lowPowerModeBattery == true ? "开" : "关")）")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Spacer()
                            if (viewModel.lowPowerModeEnabled == true) || (viewModel.lowPowerModeBattery == true) || (viewModel.lowPowerModeAC == true) {
                                Button("彻底关闭系统低功耗模式") {
                                    viewModel.toggleMacOSLowPowerMode(false)
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                            }
                        }
                    }

                    Divider()

                    HStack(spacing: 20) {
                        Picker("屏幕刷新率策略：", selection: Binding(
                            get: { viewModel.settings.smartRefreshPolicy },
                            set: { viewModel.setSmartRefreshPolicy($0) }
                        )) {
                            ForEach(SmartRefreshPolicy.allCases) { pol in
                                Text(pol.zhName).tag(pol)
                            }
                        }
                        .frame(maxWidth: 460)

                        Spacer()

                        if !viewModel.supportedRefreshRatesHz.isEmpty {
                            HStack(spacing: 6) {
                                Text("手动测试:")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                ForEach(viewModel.supportedRefreshRatesHz, id: \.self) { hz in
                                    Button("\(hz)Hz") {
                                        viewModel.switchDisplayRefreshRate(hz)
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                                }
                            }
                        }
                    }

                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], alignment: .leading, spacing: 10) {
                        Toggle("空闲/电池自动关闭 GPU 强制 Boost（重载自动开启）", isOn: Binding(
                            get: { viewModel.settings.smartControlGPUBoost },
                            set: { viewModel.setSmartControlFlags(gpuBoost: $0) }
                        ))
                        Toggle("电池供电时自动开启 macOS 低电量模式", isOn: Binding(
                            get: { viewModel.settings.smartControlLowPowerMode },
                            set: { viewModel.setSmartControlFlags(lowPowerMode: $0) }
                        ))
                        Toggle("电池供电时自动熄灭键盘背光省电（插电恢复）", isOn: Binding(
                            get: { viewModel.settings.smartControlKeyboardOnBattery },
                            set: { viewModel.setSmartControlFlags(kbdBattery: $0) }
                        ))
                        Toggle("锁屏、未解锁或息屏时自动关闭键盘灯光", isOn: Binding(
                            get: { viewModel.settings.smartTurnOffKeyboardWhenLocked },
                            set: { viewModel.setSmartControlFlags(kbdLocked: $0) }
                        ))
                        Toggle("高温降功保护（≥ \(viewModel.settings.smartThermalThrottleTempC)°C 自动降功，≤ \(viewModel.settings.smartThermalRecoverTempC)°C 恢复）", isOn: Binding(
                            get: { viewModel.settings.smartThermalGuardEnabled },
                            set: { viewModel.setSmartControlFlags(thermalGuard: $0) }
                        ))
                        Toggle("轻载/电池智能档启用超静音风扇曲线（重载或高温自动恢复固件控制）", isOn: Binding(
                            get: { viewModel.settings.smartQuietFanCurveEnabled },
                            set: { viewModel.setSmartControlFlags(quietFanCurve: $0) }
                        ))
                        Toggle("顶部状态栏显示实时 CPU / GPU 占用率", isOn: Binding(
                            get: { viewModel.settings.menuBarShowResourceMetrics },
                            set: { viewModel.setSmartControlFlags(menuBarMetrics: $0) }
                        ))
                        Toggle("登录系统时自动启动控制台（静默驻留顶部菜单栏）", isOn: Binding(
                            get: { viewModel.launchAtLoginEnabled },
                            set: { viewModel.toggleLaunchAtLogin($0) }
                        ))
                    }
                    .font(.caption)

                    Divider()

                    // Three-tier PPT budget quick presets & heavy-app list
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("电池静音档: PL1 \(viewModel.settings.smartBatteryPL1Watts)W / PL2 \(viewModel.settings.smartBatteryPL2Watts)W")
                                .font(.caption.monospaced())
                            Text("插电轻载档: PL1 \(viewModel.settings.smartACQuietPL1Watts)W / PL2 \(viewModel.settings.smartACQuietPL2Watts)W")
                                .font(.caption.monospaced())
                            Text("插电重载档: PL1 \(viewModel.settings.smartACBoostPL1Watts)W / PL2 \(viewModel.settings.smartACBoostPL2Watts)W（CPU ≥ \(viewModel.settings.smartCPUBoostThresholdPercent)% 或前台为重载应用）")
                                .font(.caption.monospaced())
                        }
                        Spacer()
                        Menu("快捷预设") {
                            Button("极静降温（电池20/30W • 轻载28/38W • 重载55/75W）") {
                                viewModel.updateSmartPowerBudgets(batteryPL1: 20, batteryPL2: 30, acQuietPL1: 28, acQuietPL2: 38, acBoostPL1: 55, acBoostPL2: 75)
                            }
                            Button("均衡推荐（电池25/35W • 轻载35/45W • 重载65/85W）") {
                                viewModel.updateSmartPowerBudgets(batteryPL1: 25, batteryPL2: 35, acQuietPL1: 35, acQuietPL2: 45, acBoostPL1: 65, acBoostPL2: 85)
                            }
                            Button("高能游戏（电池28/38W • 轻载45/60W • 重载80/105W）") {
                                viewModel.updateSmartPowerBudgets(batteryPL1: 28, batteryPL2: 38, acQuietPL1: 45, acQuietPL2: 60, acBoostPL1: 80, acBoostPL2: 105)
                            }
                        }
                    }

                    HStack(spacing: 8) {
                        TextField("添加需要自动满血加速的应用名或关键字（如 blender, steam, 某游戏）", text: $viewModel.newHeavyAppKeyword)
                            .textFieldStyle(.roundedBorder)
                            .font(.caption)
                        Button("添加") {
                            viewModel.addHeavyAppKeyword()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }

                    if !viewModel.settings.smartCustomHeavyApps.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                ForEach(viewModel.settings.smartCustomHeavyApps, id: \.self) { kw in
                                    HStack(spacing: 4) {
                                        Text(kw).font(.caption2)
                                        Button {
                                            viewModel.removeHeavyAppKeyword(kw)
                                        } label: {
                                            Image(systemName: "xmark.circle.fill").font(.caption2)
                                        }
                                        .buttonStyle(.plain)
                                    }
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3)
                                    .background(Color.cyan.opacity(0.15))
                                    .clipShape(Capsule())
                                }
                            }
                        }
                    }
                }
                .padding(12)
            }

            GroupBox("手动性能与温控模式（WMI 0x00120075 — 点击任一档位将暂停智能模式）") {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(spacing: 12) {
                        ForEach(ThermalProfile.allCases) { profile in
                            let selected = !viewModel.settings.smartModeEnabled && viewModel.settings.thermalProfile == profile
                            let disabled = profile == .turbo && !viewModel.snapshot.battery.externalConnected
                            let limits = profile.defaultPowerLimits(onAC: viewModel.snapshot.battery.externalConnected)
                            Button {
                                viewModel.setThermalProfile(profile)
                            } label: {
                                VStack(alignment: .leading, spacing: 6) {
                                    HStack {
                                        Image(systemName: profile == .silent ? "leaf.fill" : (profile == .balanced ? "gauge.medium" : "flame.fill"))
                                            .font(.title3)
                                        Text(profile.zhName)
                                            .font(.headline)
                                        Spacer()
                                        if selected {
                                            Image(systemName: "checkmark.circle.fill")
                                        }
                                    }
                                    Text(profile == .silent ? "低噪音与低温策略（PL1: \(limits.pl1)W，PL2: \(limits.pl2)W）" :
                                            (profile == .balanced ? "日常平衡性能策略（PL1: \(limits.pl1)W，PL2: \(limits.pl2)W）" :
                                                "高负载满血性能（仅外接电源，PL1: \(limits.pl1)W，PL2: \(limits.pl2)W）"))
                                        .font(.caption)
                                        .foregroundStyle(selected ? Color.black.opacity(0.85) : Color.secondary)
                                }
                                .padding(14)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(selected ? Color.orange : Color(nsColor: .controlBackgroundColor))
                                .foregroundStyle(selected ? Color.black : Color.primary)
                                .clipShape(RoundedRectangle(cornerRadius: 10))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 10)
                                        .stroke(selected ? Color.orange : Color.secondary.opacity(0.2), lineWidth: 1)
                                )
                            }
                            .buttonStyle(.plain)
                            .disabled(disabled)
                        }
                    }

                    Divider()

                    Toggle(
                        "插拔电源适配器时自动切换性能模式",
                        isOn: Binding(
                            get: { viewModel.settings.autoSwitchProfileOnPowerChange },
                            set: { viewModel.toggleAutoSwitchProfile($0) }
                        )
                    )

                    HStack(spacing: 24) {
                        Picker("插电时默认模式：", selection: Binding(
                            get: { viewModel.settings.acPreferredProfile },
                            set: { viewModel.setACPreferredProfile($0) }
                        )) {
                            ForEach(ThermalProfile.allCases) { p in
                                Text(p.zhName).tag(p)
                            }
                        }
                        .frame(maxWidth: 320)

                        Picker("用电池时默认模式：", selection: Binding(
                            get: { viewModel.settings.batteryPreferredProfile },
                            set: { viewModel.setBatteryPreferredProfile($0) }
                        )) {
                            Text(ThermalProfile.silent.zhName).tag(ThermalProfile.silent)
                            Text(ThermalProfile.balanced.zhName).tag(ThermalProfile.balanced)
                        }
                        .frame(maxWidth: 320)
                    }
                }
                .padding(12)
            }

            GroupBox("CPU 功耗上限（PL1 SPL / PL2 SPPT）") {
                VStack(alignment: .leading, spacing: 16) {
                    Text("向 EC 写入长时功耗上限 EC0.PL1V（0x001200A3）与短时爆发上限 EC0.PL2V（0x001200A0）。")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("PL1 — 长时持续功耗上限（SPL -> EC0.PL1V）")
                                .font(.subheadline.bold())
                            Spacer()
                            Text("\(Int(viewModel.editPL1Watts.rounded())) W")
                                .font(.headline.monospacedDigit())
                                .foregroundStyle(.orange)
                        }
                        Slider(
                            value: $viewModel.editPL1Watts,
                            in: 15...(viewModel.snapshot.battery.externalConnected ? 90 : 45),
                            step: 1
                        )
                        .tint(.orange)
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("PL2 — 短时加速功耗上限（SPPT -> EC0.PL2V）")
                                .font(.subheadline.bold())
                            Spacer()
                            Text("\(Int(viewModel.editPL2Watts.rounded())) W")
                                .font(.headline.monospacedDigit())
                                .foregroundStyle(.cyan)
                        }
                        Slider(
                            value: $viewModel.editPL2Watts,
                            in: 25...(viewModel.snapshot.battery.externalConnected ? 115 : 60),
                            step: 1
                        )
                        .tint(.cyan)
                    }

                    HStack(spacing: 12) {
                        Button("应用自定义功耗限制") {
                            viewModel.applyCPUPowerLimits()
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.orange)

                        Button("恢复模式默认值") {
                            viewModel.resetCPUPowerLimits()
                        }
                        .buttonStyle(.bordered)

                        Spacer()
                        Text(viewModel.settings.customPPTEnabled ? "当前状态: PL1 = \(viewModel.settings.cpuPL1SPLWatts)W, PL2 = \(viewModel.settings.cpuPL2SPPTWatts)W" : "当前状态: 随性能模式自动控制")
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(12)
            }
        }
    }

    // MARK: - 3. Fan Curves Section

    private var fanCurvesSection: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack(spacing: 10) {
                Text("载入预设曲线：")
                    .font(.subheadline.bold())
                Button("平衡") { viewModel.loadFirmwareFanPreset(profileIndex: 0) }
                    .buttonStyle(.bordered)
                Button("静音") { viewModel.loadFirmwareFanPreset(profileIndex: 1) }
                    .buttonStyle(.bordered)
                Button("增强") { viewModel.loadFirmwareFanPreset(profileIndex: 2) }
                    .buttonStyle(.bordered)
                Spacer()
                Button("应用曲线到 EC") {
                    viewModel.applyCustomFanCurves()
                }
                .buttonStyle(.borderedProminent)
                .tint(.orange)

                Button("恢复自动控制") {
                    viewModel.resetFanCurvesToAuto()
                }
                .buttonStyle(.bordered)
            }

            GroupBox("CPU 风扇曲线（0x00110024 -> EC0.SFTC）— 当前转速: \(viewModel.hardwareVerification.cpuFanRPM) RPM") {
                fanCurveEditorGrid(temps: $viewModel.editCPUTemps, duties: $viewModel.editCPUDuties, accent: .cyan)
            }

            GroupBox("GPU 风扇曲线（0x00110025 -> EC0.SFTG）— 当前转速: \(viewModel.hardwareVerification.gpuFanRPM) RPM") {
                fanCurveEditorGrid(temps: $viewModel.editGPUTemps, duties: $viewModel.editGPUDuties, accent: .blue)
            }

            Text("安全限制：8 个节点温度和占空比必须保持非递减，且第 8 点（最高温点）风扇占空比至少为 40%。")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private func fanCurveEditorGrid(temps: Binding<[Double]>, duties: Binding<[Double]>, accent: Color) -> some View {
        HStack(spacing: 12) {
            ForEach(0..<8, id: \.self) { idx in
                VStack(spacing: 6) {
                    Text("点 \(idx + 1)")
                        .font(.caption2.bold())
                        .foregroundStyle(.secondary)
                    Text("\(Int(duties.wrappedValue[idx].rounded()))%")
                        .font(.caption.bold().monospacedDigit())
                        .foregroundStyle(accent)
                    Slider(
                        value: Binding(
                            get: { duties.wrappedValue[idx] },
                            set: { duties.wrappedValue[idx] = $0 }
                        ),
                        in: (idx == 7 ? 40 : 0)...100,
                        step: 1
                    )
                    .frame(height: 90)
                    Text("\(Int(temps.wrappedValue[idx].rounded()))°C")
                        .font(.caption2.monospacedDigit())
                    Stepper("", value: Binding(
                        get: { temps.wrappedValue[idx] },
                        set: { temps.wrappedValue[idx] = $0 }
                    ), in: 30...100, step: 1)
                    .labelsHidden()
                }
                .frame(maxWidth: .infinity)
                .padding(8)
                .background(Color(nsColor: .controlBackgroundColor))
                .clipShape(RoundedRectangle(cornerRadius: 8))
            }
        }
        .padding(8)
    }

    // MARK: - 4. Battery Section

    private var batterySection: some View {
        VStack(alignment: .leading, spacing: 20) {
            GroupBox("电池保养与充电上限（0x00120057 + EC0.SRSC）") {
                VStack(alignment: .leading, spacing: 14) {
                    Text("长期插电使用时将充电上限设为 60% 或 80%，可以减少高压满充对锂电池寿命的损耗。")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    HStack(spacing: 14) {
                        chargePresetCard(limit: 60, title: "60% — 长效护电", subtitle: "适合长期固定桌面插电使用")
                        chargePresetCard(limit: 80, title: "80% — 日常平衡", subtitle: "推荐模式，兼顾寿命与移动续航")
                        chargePresetCard(limit: 100, title: "100% — 完全充满", subtitle: "适合外出需要最长续航时")
                    }

                    Divider()

                    Toggle(
                        "macOS 睡眠唤醒后自动恢复以上设置",
                        isOn: Binding(
                            get: { viewModel.settings.restoreOnWake },
                            set: { viewModel.toggleRestoreOnWake($0) }
                        )
                    )

                    Divider()

                    HStack(spacing: 12) {
                        Image(systemName: viewModel.bootProtectInstalled ? "lock.shield.fill" : "exclamationmark.shield")
                            .foregroundStyle(viewModel.bootProtectInstalled ? .green : .orange)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(viewModel.bootProtectInstalled ? "系统级登录前预保护已启用（LaunchDaemon）" : "重启未登录前防护尚未启用")
                                .font(.subheadline.bold())
                            Text("在输入密码登录前就立即锁定 \(viewModel.settings.batteryChargeLimitPercent)% 充电上限并关闭登录界面键盘灯，防止停在登录界面时充至 100%。")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        if viewModel.bootProtectInstalled {
                            Button("重新同步") {
                                viewModel.installBootProtectDaemon()
                            }
                            .buttonStyle(.bordered)
                            Button("移除") {
                                viewModel.removeBootProtectDaemon()
                            }
                            .buttonStyle(.bordered)
                        } else {
                            Button("一键安装（需管理员密码）") {
                                viewModel.installBootProtectDaemon()
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(.green)
                            .foregroundStyle(.black)
                        }
                    }
                }
                .padding(12)
            }

            GroupBox("电池实时状态遥测（AppleSmartBattery）") {
                VStack(alignment: .leading, spacing: 10) {
                    infoRow("电池型号", "\(viewModel.snapshot.battery.deviceName)（在位状态: \(viewModel.snapshot.battery.installed ? "正常" : "未检测到")）")
                    let bInfo = viewModel.snapshot.battery
                    let lim = viewModel.hardwareVerification.verifiedChargeLimit
                    let limFull = bInfo.isChargeLimitReached(limitPercent: lim)
                    infoRow("供电状态", bInfo.externalConnected
                        ? (bInfo.isCharging ? "已接入电源适配器（正在充电）" : (limFull ? "已充饱停充（已达 \(lim)% 保护上限）" : "已接入电源适配器（未在充电）"))
                        : "使用电池供电")
                    infoRow("当前电量", String(format: "系统显示 %.0f%%（硬件电芯 %.1f%% · %d / %d mWh）", bInfo.chargePercent, bInfo.rawChargePercent ?? bInfo.chargePercent, bInfo.currentCapacitymWh, bInfo.maxCapacitymWh))
                    infoRow("电池健康度", String(format: "%.1f%% (%d / %d mWh • 循环 %d 次)", viewModel.snapshot.battery.healthPercent, viewModel.snapshot.battery.maxCapacitymWh, viewModel.snapshot.battery.designCapacitymWh, viewModel.snapshot.battery.cycleCount))
                    infoRow("电气遥测", String(format: "%d mV • %d mA • %.2f W • %.1f °C", viewModel.snapshot.battery.voltagemV, viewModel.snapshot.battery.amperagemA, viewModel.snapshot.battery.powerWatts, viewModel.snapshot.battery.temperatureCelsius))
                }
                .padding(12)
            }
        }
    }

    private func chargePresetCard(limit: Int, title: String, subtitle: String) -> some View {
        let isSelected = viewModel.settings.batteryChargeLimitPercent == limit
        return Button {
            viewModel.setChargeLimit(limit)
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(title)
                        .font(.headline)
                    Spacer()
                    if isSelected {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(isSelected ? Color.black : Color.green)
                    }
                }
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(isSelected ? Color.black.opacity(0.85) : Color.secondary)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(isSelected ? Color.green : Color(nsColor: .controlBackgroundColor))
            .foregroundStyle(isSelected ? Color.black : Color.primary)
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .overlay(
                RoundedRectangle(cornerRadius: 10)
                    .stroke(isSelected ? Color.green : Color.secondary.opacity(0.2), lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
    }

    // MARK: - 5. Display & RGB Section

    private var displayAndRGBSection: some View {
        VStack(alignment: .leading, spacing: 20) {
            GroupBox("内置屏幕亮度控制 — \(viewModel.snapshot.brightness.internalPanelName)") {
                VStack(alignment: .leading, spacing: 14) {
                    HStack {
                        Image(systemName: "sun.max.fill")
                            .foregroundStyle(.yellow)
                        Text("屏幕背光亮度")
                            .font(.subheadline.bold())
                        Spacer()
                        Text(String(format: "%.0f%%", viewModel.displayBrightnessPercent))
                            .font(.headline.monospacedDigit())
                    }
                    HStack(spacing: 12) {
                        Button("降低 6.25% (Fn+F7)") {
                            viewModel.stepDisplayBrightness(up: false)
                        }
                        .buttonStyle(.bordered)

                        Slider(
                            value: Binding(
                                get: { viewModel.displayBrightnessPercent },
                                set: { viewModel.setDisplayBrightness($0) }
                            ),
                            in: 0...100
                        )
                        .tint(.orange)

                        Button("提高 6.25% (Fn+F8)") {
                            viewModel.stepDisplayBrightness(up: true)
                        }
                        .buttonStyle(.bordered)
                    }
                }
                .padding(12)
            }

            GroupBox("TUF 键盘背光与 RGB 灯效") {
                VStack(alignment: .leading, spacing: 16) {
                    // Backlight Brightness
                    VStack(alignment: .leading, spacing: 8) {
                        Text("键盘背光亮度档位（0x00050021 / EC0.SKEY）")
                            .font(.subheadline.bold())
                        HStack(spacing: 10) {
                            ForEach(KeyboardBrightnessLevel.allCases) { lvl in
                                let isSel = viewModel.settings.keyboardBrightness == lvl
                                Button {
                                    viewModel.applyRGBSettings(brightness: lvl)
                                } label: {
                                    HStack(spacing: 4) {
                                        if isSel { Image(systemName: "checkmark").font(.caption2.bold()) }
                                        Text(lvl.zhName)
                                    }
                                }
                                .buttonStyle(.borderedProminent)
                                .tint(isSel ? .orange : Color.secondary.opacity(0.2))
                                .foregroundStyle(isSel ? Color.black : Color.primary)
                            }
                        }
                    }

                    Divider()

                    // Lighting Effect Mode
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Aura 灯效模式（0x00100056）")
                            .font(.subheadline.bold())
                        HStack(spacing: 10) {
                            ForEach(TufRGBMode.allCases) { mode in
                                let isSel = viewModel.settings.rgbMode == mode
                                Button {
                                    viewModel.applyRGBSettings(mode: mode)
                                } label: {
                                    HStack(spacing: 4) {
                                        if isSel { Image(systemName: "checkmark").font(.caption2.bold()) }
                                        Text(mode.zhName)
                                    }
                                }
                                .buttonStyle(.borderedProminent)
                                .tint(isSel ? .orange : Color.secondary.opacity(0.2))
                                .foregroundStyle(isSel ? Color.black : Color.primary)
                            }
                        }
                    }

                    // Color Picker & Presets
                    HStack(spacing: 16) {
                        ColorPicker(
                            "RGB 颜色：",
                            selection: Binding(
                                get: { viewModel.rgbColorSwiftUI },
                                set: { viewModel.updateRGBFromColorPicker($0) }
                            ),
                            supportsOpacity: false
                        )
                        .font(.subheadline.bold())

                        Divider().frame(height: 24)

                        Text("常用预设:")
                            .font(.caption.bold())
                        rgbSwatchButton(label: "TUF 琥珀金", r: 0xFF, g: 0xAA, b: 0x00)
                        rgbSwatchButton(label: "赛博青", r: 0x00, g: 0xE5, b: 0xFF)
                        rgbSwatchButton(label: "ROG 红", r: 0xFF, g: 0x2A, b: 0x55)
                        rgbSwatchButton(label: "翠绿", r: 0x00, g: 0xFF, b: 0x88)
                        rgbSwatchButton(label: "纯白", r: 0xFF, g: 0xFF, b: 0xFF)
                    }

                    // Animation Speed
                    VStack(alignment: .leading, spacing: 8) {
                        Text("灯效动态速度")
                            .font(.subheadline.bold())
                        HStack(spacing: 10) {
                            ForEach(TufRGBSpeed.allCases) { spd in
                                let isSel = viewModel.settings.rgbSpeed == spd
                                Button {
                                    viewModel.applyRGBSettings(speed: spd)
                                } label: {
                                    HStack(spacing: 4) {
                                        if isSel { Image(systemName: "checkmark").font(.caption2.bold()) }
                                        Text(spd.zhName)
                                    }
                                }
                                .buttonStyle(.borderedProminent)
                                .tint(isSel ? .cyan : Color.secondary.opacity(0.2))
                                .foregroundStyle(isSel ? Color.black : Color.primary)
                            }
                        }
                    }
                }
                .padding(12)
            }
        }
    }

    private func rgbSwatchButton(label: String, r: UInt8, g: UInt8, b: UInt8) -> some View {
        Button {
            viewModel.applyRGBSettings(red: r, green: g, blue: b)
        } label: {
            HStack(spacing: 5) {
                Circle()
                    .fill(Color(red: Double(r) / 255.0, green: Double(g) / 255.0, blue: Double(b) / 255.0))
                    .frame(width: 11, height: 11)
                Text(label)
                    .font(.caption)
            }
        }
        .buttonStyle(.bordered)
    }

    // MARK: - 6. Diagnostics Section

    private var diagnosticsSection: some View {
        VStack(alignment: .leading, spacing: 20) {
            GroupBox("硬件能力与安全检测矩阵（\(viewModel.snapshot.capabilities.count) 项）") {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(viewModel.snapshot.capabilities, id: \.featureID) { cap in
                        capabilityRow(cap)
                    }
                }
                .padding(10)
            }

            GroupBox("内核环形日志缓冲（AsusBridge.kext）") {
                ScrollView(.horizontal) {
                    Text(viewModel.kernelLogText.replacingOccurrences(of: ";", with: "\n"))
                        .font(.caption.monospaced())
                        .textSelection(.enabled)
                        .padding(8)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    // MARK: - Helpers

    private func capabilityRow(_ cap: CapabilityEntry) -> some View {
        let supported = cap.verificationStatus != .unsupportedOnCurrentHost
        let statusColor: Color = supported ? .green : .secondary
        let badgeBg: Color = (supported ? Color.green : Color.gray).opacity(0.2)
        return VStack(alignment: .leading, spacing: 4) {
            HStack {
                Image(systemName: supported ? "checkmark.seal.fill" : "xmark.circle.fill")
                    .foregroundStyle(statusColor)
                Text(cap.featureName)
                    .font(.subheadline.bold())
                Spacer()
                Text(cap.verificationStatus.zhName)
                    .font(.caption2.bold())
                    .padding(.horizontal, 8)
                    .padding(.vertical, 2)
                    .background(badgeBg)
                    .foregroundStyle(statusColor)
                    .clipShape(Capsule())
            }
            Text("WMI: \(cap.wmiDeviceIDHex ?? "N/A") • 路径: \(cap.acpiOrECPath)")
                .font(.caption2.monospaced())
                .foregroundStyle(.secondary)
            Text(cap.notes)
                .font(.caption)
                .foregroundStyle(.secondary)
            Divider()
        }
    }

    private func resourceDetailCard(title: String, value: String, subtitle: String, progress: Double, accent: Color) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.caption.bold())
                .foregroundStyle(.secondary)
            Text(value)
                .font(.title3.bold().monospacedDigit())
                .foregroundStyle(.primary)
            ProgressView(value: min(1.0, max(0.0, progress)))
                .progressViewStyle(.linear)
                .tint(accent)
            Text(subtitle)
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(nsColor: .controlBackgroundColor))
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.secondary.opacity(0.18), lineWidth: 1))
    }

    private func formatNetworkRate(_ bytesPerSec: Double) -> String {
        if bytesPerSec >= 1_048_576 {
            return String(format: "%.1f MB/s", bytesPerSec / 1_048_576)
        } else if bytesPerSec >= 1024 {
            return String(format: "%.0f KB/s", bytesPerSec / 1024)
        }
        return String(format: "%.0f B/s", bytesPerSec)
    }

    private func metricCard(title: String, value: String, subtitle: String, icon: String, accent: Color) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Image(systemName: icon)
                    .font(.title3)
                    .foregroundStyle(accent)
                Spacer()
            }
            Text(value)
                .font(.title3.bold().monospacedDigit())
                .foregroundStyle(.primary)
            Text(title)
                .font(.caption.bold())
                .foregroundStyle(.primary)
            Text(subtitle)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(nsColor: .controlBackgroundColor))
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(Color.secondary.opacity(0.18), lineWidth: 1)
        )
    }

    private func infoRow(_ key: String, _ value: String) -> some View {
        HStack(alignment: .top) {
            Text(key)
                .font(.caption.bold())
                .frame(width: 150, alignment: .leading)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.caption)
                .foregroundStyle(.primary)
                .textSelection(.enabled)
            Spacer()
        }
    }
}
