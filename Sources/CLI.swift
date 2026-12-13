import Foundation

/// Modo terminal: `GlassDiskMark --cli [--dir ruta] [--size MiB] [--duration s] [--runs n] [--preset default|nvme|macos16k] [--report]`
enum CLI {
    static func run(_ args: [String]) -> Int32 {
        func value(_ name: String) -> String? {
            guard let index = args.firstIndex(of: name), args.indices.contains(index + 1) else { return nil }
            return args[index + 1]
        }
        let directory = URL(fileURLWithPath: value("--dir") ?? NSTemporaryDirectory())
        let sizeMiB = Int(value("--size") ?? "") ?? 1024
        let duration = Double(value("--duration") ?? "") ?? 5
        let runs = Int(value("--runs") ?? "") ?? 1
        let preset: Preset
        switch value("--preset") {
        case "default": preset = .standard
        case "macos16k": preset = .macOS16K
        default: preset = .nvme
        }

        let removed = DiskBenchmark.removeOrphans(in: [directory])
        if removed.files > 0 {
            fputs("Borrados \(removed.files) archivo(s) de prueba huérfanos (\(formatBytes(removed.bytes)))\n", stderr)
        }

        let bench = DiskBenchmark(
            config: BenchConfig(directory: directory, fileSize: sizeMiB << 20, duration: duration, runs: runs),
            cancel: CancelToken()
        )
        defer { bench.cleanup() }

        let report = args.contains("--report")
        var results: [CellKey: TestResult] = [:]
        if !report { print("GlassDiskMark · \(preset.rawValue) · \(directory.path) · \(sizeMiB) MiB · \(duration) s × \(runs)") }
        do {
            try bench.prepare { _ in }
            for write in [false, true] {
                for (row, spec) in preset.specs.enumerated() {
                    let r = try bench.run(spec, write: write) { _, _ in }
                    results[CellKey(row: row, write: write)] = r
                    if report { continue }
                    let label = "\(write ? "Write" : "Read ") \(spec.title) \(spec.detail)"
                        .padding(toLength: 24, withPad: " ", startingAt: 0)
                    print(label + String(format: "%10.2f MB/s %11.0f IOPS %9.1f µs",
                                         r.megabytesPerSecond, r.iops, r.avgLatencyMicros))
                }
            }
            if report {
                print(makeReport(specs: preset.specs, results: { results[CellKey(row: $0, write: $1)] },
                                 profile: preset.rawValue, sizeMiB: sizeMiB, runs: runs, target: directory.path,
                                 drive: DriveInfo.forPath(directory.path)?.description,
                                 duration: duration, interval: 0, date: Date(), comment: ""), terminator: "")
            }
        } catch {
            fputs("Error: \(error.localizedDescription)\n", stderr)
            return 1
        }
        return 0
    }
}
