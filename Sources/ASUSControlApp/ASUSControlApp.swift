import SwiftUI
import AppKit
import ASUSControlCore

final class AppDelegate: NSObject, NSApplicationDelegate {
    static let launchedInBackground = CommandLine.arguments.contains("--background")

    func applicationDidFinishLaunching(_ notification: Notification) {
        if Self.launchedInBackground {
            closeInitialDashboardWindows()
            DispatchQueue.main.async { self.closeInitialDashboardWindows() }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { self.closeInitialDashboardWindows() }
        }
    }

    @MainActor
    private func closeInitialDashboardWindows() {
        for w in NSApp.windows {
            if w.title == "华硕控制台" || (w.identifier?.rawValue.contains("dashboard") ?? false) {
                w.close()
            }
        }
    }
}

@main
struct ASUSControlApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var viewModel = AppViewModel()

    init() {
        if AppDelegate.launchedInBackground {
            NSApplication.shared.setActivationPolicy(.accessory)
        } else {
            NSApplication.shared.setActivationPolicy(.regular)
        }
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
