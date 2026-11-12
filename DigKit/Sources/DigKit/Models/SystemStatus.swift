import Foundation

/// One sample from `mo status`.
///
/// Mole emits this as JSON whenever stdout is not a TTY — no `--json` flag
/// required — and `status --watch` streams one of these per interval as NDJSON.
public struct SystemStatus: Decodable, Sendable, Identifiable {
    public var id: String { collectedAt }

    public let collectedAt: String
    public let host: String
    public let platform: String
    public let uptime: String
    public let uptimeSeconds: Int
    public let procs: Int
    public let hardware: Hardware
    public let healthScore: Int
    public let healthScoreMsg: String
    public let cpu: CPU
    public let gpu: [GPU]
    public let memory: Memory
    public let disks: [Disk]
    public let trashSize: Int
    public let trashApprox: Bool
    public let diskIO: DiskIO
    public let network: [Network]
    public let networkHistory: NetworkHistory
    public let proxy: Proxy
    public let batteries: [Battery]
    public let thermal: Thermal
    public let sensors: [Sensor]?
    public let bluetooth: [BluetoothDevice]
    public let topProcesses: [TopProcess]
    public let processWatch: ProcessWatch
    public let processAlerts: [ProcessAlert]

    enum CodingKeys: String, CodingKey {
        case collectedAt = "collected_at", host, platform, uptime
        case uptimeSeconds = "uptime_seconds", procs, hardware
        case healthScore = "health_score", healthScoreMsg = "health_score_msg"
        case cpu, gpu, memory, disks
        case trashSize = "trash_size", trashApprox = "trash_approx"
        case diskIO = "disk_io", network, networkHistory = "network_history"
        case proxy, batteries, thermal, sensors, bluetooth
        case topProcesses = "top_processes", processWatch = "process_watch"
        case processAlerts = "process_alerts"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        collectedAt = c.v(.collectedAt, "")
        host = c.v(.host, "")
        platform = c.v(.platform, "")
        uptime = c.v(.uptime, "")
        uptimeSeconds = c.v(.uptimeSeconds, 0)
        procs = c.v(.procs, 0)
        hardware = c.v(.hardware, Hardware())
        healthScore = c.v(.healthScore, 0)
        healthScoreMsg = c.v(.healthScoreMsg, "")
        cpu = c.v(.cpu, CPU())
        gpu = c.v(.gpu, [])
        memory = c.v(.memory, Memory())
        disks = c.v(.disks, [])
        trashSize = c.v(.trashSize, 0)
        trashApprox = c.v(.trashApprox, false)
        diskIO = c.v(.diskIO, DiskIO())
        network = c.v(.network, [])
        networkHistory = c.v(.networkHistory, NetworkHistory())
        proxy = c.v(.proxy, Proxy())
        batteries = c.v(.batteries, [])
        thermal = c.v(.thermal, Thermal())
        sensors = c.v(.sensors)
        bluetooth = c.v(.bluetooth, [])
        topProcesses = c.v(.topProcesses, [])
        processWatch = c.v(.processWatch, ProcessWatch())
        processAlerts = c.v(.processAlerts, [])
    }
}

// MARK: - Nested types

extension SystemStatus {
    public struct Hardware: Decodable, Sendable {
        public var model = "", cpuModel = "", totalRAM = ""
        public var diskSize = "", osVersion = "", refreshRate = ""

