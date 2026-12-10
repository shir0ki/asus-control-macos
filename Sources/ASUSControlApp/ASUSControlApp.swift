import SwiftUI
import AppKit
import ASUSControlCore

@main
struct ASUSControlApp: App {
    @StateObject private var viewModel = AppViewModel()

    init() {
        NSApplication.shared.setActivationPolicy(.regular)
    }

    var body: some Scene {
        WindowGroup("华硕控制台", id: "dashboard") {
            DashboardView(viewModel: viewModel)
                .preferredColorScheme(.dark)
        }
        .defaultSize(width: 980, height: 660)

        MenuBarExtra {
            MenuBarView(viewModel: viewModel)
        } label: {
            HStack(spacing: 4) {
                Image(systemName: viewModel.settings.smartModeEnabled ? "sparkles" : "fanblades.fill")
                Text(menuBarLabelText)
                    .monospacedDigit()
            }
        }
        .menuBarExtraStyle(.window)
    }

    private var menuBarLabelText: String {
        let temp = viewModel.bridgeSnapshot?.cpuTempCelsius ?? 0
        guard viewModel.settings.menuBarShowResourceMetrics else {
            return "\(temp)°C"
        }
        let cpuPct = Int(viewModel.resourceSnapshot.cpu.totalPercent.rounded())
        var parts = ["\(temp)°C", "C\(cpuPct)%"]
        if let gpuPct = viewModel.resourceSnapshot.gpu.coreUtilizationPercent {
            parts.append("G\(gpuPct)%")
        }
        let bat = viewModel.snapshot.battery
        if bat.powerWatts >= 0.5 {
            if !bat.externalConnected {
                parts.append(String(format: "-%.0fW", bat.powerWatts))
            } else if bat.isCharging {
                parts.append(String(format: "+%.0fW", bat.powerWatts))
            }
        }
        return parts.joined(separator: " · ")
    }
}
