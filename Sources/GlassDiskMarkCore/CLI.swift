import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

/// Modo terminal: `--cli [--dir ruta] [--size MiB] [--duration s] [--runs n] [--preset default|nvme|macos16k] [--report]`
public enum CLI {
    public static let usage = """
    Uso: glassdiskmark-cli [opciones]   (o GlassDiskMark --cli [opciones])

      --dir RUTA        Dónde crear el archivo de prueba (por defecto: \(defaultTestDirectory().path))
      --size MiB        Tamaño del archivo de prueba (1024)
      --duration S      Segundos por prueba (5)
      --runs N          Pasadas por prueba; se queda la mejor (1)
      --preset P        default | nvme | macos16k (nvme)
      --report          Informe completo, en el mismo formato que Copy
      --help            Esta ayuda
    """

    public static func run(_ args: [String]) -> Int32 {
        if args.contains("--help") || args.contains("-h") {
            print(usage)
            return 0
        }
        func value(_ name: String) -> String? {
            guard let index = args.firstIndex(of: name), args.indices.contains(index + 1) else { return nil }
            return args[index + 1]
        }
        let directory = value("--dir").map { URL(fileURLWithPath: $0, isDirectory: true) } ?? defaultTestDirectory()
        let sizeMiB = Int(value("--size") ?? "") ?? 1024
        let duration = Double(value("--duration") ?? "") ?? 5
        let runs = Int(value("--runs") ?? "") ?? 1
        let preset = value("--preset").flatMap(Preset.init(cliName:)) ?? .nvme

        let removed = DiskBenchmark.removeOrphans(in: [directory])
        if removed.files > 0 {
            fputs("Borrados \(removed.files) archivo(s) de prueba huérfanos (\(formatBytes(removed.bytes)))\n", stderr)
        }

        let token = CancelToken()
        let bench = DiskBenchmark(
            config: BenchConfig(directory: directory, fileSize: sizeMiB << 20, duration: duration, runs: runs),
            cancel: token
        )
        defer { bench.cleanup() }
        let interrupt = stopOnInterrupt(token)
        defer { interrupt?.cancel() }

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
                    fflush(stdout)
                }
            }
            if report {
                print(makeReport(specs: preset.specs, results: { results[CellKey(row: $0, write: $1)] },
                                 profile: preset.rawValue, sizeMiB: sizeMiB, runs: runs, target: directory.path,
                                 drive: DriveInfo.forPath(directory.path)?.description,
                                 duration: duration, interval: 0, date: Date(), comment: ""), terminator: "")
            }
        } catch BenchError.cancelled {
            fputs("Detenido.\n", stderr)
            return 130
        } catch {
            fputs("Error: \(error.localizedDescription)\n", stderr)
            return 1
        }
        return 0
    }

    /// Con Ctrl+C detiene la prueba en curso, para que el archivo de prueba se borre al salir.
    private static func stopOnInterrupt(_ token: CancelToken) -> DispatchSourceSignal? {
#if os(Windows)
        return nil
#else
        signal(SIGINT, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: SIGINT, queue: .global())
        source.setEventHandler { token.cancel() }
        source.resume()
        return source
#endif
    }
}
