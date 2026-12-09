import Foundation
import IOKit
import Darwin

/// Live CPU utilization breakdown sampled via Mach `host_processor_info`.
public struct CPUUsageBreakdown: Codable, Equatable, Sendable {
    public let totalPercent: Double
    public let userPercent: Double
    public let systemPercent: Double
    public let idlePercent: Double

    public init(totalPercent: Double = 0, userPercent: Double = 0, systemPercent: Double = 0, idlePercent: Double = 100) {
        self.totalPercent = totalPercent
        self.userPercent = userPercent
        self.systemPercent = systemPercent
        self.idlePercent = idlePercent
    }
}

/// Live RAM & swap metrics sampled via Mach `host_statistics64` and `sysctlbyname`.
public struct MemoryUsageSnapshot: Codable, Equatable, Sendable {
    public let totalGB: Double
    public let usedGB: Double
    public let activeGB: Double
    public let wiredGB: Double
    public let compressedGB: Double
    public let usedPercent: Double
    public let swapUsedMB: Double

    public init(
        totalGB: Double = 0,
        usedGB: Double = 0,
        activeGB: Double = 0,
        wiredGB: Double = 0,
        compressedGB: Double = 0,
        usedPercent: Double = 0,
        swapUsedMB: Double = 0
    ) {
        self.totalGB = totalGB
        self.usedGB = usedGB
        self.activeGB = activeGB
        self.wiredGB = wiredGB
        self.compressedGB = compressedGB
        self.usedPercent = usedPercent
        self.swapUsedMB = swapUsedMB
    }
}

/// Live NVIDIA GPU metrics published in IORegistry (`NVRM` -> `PerformanceStatistics`).
public struct GPUTelemetrySnapshot: Codable, Equatable, Sendable {
    public let coreUtilizationPercent: Int?
    public let memoryUtilizationPercent: Int?
    public let videoDecodePercent: Int?
    public let videoEnginePercent: Int?
    public let deviceUtilizationPercent: Int?
    public let temperatureCelsius: Int?
    public let vramTotalMB: Int?

    public init(
        coreUtilizationPercent: Int? = nil,
        memoryUtilizationPercent: Int? = nil,
        videoDecodePercent: Int? = nil,
        videoEnginePercent: Int? = nil,
        deviceUtilizationPercent: Int? = nil,
        temperatureCelsius: Int? = nil,
        vramTotalMB: Int? = nil
    ) {
        self.coreUtilizationPercent = coreUtilizationPercent
        self.memoryUtilizationPercent = memoryUtilizationPercent
        self.videoDecodePercent = videoDecodePercent
        self.videoEnginePercent = videoEnginePercent
        self.deviceUtilizationPercent = deviceUtilizationPercent
        self.temperatureCelsius = temperatureCelsius
        self.vramTotalMB = vramTotalMB
    }
}

/// Network throughput (bytes/sec) across active physical `en*` interfaces.
public struct NetworkThroughputSnapshot: Codable, Equatable, Sendable {
    public let rxBytesPerSec: Double
    public let txBytesPerSec: Double

    public init(rxBytesPerSec: Double = 0, txBytesPerSec: Double = 0) {
        self.rxBytesPerSec = rxBytesPerSec
        self.txBytesPerSec = txBytesPerSec
    }
}

/// One top resource-consuming process entry (analogous to Windows Task Manager top list).
public struct TopProcessEntry: Codable, Equatable, Sendable, Identifiable {
    public var id: Int32 { pid }
    public let pid: Int32
    public let cpuPercent: Double
    public let rssMB: Double
    public let name: String

    public init(pid: Int32, cpuPercent: Double, rssMB: Double, name: String) {
        self.pid = pid
        self.cpuPercent = cpuPercent
        self.rssMB = rssMB
        self.name = name
    }
}

