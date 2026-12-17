import Darwin
import Foundation

public enum MemoryPressure: String, Sendable {
    case normal = "Normal"
    case warning = "Warning"
    case critical = "Critical"
    case unknown = "Unknown"

    public init(kernelValue: Int32) {
        // The sysctl returns the XNU notification mask (1, 2, 4).
        switch kernelValue {
        case 1: self = .normal
        case 2: self = .warning
        case 4: self = .critical
        default: self = .unknown
        }
    }
}

public struct SystemMemory: Sendable {
    public let total: UInt64
    public let used: UInt64?
    public let pressure: MemoryPressure
}

public enum MemoryMonitor {
    public static func read() -> SystemMemory {
        let total = ProcessInfo.processInfo.physicalMemory
        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }

        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size)
        let status = withUnsafeMutablePointer(to: &stats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(host, HOST_VM_INFO64, $0, &count)
            }
        }
        var pageSize: vm_size_t = 0
        let pageStatus = host_page_size(host, &pageSize)
        let pages = UInt64(stats.active_count) + UInt64(stats.wire_count) + UInt64(stats.compressor_page_count)

        var pressure: Int32 = 0
        var length = MemoryLayout.size(ofValue: pressure)
        let pressureStatus = sysctlbyname("kern.memorystatus_vm_pressure_level", &pressure, &length, nil, 0)
        return SystemMemory(
            total: total,
            used: status == KERN_SUCCESS && pageStatus == KERN_SUCCESS ? min(total, pages * UInt64(pageSize)) : nil,
            pressure: pressureStatus == 0 ? MemoryPressure(kernelValue: pressure) : .unknown
        )
    }

    static func footprint(pid: pid_t, fallbackRSS: UInt64) -> (bytes: UInt64, isRSS: Bool) {
        var usage = rusage_info_v4()
        let status = withUnsafeMutablePointer(to: &usage) {
            $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                proc_pid_rusage(pid, RUSAGE_INFO_V4, $0)
            }
        }
        return status == 0 ? (usage.ri_phys_footprint, false) : (fallbackRSS, true)
    }

    public static func format(_ bytes: UInt64) -> String {
        let gigabytes = Double(bytes) / 1_000_000_000
        return gigabytes.formatted(.number.precision(.fractionLength(1))) + " GB"
    }
}
