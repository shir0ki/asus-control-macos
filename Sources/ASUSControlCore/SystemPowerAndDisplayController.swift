import Foundation
import AppKit
import CoreGraphics
import Darwin

/// Switches internal display refresh rate (e.g., 60 Hz <-> 144 Hz) via CoreGraphics
/// while preserving exact resolution and HiDPI pixel dimensions.
public final class DisplayRefreshController: @unchecked Sendable {
    public init() {}

    public func currentRefreshRateHz(displayID: CGDirectDisplayID = CGMainDisplayID()) -> Int? {
        guard let mode = CGDisplayCopyDisplayMode(displayID), mode.refreshRate > 0 else {
            return nil
        }
        return Int(mode.refreshRate.rounded())
    }

    public func supportedRefreshRatesHz(displayID: CGDirectDisplayID = CGMainDisplayID()) -> [Int] {
        guard let cur = CGDisplayCopyDisplayMode(displayID),
              let modes = CGDisplayCopyAllDisplayModes(displayID, nil) as? [CGDisplayMode] else {
            return []
        }
        var rates = Set<Int>()
        for m in modes where m.width == cur.width && m.height == cur.height && m.pixelWidth == cur.pixelWidth && m.pixelHeight == cur.pixelHeight && m.isUsableForDesktopGUI() {
            let hz = Int(m.refreshRate.rounded())
            if hz > 0 { rates.insert(hz) }
        }
        return rates.sorted()
    }

    @discardableResult
    public func setRefreshRate(targetHz: Int, displayID: CGDirectDisplayID = CGMainDisplayID()) -> Bool {
        guard let cur = CGDisplayCopyDisplayMode(displayID) else { return false }
        let currentHz = Int(cur.refreshRate.rounded())
        if currentHz == targetHz {
            return true
        }
        let options = [kCGDisplayShowDuplicateLowResolutionModes: kCFBooleanTrue] as CFDictionary
        guard let modes = CGDisplayCopyAllDisplayModes(displayID, options) as? [CGDisplayMode] else {
            return false
        }
        let candidates = modes.filter { m in
            m.width == cur.width &&
            m.height == cur.height &&
            m.pixelWidth == cur.pixelWidth &&
            m.pixelHeight == cur.pixelHeight &&
            m.isUsableForDesktopGUI() &&
            m.refreshRate > 0
        }
        guard let best = candidates.min(by: {
            abs($0.refreshRate - Double(targetHz)) < abs($1.refreshRate - Double(targetHz))
        }) else {
            return false
        }
        guard abs(best.refreshRate - Double(targetHz)) <= 2.5 else {
            return false
        }
        var cfg: CGDisplayConfigRef?
        guard CGBeginDisplayConfiguration(&cfg) == .success, let cfg else {
            return false
        }
        CGConfigureDisplayWithDisplayMode(cfg, displayID, best, nil)
        let err = CGCompleteDisplayConfiguration(cfg, .forSession)
        return err == .success
    }
}

/// Manages NullMoth's GPU boost setting (`/Library/NullMoth/gpuboost` via `boost_daemon.sh`).
public final class NullMothBoostController: @unchecked Sendable {
    public static let boostScriptPath = "/Library/NullMoth/boost_daemon.sh"
    public static let boostConfigPath = "/Library/NullMoth/gpuboost"
    public static let sudoersRulePath = "/etc/sudoers.d/asuscontrol-smart"

    public init() {}

    public func readState() -> (filePresent: Bool, enabled: Bool?) {
        let fm = FileManager.default
        let scriptExists = fm.isExecutableFile(atPath: Self.boostScriptPath)
        guard let text = try? String(contentsOfFile: Self.boostConfigPath, encoding: .utf8) else {
            return (scriptExists, nil)
        }
        if text.contains("gpuboost=1") { return (scriptExists, true) }
        if text.contains("gpuboost=0") { return (scriptExists, false) }
        return (scriptExists, nil)
    }

    public func hasPasswordlessPrivilege() -> Bool {
        if geteuid() == 0 { return true }
        return FileManager.default.fileExists(atPath: Self.sudoersRulePath)
    }