        enum CodingKeys: String, CodingKey {
            case model, cpuModel = "cpu_model", totalRAM = "total_ram"
            case diskSize = "disk_size", osVersion = "os_version", refreshRate = "refresh_rate"
        }
        public init() {}
        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            model = c.v(.model, ""); cpuModel = c.v(.cpuModel, "")
            totalRAM = c.v(.totalRAM, ""); diskSize = c.v(.diskSize, "")
            osVersion = c.v(.osVersion, ""); refreshRate = c.v(.refreshRate, "")
        }
    }

    public struct CPU: Decodable, Sendable {
        public var usage = 0.0
        public var perCore: [Double] = []
        public var perCoreEstimated = false
        public var load1 = 0.0, load5 = 0.0, load15 = 0.0
        public var coreCount = 0, logicalCPU = 0, pCoreCount = 0, eCoreCount = 0

        enum CodingKeys: String, CodingKey {
            case usage, perCore = "per_core", perCoreEstimated = "per_core_estimated"
            case load1, load5, load15
            case coreCount = "core_count", logicalCPU = "logical_cpu"
            case pCoreCount = "p_core_count", eCoreCount = "e_core_count"
        }
        public init() {}
        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            usage = c.v(.usage, 0); perCore = c.v(.perCore, [])
            perCoreEstimated = c.v(.perCoreEstimated, false)
            load1 = c.v(.load1, 0); load5 = c.v(.load5, 0); load15 = c.v(.load15, 0)
            coreCount = c.v(.coreCount, 0); logicalCPU = c.v(.logicalCPU, 0)
            pCoreCount = c.v(.pCoreCount, 0); eCoreCount = c.v(.eCoreCount, 0)
        }
    }

    public struct GPU: Decodable, Sendable, Identifiable {
        public var id: String { name }
        public var name = "", note = ""
        public var usage = 0, memoryUsed = 0, memoryTotal = 0, coreCount = 0

        enum CodingKeys: String, CodingKey {
            case name, note, usage
            case memoryUsed = "memory_used", memoryTotal = "memory_total"
            case coreCount = "core_count"
        }
        public init() {}
        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            name = c.v(.name, ""); note = c.v(.note, ""); usage = c.v(.usage, 0)
            memoryUsed = c.v(.memoryUsed, 0); memoryTotal = c.v(.memoryTotal, 0)
            coreCount = c.v(.coreCount, 0)
        }
        /// Apple Silicon reports `-1` when per-GPU utilisation is unavailable.
        public var hasUsage: Bool { usage >= 0 }
    }

    public struct Memory: Decodable, Sendable {
        public var used = 0, total = 0, available = 0
        public var usedPercent = 0.0
        public var swapUsed = 0, swapTotal = 0, cached = 0
        public var pressure = ""

        enum CodingKeys: String, CodingKey {
            case used, total, available, usedPercent = "used_percent"
            case swapUsed = "swap_used", swapTotal = "swap_total", cached, pressure
        }
        public init() {}
        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            used = c.v(.used, 0); total = c.v(.total, 0); available = c.v(.available, 0)
            usedPercent = c.v(.usedPercent, 0)
            swapUsed = c.v(.swapUsed, 0); swapTotal = c.v(.swapTotal, 0)
            cached = c.v(.cached, 0); pressure = c.v(.pressure, "")
        }
    }

    public struct Disk: Decodable, Sendable, Identifiable {
        public var id: String { mount }
        public var mount = "", device = "", fstype = "", smartStatus = ""
        public var used = 0, total = 0
        public var usedPercent = 0.0
        public var external = false

        enum CodingKeys: String, CodingKey {
            case mount, device, used, total, usedPercent = "used_percent"
            case fstype, external, smartStatus = "smart_status"
        }
        public init() {}
        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            mount = c.v(.mount, ""); device = c.v(.device, "")
            used = c.v(.used, 0); total = c.v(.total, 0)
            usedPercent = c.v(.usedPercent, 0); fstype = c.v(.fstype, "")
            external = c.v(.external, false); smartStatus = c.v(.smartStatus, "")
        }
        public var free: Int { max(0, total - used) }
    }

    public struct DiskIO: Decodable, Sendable {
        public var readRate = 0, writeRate = 0
        enum CodingKeys: String, CodingKey {
            case readRate = "read_rate", writeRate = "write_rate"
        }
        public init() {}
        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            readRate = c.v(.readRate, 0); writeRate = c.v(.writeRate, 0)
        }
    }

    public struct Network: Decodable, Sendable, Identifiable {
        public var id: String { name }
        public var name = "", ip = ""
        public var rxRateMBs = 0.0, txRateMBs = 0.0
        enum CodingKeys: String, CodingKey {
            case name, ip, rxRateMBs = "rx_rate_mbs", txRateMBs = "tx_rate_mbs"
        }
        public init() {}
        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            name = c.v(.name, ""); ip = c.v(.ip, "")
            rxRateMBs = c.v(.rxRateMBs, 0); txRateMBs = c.v(.txRateMBs, 0)
        }
    }

    public struct NetworkHistory: Decodable, Sendable {
        public var rxHistory: [Double] = [], txHistory: [Double] = []
        enum CodingKeys: String, CodingKey {
            case rxHistory = "rx_history", txHistory = "tx_history"
        }
        public init() {}
        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            rxHistory = c.v(.rxHistory, []); txHistory = c.v(.txHistory, [])
        }
    }

    public struct Proxy: Decodable, Sendable {
        public var enabled = false, type = "", host = ""
        public init() {}
        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            enabled = c.v(.enabled, false); type = c.v(.type, ""); host = c.v(.host, "")
        }
        enum CodingKeys: String, CodingKey { case enabled, type, host }
    }

    public struct Battery: Decodable, Sendable {
        public var percent = 0, cycleCount = 0, capacity = 0
        public var status = "", timeLeft = "", health = ""
        enum CodingKeys: String, CodingKey {
            case percent, status, timeLeft = "time_left", health
            case cycleCount = "cycle_count", capacity
        }
        public init() {}
        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            percent = c.v(.percent, 0); status = c.v(.status, "")
            timeLeft = c.v(.timeLeft, ""); health = c.v(.health, "")
            cycleCount = c.v(.cycleCount, 0); capacity = c.v(.capacity, 0)
        }
    }

    public struct Thermal: Decodable, Sendable {
        public var cpuTemp = 0, gpuTemp = 0, batteryTemp = 0
        public var fanSpeed = 0, fanCount = 0
        public var systemPower = 0, adapterPower = 0
        public var batteryPower = 0.0

        enum CodingKeys: String, CodingKey {
            case cpuTemp = "cpu_temp", gpuTemp = "gpu_temp", batteryTemp = "battery_temp"
            case fanSpeed = "fan_speed", fanCount = "fan_count"
            case systemPower = "system_power", adapterPower = "adapter_power"
            case batteryPower = "battery_power"
        }
        public init() {}
        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            cpuTemp = c.v(.cpuTemp, 0); gpuTemp = c.v(.gpuTemp, 0)
            batteryTemp = c.v(.batteryTemp, 0); fanSpeed = c.v(.fanSpeed, 0)
            fanCount = c.v(.fanCount, 0); systemPower = c.v(.systemPower, 0)
            adapterPower = c.v(.adapterPower, 0); batteryPower = c.v(.batteryPower, 0)
        }
        /// Fanless Macs (MacBook Air) report zero fans — hide the tile entirely.
        public var hasFans: Bool { fanCount > 0 }
    }

    public struct Sensor: Decodable, Sendable {
        public var name = "", value = 0.0, unit = ""
        public init() {}
        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            name = c.v(.name, ""); value = c.v(.value, 0); unit = c.v(.unit, "")
        }
        enum CodingKeys: String, CodingKey { case name, value, unit }
    }

    public struct BluetoothDevice: Decodable, Sendable, Identifiable {
        public var id: String { name }
        public var name = "", battery = ""
        public var connected = false
        public init() {}
        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            name = c.v(.name, ""); battery = c.v(.battery, "")
            connected = c.v(.connected, false)
        }
        enum CodingKeys: String, CodingKey { case name, connected, battery }
    }

    public struct TopProcess: Decodable, Sendable, Identifiable {
        public var id: Int { pid }
        public var pid = 0, ppid = 0, memoryBytes = 0
        public var name = "", command = ""
        public var cpu = 0.0, memory = 0.0

        enum CodingKeys: String, CodingKey {
            case pid, ppid, name, command, cpu, memory, memoryBytes = "memory_bytes"
        }
        public init() {}
        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            pid = c.v(.pid, 0); ppid = c.v(.ppid, 0)
            name = c.v(.name, ""); command = c.v(.command, "")
            cpu = c.v(.cpu, 0); memory = c.v(.memory, 0)
            memoryBytes = c.v(.memoryBytes, 0)
        }
    }

    public struct ProcessWatch: Decodable, Sendable {
        public var enabled = false
        public var cpuThreshold = 0
        public var window = ""
        enum CodingKeys: String, CodingKey {
            case enabled, cpuThreshold = "cpu_threshold", window
        }
        public init() {}
        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            enabled = c.v(.enabled, false); cpuThreshold = c.v(.cpuThreshold, 0)
            window = c.v(.window, "")
        }
    }

    /// A process Mole has seen above its CPU threshold for its whole window.
    /// Fields follow Mole 1.71's `main.ProcessAlert`.
    public struct ProcessAlert: Decodable, Sendable, Identifiable {
        public var id: Int { pid }
        public var pid = 0
        public var name = "", command = ""
        public var cpu = 0.0, threshold = 0.0
        /// Go duration string, e.g. "5m0s".
        public var window = ""
        public var triggeredAt = ""
        /// "active" while the process is still over the threshold.
        public var status = ""
        public init() {}
        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            pid = c.v(.pid, 0); name = c.v(.name, ""); command = c.v(.command, "")
            cpu = c.v(.cpu, 0); threshold = c.v(.threshold, 0); window = c.v(.window, "")
            triggeredAt = c.v(.triggeredAt, ""); status = c.v(.status, "")
        }
        enum CodingKeys: String, CodingKey {
            case pid, name, command, cpu, threshold, window, status
            case triggeredAt = "triggered_at"
        }
        /// Older releases sent no status; treat an alert without one as active.
        public var isActive: Bool { status.isEmpty || status == "active" }
    }
}
