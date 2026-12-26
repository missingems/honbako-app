#if DEBUG
import Foundation
import QuartzCore

@MainActor
enum HonbakoLoadProbe {
    static let isOn = UserDefaults.standard.bool(forKey: "HonbakoLoadProbe")
    private static var origin = processStart
    private static var originWork = 0.0
    private static var seen: Set<String> = []

    static var mainThreadWork: Double { Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)) / 1_000_000 }
    static var processWork: Double { Double(clock_gettime_nsec_np(CLOCK_PROCESS_CPUTIME_ID)) / 1_000_000 }

    private static let processStart: CFTimeInterval = {
        var info = kinfo_proc(), size = MemoryLayout<kinfo_proc>.stride
        var name: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()]
        guard sysctl(&name, 4, &info, &size, nil, 0) == 0 else { return CACurrentMediaTime() }
        let began = info.kp_proc.p_starttime
        let age = Date().timeIntervalSince1970 - (Double(began.tv_sec) + Double(began.tv_usec) / 1_000_000)
        return CACurrentMediaTime() - age
    }()

    static func begin(_ name: String) {
        guard isOn else { return }
        origin = CACurrentMediaTime()
        originWork = mainThreadWork
        seen = []
        covers = 0
        write("BEGIN \(name)")
    }

    static func mark(_ name: String) {
        guard isOn, seen.insert(name).inserted else { return }
        write(String(format: "%@ %.0f %.0f", name, (CACurrentMediaTime() - origin) * 1000, mainThreadWork - originWork))
    }

    private static var covers = 0

    static func coverShown() {
        covers += 1
        if [1, 6, 12].contains(covers) { mark("cover\(covers)") }
    }

    private static func write(_ line: String) {
        print("LOAD \(line)")
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("load-probe.txt")
        guard let data = (line + "\n").data(using: .utf8) else { return }
        if let handle = try? FileHandle(forWritingTo: url) {
            handle.seekToEndOfFile()
            handle.write(data)
            try? handle.close()
        } else {
            try? data.write(to: url)
        }
    }
}
#endif