    @discardableResult
    public func setBoostEnabled(_ enabled: Bool) -> Bool {
        let state = readState()
        guard state.filePresent else { return false }
        if state.enabled == enabled { return true }
        let arg = enabled ? "on" : "off"
        if geteuid() == 0 {
            return runProcess("/bin/bash", arguments: [Self.boostScriptPath, "set", arg]) == 0
        }
        guard hasPasswordlessPrivilege() else { return false }
        return runProcess("/usr/bin/sudo", arguments: ["-n", Self.boostScriptPath, "set", arg]) == 0
    }
}

/// Reads and toggles macOS `pmset` Low Power Mode (`lowpowermode`).
public final class MacOSLowPowerController: @unchecked Sendable {
    public init() {}

    public func isLowPowerModeEnabled() -> Bool? {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
        proc.arguments = ["-g"]
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = Pipe()
        do {
            try proc.run()
            proc.waitUntilExit()
        } catch {
            return nil
        }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        guard let out = String(data: data, encoding: .utf8) else { return nil }
        for line in out.split(separator: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("lowpowermode") {
                if trimmed.hasSuffix("1") { return true }
                if trimmed.hasSuffix("0") { return false }
            }
        }
        return nil
    }

    /// Reads both `Battery Power` and `AC Power` `lowpowermode` flags from `pmset -g custom`.
    public func readCustomFlags() -> (battery: Bool?, ac: Bool?) {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
        proc.arguments = ["-g", "custom"]
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = Pipe()
        do {
            try proc.run()
            proc.waitUntilExit()
        } catch {
            return (nil, nil)
        }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        guard let out = String(data: data, encoding: .utf8) else { return (nil, nil) }
        enum Section { case none, battery, ac }
        var sec: Section = .none
        var bat: Bool?
        var ac: Bool?
        for line in out.split(separator: "\n") {
            let t = line.trimmingCharacters(in: .whitespaces)
            if t.hasPrefix("Battery Power:") { sec = .battery; continue }
            if t.hasPrefix("AC Power:") { sec = .ac; continue }
            if t.hasPrefix("lowpowermode") {
                let val: Bool? = t.hasSuffix("1") ? true : (t.hasSuffix("0") ? false : nil)
                switch sec {
                case .battery: bat = val
                case .ac:      ac = val
                case .none:    break
                }
            }
        }
        return (bat, ac)
    }

    @discardableResult
    public func setLowPowerMode(_ enabled: Bool, force: Bool = false) -> Bool {
        if !force {
            let custom = readCustomFlags()
            if custom.battery == enabled && custom.ac == enabled {
                return true
            }
        }
        let val = enabled ? "1" : "0"
        if geteuid() == 0 {
            return runProcess("/usr/bin/pmset", arguments: ["-a", "lowpowermode", val]) == 0
        }
        guard FileManager.default.fileExists(atPath: NullMothBoostController.sudoersRulePath) else {
            return false
        }
        return runProcess("/usr/bin/sudo", arguments: ["-n", "/usr/bin/pmset", "-a", "lowpowermode", val]) == 0
    }
}

/// Installs or removes a tightly-scoped `/etc/sudoers.d/asuscontrol-smart` rule so
/// `asusctld` can toggle `boost_daemon.sh set on|off` and `pmset -a lowpowermode 0|1`
/// automatically without prompting for a password on every power transition.
public enum SmartPrivilegeHelper {
    public static func sudoersContent(username: String) -> String {
        """
        # Managed by ASUS Control Smart Mode — scoped strictly to GPU boost & pmset lowpowermode
        \(username) ALL=(root) NOPASSWD: /Library/NullMoth/boost_daemon.sh set on
        \(username) ALL=(root) NOPASSWD: /Library/NullMoth/boost_daemon.sh set off
        \(username) ALL=(root) NOPASSWD: /usr/bin/pmset -a lowpowermode 0
        \(username) ALL=(root) NOPASSWD: /usr/bin/pmset -a lowpowermode 1
        """
    }

