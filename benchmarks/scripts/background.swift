// What the running Contextcrew uses, and whether its window was open.
//     swiftc benchmarks/scripts/background.swift -o /tmp/background && /tmp/background 300 > benchmarks/data/background.csv
import AppKit

guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: "io.github.nct0804.contextcrew").first else { exit(1) }
let pid = app.processIdentifier, length = Double(CommandLine.arguments.dropFirst().first ?? "60")!, began = Date()
setvbuf(stdout, nil, _IOLBF, 0)
var base = mach_timebase_info_data_t()
mach_timebase_info(&base)

func open() -> Bool {
    let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
    return windows.contains { $0[kCGWindowOwnerPID as String] as? pid_t == pid && (($0[kCGWindowBounds as String] as? [String: Double])?["Height"] ?? 0) > 150 }
}

print("seconds,cpu_seconds,memory_mb,window")
while true {
    var use = rusage_info_v4()
    let read = withUnsafeMutablePointer(to: &use) {
        $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V4, $0) }
    }
    guard read == 0 else { exit(1) }
    let now = Date().timeIntervalSince(began), cpu = Double(use.ri_user_time + use.ri_system_time) * Double(base.numer) / Double(base.denom) / 1e9
    print(String(format: "%.1f,%.3f,%.1f,%@", now, cpu, Double(use.ri_phys_footprint) / 1_048_576, open() ? "open" : "closed"))
    if now >= length { break }
    Thread.sleep(forTimeInterval: 2)
}