/// Combined live system resource snapshot for `MenuBarView` and `DashboardView`.
public struct SystemResourceSnapshot: Codable, Equatable, Sendable {
    public let cpu: CPUUsageBreakdown
    public let memory: MemoryUsageSnapshot
    public let gpu: GPUTelemetrySnapshot
    public let network: NetworkThroughputSnapshot
    public let topProcesses: [TopProcessEntry]

    public init(
        cpu: CPUUsageBreakdown = CPUUsageBreakdown(),
        memory: MemoryUsageSnapshot = MemoryUsageSnapshot(),
        gpu: GPUTelemetrySnapshot = GPUTelemetrySnapshot(),
        network: NetworkThroughputSnapshot = NetworkThroughputSnapshot(),
        topProcesses: [TopProcessEntry] = []
    ) {
        self.cpu = cpu
        self.memory = memory
        self.gpu = gpu
        self.network = network
        self.topProcesses = topProcesses
    }
}

/// Thread-safe sampler collecting CPU, RAM, NVRM GPU telemetry, network throughput, and top processes.
public final class SystemResourceMonitor: @unchecked Sendable {
    private let lock = NSLock()
    private var prevUser: UInt64 = 0
    private var prevSystem: UInt64 = 0
    private var prevIdle: UInt64 = 0
    private var prevNice: UInt64 = 0
    private var hasPrevCPU = false

    private var prevRxBytes: UInt64 = 0
    private var prevTxBytes: UInt64 = 0
    private var prevNetTime: Date?

    public init() {}

    public func sample(includeTopProcesses: Bool = true) -> SystemResourceSnapshot {
        let cpu = sampleCPU()
        let mem = sampleMemory()
        let gpu = sampleNVRMGPU()
        let net = sampleNetworkThroughput()
        let procs = includeTopProcesses ? sampleTopProcesses(limit: 5) : []
        return SystemResourceSnapshot(cpu: cpu, memory: mem, gpu: gpu, network: net, topProcesses: procs)
    }

    public func sampleCPU() -> CPUUsageBreakdown {
        var numCPUs: natural_t = 0
        var cpuInfo: processor_info_array_t?
        var numCpuInfo: mach_msg_type_number_t = 0
        let kr = host_processor_info(mach_host_self(), PROCESSOR_CPU_LOAD_INFO, &numCPUs, &cpuInfo, &numCpuInfo)
        guard kr == KERN_SUCCESS, let cpuInfo else { return CPUUsageBreakdown() }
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

        lock.lock()
        defer {
            prevUser = user
            prevSystem = system
            prevIdle = idle
            prevNice = nice
            hasPrevCPU = true
            lock.unlock()
        }

        guard hasPrevCPU else { return CPUUsageBreakdown() }
        let dUser = user &- prevUser
        let dSys  = system &- prevSystem
        let dIdle = idle &- prevIdle
        let dNice = nice &- prevNice
        let total = dUser + dSys + dIdle + dNice
        guard total > 0 else { return CPUUsageBreakdown() }

        let uPct = Double(dUser + dNice) / Double(total) * 100.0
        let sPct = Double(dSys) / Double(total) * 100.0
        let iPct = Double(dIdle) / Double(total) * 100.0
        let busy = min(100.0, max(0.0, uPct + sPct))
        return CPUUsageBreakdown(totalPercent: busy, userPercent: uPct, systemPercent: sPct, idlePercent: iPct)
    }

    public func sampleMemory() -> MemoryUsageSnapshot {
        let totalBytes = Double(ProcessInfo.processInfo.physicalMemory)
        let totalGB = totalBytes / 1_073_741_824.0

        var vmStats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.stride / MemoryLayout<integer_t>.stride)
        var pageSize: vm_size_t = 4096
        host_page_size(mach_host_self(), &pageSize)