    public static func installCommand(for username: String) -> String {
        let content = sudoersContent(username: username)
        let b64 = Data(content.utf8).base64EncodedString()
        let target = NullMothBoostController.sudoersRulePath
        return """
        TMP=$(mktemp /tmp/asuscontrol-sudoers.XXXXXX) && \
        printf '%s' '\(b64)' | /usr/bin/base64 -D > "$TMP" && \
        /bin/chmod 0440 "$TMP" && \
        /usr/sbin/visudo -cf "$TMP" && \
        /usr/sbin/chown root:wheel "$TMP" && \
        /bin/mv -f "$TMP" "\(target)"
        """
    }

    /// Prompts the user via standard macOS admin dialog (`osascript`) from the GUI app.
    @MainActor
    public static func installViaAdminPrompt() throws {
        let user = NSUserName()
        let shellCmd = installCommand(for: user)
        let escaped = shellCmd
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        let source = "do shell script \"\(escaped)\" with administrator privileges"
        guard let script = NSAppleScript(source: source) else {
            throw NSError(domain: "SmartPrivilegeHelper", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: "无法创建管理员授权脚本。"])
        }
        var errInfo: NSDictionary?
        script.executeAndReturnError(&errInfo)
        if let errInfo {
            let msg = (errInfo[NSAppleScript.errorMessage] as? String) ?? "管理员授权已取消或失败"
            throw NSError(domain: "SmartPrivilegeHelper", code: 2,
                          userInfo: [NSLocalizedDescriptionKey: msg])
        }
    }

    /// Installs directly when called from CLI under `sudo` or interactive sudo.
    public static func installFromCLI() -> Int32 {
        let user = ProcessInfo.processInfo.environment["SUDO_USER"] ?? NSUserName()
        let cmd = installCommand(for: user)
        if geteuid() == 0 {
            return runProcess("/bin/bash", arguments: ["-c", cmd])
        }
        return runProcess("/usr/bin/sudo", arguments: ["/bin/bash", "-c", cmd])
    }
}

/// Lightweight Mach `host_processor_info` delta sampler for total system CPU utilization (0..100%).
public final class CPULoadSampler: @unchecked Sendable {
    private var prevUser: UInt64 = 0
    private var prevSystem: UInt64 = 0
    private var prevIdle: UInt64 = 0
    private var prevNice: UInt64 = 0
    private var hasPrev = false

    public init() {}

    public func samplePercent() -> Double {
        var numCPUs: natural_t = 0
        var cpuInfo: processor_info_array_t?
        var numCpuInfo: mach_msg_type_number_t = 0

        let kr = host_processor_info(
            mach_host_self(),
            PROCESSOR_CPU_LOAD_INFO,
            &numCPUs,
            &cpuInfo,
            &numCpuInfo
        )
        guard kr == KERN_SUCCESS, let cpuInfo else { return 0 }
        defer {
            let size = vm_size_t(numCpuInfo) * vm_size_t(MemoryLayout<integer_t>.stride)
            vm_deallocate(mach_task_self_, vm_address_t(bitPattern: cpuInfo), size)
        }

        var user: UInt64 = 0
        var system: UInt64 = 0
        var idle: UInt64 = 0
        var nice: UInt64 = 0

        for i in 0..<Int(numCPUs) {
            let base = i * Int(CPU_STATE_MAX)
            user   += UInt64(UInt32(bitPattern: cpuInfo[base + Int(CPU_STATE_USER)]))
            system += UInt64(UInt32(bitPattern: cpuInfo[base + Int(CPU_STATE_SYSTEM)]))
            idle   += UInt64(UInt32(bitPattern: cpuInfo[base + Int(CPU_STATE_IDLE)]))
            nice   += UInt64(UInt32(bitPattern: cpuInfo[base + Int(CPU_STATE_NICE)]))
        }

        defer {
            prevUser = user
            prevSystem = system
            prevIdle = idle
            prevNice = nice
            hasPrev = true
        }

        guard hasPrev else { return 0 }
        let dUser = user &- prevUser
        let dSys  = system &- prevSystem
        let dIdle = idle &- prevIdle
        let dNice = nice &- prevNice
        let total = dUser + dSys + dIdle + dNice
        guard total > 0 else { return 0 }
        return min(100.0, max(0.0, Double(dUser + dSys + dNice) / Double(total) * 100.0))
    }
}

