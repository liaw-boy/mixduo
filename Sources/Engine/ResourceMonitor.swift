import Darwin
import Foundation

/// Process-level resource profiler using Darwin Mach task APIs.
public enum ResourceMonitor: Sendable {
    private static let MACH_TASK_BASIC_INFO_COUNT = mach_msg_type_number_t(
        MemoryLayout<mach_task_basic_info>.size / MemoryLayout<natural_t>.size
    )

    /// Returns the current resident memory (RSS) of the process in bytes.
    public static func currentResidentMemoryBytes() -> UInt64 {
        var info = mach_task_basic_info()
        var count = MACH_TASK_BASIC_INFO_COUNT
        let kerr = withUnsafeMutablePointer(to: &info) { infoPtr in
            infoPtr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { intPtr in
                task_info(
                    mach_task_self_,
                    task_flavor_t(MACH_TASK_BASIC_INFO),
                    intPtr,
                    &count
                )
            }
        }
        guard kerr == KERN_SUCCESS else {
            return 0
        }
        return UInt64(info.resident_size)
    }

    /// Returns the current resident memory (RSS) of the process in megabytes (MB).
    public static func currentResidentMemoryMB() -> Double {
        let bytes = currentResidentMemoryBytes()
        return Double(bytes) / (1024.0 * 1024.0)
    }
}