        let kr = withUnsafeMutablePointer(to: &vmStats) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { intPtr in
                host_statistics64(mach_host_self(), HOST_VM_INFO64, intPtr, &count)
            }
        }
        guard kr == KERN_SUCCESS, totalBytes > 0 else {
            return MemoryUsageSnapshot(totalGB: totalGB)
        }

        let ps = Double(pageSize)
        let activeBytes = Double(vmStats.active_count) * ps
        let wiredBytes = Double(vmStats.wire_count) * ps
        let compressedBytes = Double(vmStats.compressor_page_count) * ps
        let usedBytes = activeBytes + wiredBytes + compressedBytes
        let usedPct = min(100.0, max(0.0, (usedBytes / totalBytes) * 100.0))

        var swap = xsw_usage()
        var swapSize = MemoryLayout<xsw_usage>.stride
        var swapUsedMB = 0.0
        if sysctlbyname("vm.swapusage", &swap, &swapSize, nil, 0) == 0 {
            swapUsedMB = Double(swap.xsu_used) / 1_048_576.0
        }

        return MemoryUsageSnapshot(
            totalGB: totalGB,
            usedGB: usedBytes / 1_073_741_824.0,
            activeGB: activeBytes / 1_073_741_824.0,
            wiredGB: wiredBytes / 1_073_741_824.0,
            compressedGB: compressedBytes / 1_073_741_824.0,
            usedPercent: usedPct,
            swapUsedMB: swapUsedMB
        )
    }

    /// Reads real-time GPU utilization & temperature from IORegistry (`IOAccelerator` & `NVRM`).
    public func sampleNVRMGPU() -> GPUTelemetrySnapshot {
        var corePct: Int?
        var memPct: Int?
        var decPct: Int?
        var vidPct: Int?
        var devPct: Int?
        var tempC: Int?
        var vramMB: Int?

        let nvrmMatch = IOServiceMatching("NVRM")
        var nvrmIter: io_iterator_t = 0
        if IOServiceGetMatchingServices(kIOMainPortDefault, nvrmMatch, &nvrmIter) == KERN_SUCCESS {
            defer { IOObjectRelease(nvrmIter) }
            var service = IOIteratorNext(nvrmIter)
            while service != 0 {
                defer { IOObjectRelease(service); service = IOIteratorNext(nvrmIter) }
                if let profile = IORegistryEntryCreateCFProperty(service, "nvrm-gpu-profile" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? [String: Any],
                   let mb = intValue(profile["vram-mb"]) {
                    vramMB = mb
                }
            }
        }

        let accelMatch = IOServiceMatching("IOAccelerator")
        var accelIter: io_iterator_t = 0
        if IOServiceGetMatchingServices(kIOMainPortDefault, accelMatch, &accelIter) == KERN_SUCCESS {
            defer { IOObjectRelease(accelIter) }
            var service = IOIteratorNext(accelIter)
            while service != 0 {
                defer { IOObjectRelease(service); service = IOIteratorNext(accelIter) }
                if let perf = IORegistryEntryCreateCFProperty(service, "PerformanceStatistics" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? [String: Any],
                   perf["GPU Core Utilization %"] != nil || perf["Temperature(C)"] != nil {
                    corePct = intValue(perf["GPU Core Utilization %"]) ?? corePct
                    memPct  = intValue(perf["GPU Memory Utilization %"]) ?? memPct
                    decPct  = intValue(perf["GPU Video Decode Utilization %"]) ?? decPct
                    vidPct  = intValue(perf["GPU Video Engine Utilization %"]) ?? vidPct
                    devPct  = intValue(perf["Device Utilization %"]) ?? devPct
                    tempC   = intValue(perf["Temperature(C)"]) ?? tempC
                }
            }
        }

        if vramMB == nil {
            let pciMatch = IOServiceMatching("IOPCIDevice")
            var pciIter: io_iterator_t = 0
            if IOServiceGetMatchingServices(kIOMainPortDefault, pciMatch, &pciIter) == KERN_SUCCESS {
                defer { IOObjectRelease(pciIter) }
                var obj = IOIteratorNext(pciIter)
                while obj != 0 {
                    defer { IOObjectRelease(obj); obj = IOIteratorNext(pciIter) }
                    if let cfVal = IORegistryEntryCreateCFProperty(obj, "VRAM,totalMB" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() {
                        if let mb = intValue(cfVal), mb < 12000 {
                            vramMB = mb
                            break
                        }
                    }
                }
            }
        }

        return GPUTelemetrySnapshot(
            coreUtilizationPercent: corePct,
            memoryUtilizationPercent: memPct,
            videoDecodePercent: decPct,
            videoEnginePercent: vidPct,
            deviceUtilizationPercent: devPct,
            temperatureCelsius: tempC,
            vramTotalMB: vramMB
        )
    }

    public func sampleNetworkThroughput() -> NetworkThroughputSnapshot {
        var ifaddrPtr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddrPtr) == 0, let first = ifaddrPtr else {
            return NetworkThroughputSnapshot()
        }
        defer { freeifaddrs(first) }

        var rxTotal: UInt64 = 0
        var txTotal: UInt64 = 0
        var ptr: UnsafeMutablePointer<ifaddrs>? = first
        while let cur = ptr {
            defer { ptr = cur.pointee.ifa_next }
            guard let addr = cur.pointee.ifa_addr,
                  addr.pointee.sa_family == UInt8(AF_LINK),
                  let namePtr = cur.pointee.ifa_name else { continue }
            let name = String(cString: namePtr)
            guard name.hasPrefix("en"), let data = cur.pointee.ifa_data else { continue }
            let ifData = data.assumingMemoryBound(to: if_data.self).pointee
            rxTotal &+= UInt64(ifData.ifi_ibytes)
            txTotal &+= UInt64(ifData.ifi_obytes)
        }

        let now = Date()
        lock.lock()
        defer {
            prevRxBytes = rxTotal
            prevTxBytes = txTotal
            prevNetTime = now
            lock.unlock()
        }

        guard let prevTime = prevNetTime else { return NetworkThroughputSnapshot() }
        let dt = now.timeIntervalSince(prevTime)
        guard dt > 0.1 else { return NetworkThroughputSnapshot() }
        let dRx = rxTotal >= prevRxBytes ? Double(rxTotal - prevRxBytes) : 0
        let dTx = txTotal >= prevTxBytes ? Double(txTotal - prevTxBytes) : 0
        return NetworkThroughputSnapshot(rxBytesPerSec: dRx / dt, txBytesPerSec: dTx / dt)
    }

    public func sampleTopProcesses(limit: Int = 5) -> [TopProcessEntry] {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/bin/ps")
        proc.arguments = ["-arcwwwxo", "pid=,%cpu=,rss=,comm="]
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = FileHandle.nullDevice
        do {
            try proc.run()
        } catch {
            return []
        }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        proc.waitUntilExit()
        guard proc.terminationStatus == 0, let text = String(data: data, encoding: .utf8) else {
            return []
        }

        var results: [TopProcessEntry] = []
        for rawLine in text.split(separator: "\n") {
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty else { continue }
            // Columns: PID %CPU RSS COMM (COMM may contain spaces)
            let parts = trimmed.split(maxSplits: 3, omittingEmptySubsequences: true, whereSeparator: { $0 == " " || $0 == "\t" })
            guard parts.count == 4,
                  let pid = Int32(parts[0]),
                  let cpu = Double(parts[1]),
                  let rssKB = Double(parts[2]) else { continue }
            let fullCmd = String(parts[3])
            let shortName = (fullCmd as NSString).lastPathComponent
            if shortName == "ps" { continue }
            results.append(TopProcessEntry(pid: pid, cpuPercent: cpu, rssMB: rssKB / 1024.0, name: shortName))
            if results.count >= limit { break }
        }
        return results
    }

    private func intValue(_ any: Any?) -> Int? {
        if let i = any as? Int { return i }
        if let u = any as? UInt64 { return Int(u) }
        if let n = any as? NSNumber { return n.intValue }
        return nil
    }
}