/// Inspects frontmost application using `NSWorkspace` with zero subprocess spawning.
public final class FrontmostAppDetector: @unchecked Sendable {
    public init() {}

    public func currentFrontmost(customKeywords: [String]) -> (name: String, bundleID: String, heavyMatch: String?) {
        let front = NSWorkspace.shared.frontmostApplication
        let name = front?.localizedName ?? ""
        let bundle = front?.bundleIdentifier ?? ""
        let matched = SmartModePolicyEngine.matchHeavyApp(
            frontmostName: name,
            frontmostBundleID: bundle,
            runningNamesAndBundles: [],
            customKeywords: customKeywords
        )
        return (name, bundle, matched)
    }
}

/// Manages `~/Library/LaunchAgents/org.asuscontrol.app.plist` so `ASUSControl.app`
/// starts silently in the menu bar on user GUI login.
public enum LoginLaunchAgentManager {
    public static let label = "org.asuscontrol.app"

    public static var plistURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/LaunchAgents", isDirectory: true)
            .appendingPathComponent("\(label).plist")
    }

    public static func isEnabled() -> Bool {
        FileManager.default.fileExists(atPath: plistURL.path)
    }

    public static func setEnabled(_ enabled: Bool) throws {
        let fm = FileManager.default
        if enabled {
            let dir = plistURL.deletingLastPathComponent()
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            let plist: [String: Any] = [
                "Label": label,
                "ProgramArguments": [
                    "/Applications/ASUSControl.app/Contents/MacOS/ASUSControlApp",
                    "--background"
                ],
                "RunAtLoad": true,
                "ProcessType": "Interactive",
                "LimitLoadToSessionType": "Aqua"
            ]
            let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
            try data.write(to: plistURL, options: .atomic)
        } else {
            if fm.fileExists(atPath: plistURL.path) {
                try fm.removeItem(at: plistURL)
            }
        }
    }
}

/// Detects whether macOS is currently locked, at the login window, or off-console.
public enum ScreenLockDetector {
    public static func isScreenLockedNow() -> Bool {
        guard let dict = CGSessionCopyCurrentDictionary() as? [String: Any] else {
            return true
        }
        if let locked = dict["CGSSessionScreenIsLocked"] as? Bool, locked { return true }
        if let lockedNum = dict["CGSSessionScreenIsLocked"] as? Int, lockedNum != 0 { return true }
        if let onConsole = dict["kCGSSessionOnConsoleKey"] as? Bool, !onConsole { return true }
        if let onConsoleNum = dict["kCGSSessionOnConsoleKey"] as? Int, onConsoleNum == 0 { return true }
        return false
    }
}

/// Manages a system-level LaunchDaemon (`/Library/LaunchDaemons/org.asuscontrol.boot.plist`)
/// so battery charge limit (e.g. 80%) and login-screen lighting suppression take effect at boot
/// BEFORE the user logs in.
public enum BootProtectDaemonManager {
    public static let label = "org.asuscontrol.boot"
    public static let plistPath = "/Library/LaunchDaemons/org.asuscontrol.boot.plist"
    public static let helperDir = "/Library/Application Support/ASUSControl"
    public static let helperBinaryPath = "/Library/Application Support/ASUSControl/asusctld-boot"
    public static let sourceBinaryPath = "/Applications/ASUSControl.app/Contents/MacOS/asusctld"

    public static func isInstalled() -> Bool {
        let fm = FileManager.default
        return fm.fileExists(atPath: plistPath) && fm.isExecutableFile(atPath: helperBinaryPath)
    }

