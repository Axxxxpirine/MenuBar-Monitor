import Darwin
import Foundation

/// Charge globale à partir des compteurs du noyau : peu coûteux, appelable toutes les quelques secondes.
public final class LoadSampler: @unchecked Sendable {
    private var previousTicks: (busy: UInt64, total: UInt64)?
    private let lock = NSLock()

    public init() {}

    public func sample() -> SystemLoad {
        lock.lock()
        defer { lock.unlock() }
        return SystemLoad(cpu: cpuUsage(), memUsed: memoryUsed(), pressure: memoryPressure())
    }

    /// Part du temps CPU occupé depuis l'appel précédent (au premier appel : depuis le démarrage).
    private func cpuUsage() -> Double {
        var info = host_cpu_load_info()
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return 0 }
        let user = UInt64(info.cpu_ticks.0), system = UInt64(info.cpu_ticks.1)
        let idle = UInt64(info.cpu_ticks.2), nice = UInt64(info.cpu_ticks.3)
        let busy = user + system + nice
        let total = busy + idle
        defer { previousTicks = (busy, total) }
        guard let previous = previousTicks, total > previous.total else {
            return total > 0 ? Double(busy) / Double(total) : 0
        }
        return min(1, Double(busy - previous.busy) / Double(total - previous.total))
    }

    /// Mémoire utilisée comme dans le Moniteur d'activité : mémoire des apps + câblée + compressée.
    private func memoryUsed() -> Double {
        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &stats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return 0 }
        let page = UInt64(vm_kernel_page_size)
        let app = UInt64(stats.internal_page_count) - min(UInt64(stats.purgeable_count), UInt64(stats.internal_page_count))
        let used = (app + UInt64(stats.wire_count) + UInt64(stats.compressor_page_count)) * page
        let total = ProcessInfo.processInfo.physicalMemory
        return total > 0 ? min(1, Double(used) / Double(total)) : 0
    }

    private func memoryPressure() -> Pressure {
        var level: Int32 = 0
        var size = MemoryLayout<Int32>.size
        guard sysctlbyname("kern.memorystatus_vm_pressure_level", &level, &size, nil, 0) == 0 else { return .normal }
        switch level {
        case 4: return .critical
        case 2: return .warning
        default: return .normal
        }
    }
}