    public static func plistContent(configPath: String) -> String {
        """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <dict>
            <key>Label</key>
            <string>\(label)</string>
            <key>ProgramArguments</key>
            <array>
                <string>\(helperBinaryPath)</string>
                <string>--boot-apply</string>
                <string>\(configPath)</string>
            </array>
            <key>RunAtLoad</key>
            <true/>
            <key>StandardOutPath</key>
            <string>/var/log/asuscontrol-boot.log</string>
            <key>StandardErrorPath</key>
            <string>/var/log/asuscontrol-boot.log</string>
        </dict>
        </plist>
        """
    }

    public static func installCommand(configPath: String) -> String {
        let b64 = Data(plistContent(configPath: configPath).utf8).base64EncodedString()
        return """
        /bin/mkdir -p "\(helperDir)" && \
        /bin/cp -f "\(sourceBinaryPath)" "\(helperBinaryPath).tmp" && \
        /usr/sbin/chown root:wheel "\(helperBinaryPath).tmp" && \
        /bin/chmod 0755 "\(helperBinaryPath).tmp" && \
        /bin/mv -f "\(helperBinaryPath).tmp" "\(helperBinaryPath)" && \
        TMP=$(mktemp /tmp/asuscontrol-bootplist.XXXXXX) && \
        printf '%s' '\(b64)' | /usr/bin/base64 -D > "$TMP" && \
        /usr/sbin/chown root:wheel "$TMP" && \
        /bin/chmod 0644 "$TMP" && \
        /bin/mv -f "$TMP" "\(plistPath)" && \
        /bin/launchctl bootout "system/\(label)" 2>/dev/null || true; \
        /bin/launchctl bootstrap system "\(plistPath)"
        """
    }

    public static func removeCommand() -> String {
        """
        /bin/launchctl bootout "system/\(label)" 2>/dev/null || true; \
        /bin/rm -f "\(plistPath)" "\(helperBinaryPath)"
        """
    }

    @MainActor
    public static func installViaAdminPrompt(configPath: String = SettingsStore.shared.configFileURL.path) throws {
        let cmd = installCommand(configPath: configPath)
        try runAdminAppleScript(cmd)
    }

    @MainActor
    public static func removeViaAdminPrompt() throws {
        try runAdminAppleScript(removeCommand())
    }

    public static func installFromCLI(configPath: String = SettingsStore.shared.configFileURL.path) -> Int32 {
        let cmd = installCommand(configPath: configPath)
        if geteuid() == 0 {
            return runProcess("/bin/bash", arguments: ["-c", cmd])
        }
        return runProcess("/usr/bin/sudo", arguments: ["/bin/bash", "-c", cmd])
    }

    public static func removeFromCLI() -> Int32 {
        let cmd = removeCommand()
        if geteuid() == 0 {
            return runProcess("/bin/bash", arguments: ["-c", cmd])
        }
        return runProcess("/usr/bin/sudo", arguments: ["/bin/bash", "-c", cmd])
    }

    @MainActor
    private static func runAdminAppleScript(_ shellCmd: String) throws {
        let escaped = shellCmd
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        let source = "do shell script \"\(escaped)\" with administrator privileges"
        guard let script = NSAppleScript(source: source) else {
            throw NSError(domain: "BootProtectDaemonManager", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: "无法创建管理员授权脚本。"])
        }
        var errInfo: NSDictionary?
        script.executeAndReturnError(&errInfo)
        if let errInfo {
            let msg = (errInfo[NSAppleScript.errorMessage] as? String) ?? "管理员授权已取消或失败"
            throw NSError(domain: "BootProtectDaemonManager", code: 2,
                          userInfo: [NSLocalizedDescriptionKey: msg])
        }
    }
}

@discardableResult
private func runProcess(_ path: String, arguments: [String]) -> Int32 {
    let proc = Process()
    proc.executableURL = URL(fileURLWithPath: path)
    proc.arguments = arguments
    proc.standardOutput = FileHandle.nullDevice
    proc.standardError = FileHandle.nullDevice
    do {
        try proc.run()
        proc.waitUntilExit()
        return proc.terminationStatus
    } catch {
        return -1
    }
}
