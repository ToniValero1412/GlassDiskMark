import SwiftUI
import AppKit

let appVersion = "0.3"
#if arch(arm64)
let appArch = "arm64"
#else
let appArch = "x64"
#endif
let appTitle = "GlassDiskMark \(appVersion) \(appArch)"

struct VolumeOption: Identifiable, Hashable {
    let id: String
    let name: String
    let testDirectory: URL
    let free: Int64?
    let total: Int64?
    /// Modelo del disco físico, p. ej. "APPLE SSD AP0256Z [Apple Fabric, Internal, SSD]".
    var drive: String? = nil

    /// Como en Windows: "Macintosh HD 27% (61/228GiB)"
    var label: String {
        guard let free, let total, total > 0 else { return name }
        let gib = 1_073_741_824.0
        let used = Double(total - free)
        let percent = Int((used / Double(total) * 100).rounded())
        return "\(name) \(percent)% (\(Int((used / gib).rounded()))/\(Int((Double(total) / gib).rounded()))GiB)"
    }
}

enum DisplayUnit: String, CaseIterable, Identifiable {
    case mbps = "MB/s", gbps = "GB/s", iops = "IOPS", micros = "μs"
    var id: String { rawValue }
}

enum Preset: String, CaseIterable, Identifiable {
    case standard = "Default"
    case nvme = "NVMe SSD"
    /// Pruebas aleatorias con el tamaño de página nativo de macOS en chips Apple (16 KB).
    case macOS16K = "macOS (16K)"

    var id: String { rawValue }

    var specs: [TestSpec] {
        switch self {
        case .standard:
            return [.seq(1 << 20, q: 8, t: 1), .seq(1 << 20, q: 1, t: 1),
                    .rnd(4 << 10, q: 32, t: 1), .rnd(4 << 10, q: 1, t: 1)]
        case .nvme:
            return [.seq(1 << 20, q: 8, t: 1), .seq(128 << 10, q: 32, t: 1),
                    .rnd(4 << 10, q: 32, t: 16), .rnd(4 << 10, q: 1, t: 1)]
        case .macOS16K:
            return [.seq(1 << 20, q: 8, t: 1), .seq(128 << 10, q: 32, t: 1),
                    .rnd(16 << 10, q: 32, t: 16), .rnd(16 << 10, q: 1, t: 1)]
        }
    }
}

struct CellKey: Hashable {
    let row: Int
    let write: Bool
}

let runChoices = Array(1...9)
let sizeChoices = [16, 32, 64, 128, 256, 512, 1024, 2048, 4096, 8192, 16384, 32768, 65536]
let durationChoices = [1.0, 3.0, 5.0, 10.0, 20.0, 30.0, 60.0]
let intervalChoices = [0.0, 1.0, 3.0, 5.0, 10.0, 30.0]

func onMain(_ work: @escaping @MainActor () -> Void) {
    DispatchQueue.main.async { MainActor.assumeIsolated { work() } }
}

func sizeLabel(_ mib: Int) -> String {
    mib >= 1024 ? "\(mib / 1024)GiB" : "\(mib)MiB"
}

func displayValue(_ result: TestResult, _ unit: DisplayUnit) -> String {
    switch unit {
    case .mbps: return String(format: "%.2f", result.megabytesPerSecond)
    case .gbps: return String(format: "%.3f", result.megabytesPerSecond / 1000)
    case .iops: return String(format: "%.2f", result.iops)
    case .micros: return String(format: "%.2f", result.avgLatencyMicros)
    }
}

func placeholderValue(_ unit: DisplayUnit) -> String {
    unit == .gbps ? "0.000" : "0.00"
}

/// Barra de nivel en escala logarítmica, ajustada para coincidir con la de CrystalDiskMark
/// (≈49 % a 87 MB/s, ≈86 % a 14.700 MB/s).
func barFraction(_ result: TestResult) -> Double {
    let mbps = result.megabytesPerSecond
    guard mbps > 0 else { return 0 }
    return min(1, max(0, 0.168 + 0.166 * log10(mbps)))
}

@MainActor
final class BenchModel: ObservableObject {
    @Published var volumes: [VolumeOption] = []
    @Published var selectedVolumeID = ""
    @Published var sizeMiB = 1024
    @Published var runs = 3
    @Published var duration = 5.0
    @Published var interval = 1.0
    @Published var unit: DisplayUnit = .mbps
    @Published var comment = ""
    @Published var preset: Preset = .nvme {
        didSet { if preset != oldValue { results = [:] } }
    }

    @Published private(set) var results: [CellKey: TestResult] = [:]
    @Published private(set) var active: CellKey?
    @Published private(set) var isRunning = false
    @Published private(set) var windowTitle = appTitle
    @Published var errorMessage: String?

    private var customFolder: VolumeOption?
    private var token: CancelToken?
    private var current: DiskBenchmark?
    private var lastRunDate: Date?

    var specs: [TestSpec] { preset.specs }

    init() {
        refreshVolumes()
        // Limpia restos de pruebas interrumpidas por un cierre forzado, sin bloquear la ventana.
        let directories = volumes.map(\.testDirectory)
        Thread.detachNewThread { DiskBenchmark.removeOrphans(in: directories) }
        NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.token?.cancel()
                self?.current?.cleanup()
            }
        }
    }

    var selectedVolume: VolumeOption? { volumes.first { $0.id == selectedVolumeID } }

    func refreshVolumes() {
        let keys: [URLResourceKey] = [
            .volumeLocalizedNameKey, .volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey,
            .volumeTotalCapacityKey, .volumeIsRootFileSystemKey, .volumeIsReadOnlyKey, .volumeIsBrowsableKey,
        ]
        let urls = FileManager.default.mountedVolumeURLs(
            includingResourceValuesForKeys: keys, options: [.skipHiddenVolumes]
        ) ?? []

        var list: [VolumeOption] = []
        for url in urls {
            guard let v = try? url.resourceValues(forKeys: Set(keys)) else { continue }
            let isRoot = v.volumeIsRootFileSystem == true
            if !isRoot && (v.volumeIsReadOnly == true || v.volumeIsBrowsable == false) { continue }
            // El volumen de sistema es de solo lectura: en el disco interno se usa la carpeta temporal.
            let option = VolumeOption(
                id: url.path,
                name: v.volumeLocalizedName ?? url.lastPathComponent,
                testDirectory: isRoot ? FileManager.default.temporaryDirectory : url,
                free: v.volumeAvailableCapacityForImportantUsage ?? v.volumeAvailableCapacity.map(Int64.init),
                total: v.volumeTotalCapacity.map(Int64.init),
                drive: DriveInfo.forPath(url.path)?.description
            )
            if isRoot { list.insert(option, at: 0) } else { list.append(option) }
        }
        if let customFolder { list.append(customFolder) }
        volumes = list
        if selectedVolume == nil { selectedVolumeID = list.first?.id ?? "" }
    }

    func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "Select"
        panel.message = "Select a folder for the test file"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let v = try? url.resourceValues(forKeys: [
            .volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey, .volumeTotalCapacityKey,
        ])
        let folder = VolumeOption(
            id: "folder:" + url.path,
            name: url.path,
            testDirectory: url,
            free: v?.volumeAvailableCapacityForImportantUsage ?? v?.volumeAvailableCapacity.map(Int64.init),
            total: v?.volumeTotalCapacity.map(Int64.init),
            drive: DriveInfo.forPath(url.path)?.description
        )
        customFolder = folder
        refreshVolumes()
        selectedVolumeID = folder.id
    }

    /// Ejecuta las filas indicadas: primero todas las lecturas y luego todas las escrituras.
    func start(rows: [Int]) {
        guard !isRunning, let volume = selectedVolume else { return }
        let specs = self.specs
        for row in rows {
            results[CellKey(row: row, write: false)] = nil
            results[CellKey(row: row, write: true)] = nil
        }
        let token = CancelToken()
        let bench = DiskBenchmark(
            config: BenchConfig(directory: volume.testDirectory, fileSize: sizeMiB << 20,
                                duration: duration, runs: runs),
            cancel: token
        )
        self.token = token
        current = bench
        isRunning = true
        windowTitle = "\(appTitle) - Preparing..."
        let runs = self.runs
        let interval = self.interval

        Thread.detachNewThread {
            var failure: String?
            do {
                var lastPercent = -1
                try bench.prepare { p in
                    let percent = Int(p * 100)
                    guard percent != lastPercent else { return }
                    lastPercent = percent
                    onMain { self.windowTitle = "\(appTitle) - Preparing... \(percent)%" }
                }
                var first = true
                for write in [false, true] {
                    for row in rows {
                        if !first && interval > 0 {
                            onMain { self.active = nil; self.windowTitle = "\(appTitle) - Interval Time" }
                            let end = Date().addingTimeInterval(interval)
                            while Date() < end {
                                if token.isCancelled { throw BenchError.cancelled }
                                usleep(50_000)
                            }
                        }
                        first = false
                        let spec = specs[row]
                        let key = CellKey(row: row, write: write)
                        let name = "\(spec.title) \(spec.detail) [\(write ? "Write" : "Read")]"
                        onMain {
                            self.active = key
                            self.windowTitle = "\(appTitle) - \(name) (1/\(runs))"
                        }
                        _ = try bench.run(spec, write: write) { best, done in
                            onMain {
                                self.results[key] = best
                                if done < runs { self.windowTitle = "\(appTitle) - \(name) (\(done + 1)/\(runs))" }
                            }
                        }
                    }
                }
            } catch BenchError.cancelled {
            } catch {
                failure = error.localizedDescription
            }
            bench.cleanup()
            let message = failure
            onMain {
                self.active = nil
                self.isRunning = false
                self.token = nil
                self.current = nil
                self.windowTitle = appTitle
                self.lastRunDate = Date()
                self.errorMessage = message
                self.refreshVolumes()
            }
        }
    }

    func startAll() { start(rows: Array(specs.indices)) }

    func stop() {
        token?.cancel()
        windowTitle = "\(appTitle) - Stopping..."
    }

    /// Informe de texto con el mismo formato que el original.
    var reportText: String {
        makeReport(specs: specs, results: { self.results[CellKey(row: $0, write: $1)] },
                   profile: preset.rawValue, sizeMiB: sizeMiB, runs: runs,
                   target: selectedVolume?.label ?? "", drive: selectedVolume?.drive,
                   duration: duration, interval: interval,
                   date: lastRunDate ?? Date(), comment: comment)
    }

    func copyResults() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(reportText, forType: .string)
    }

    func saveText() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "GlassDiskMark_\(Date().formatted(.iso8601.year().month().day())).txt"
        panel.allowedContentTypes = [.plainText]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try reportText.write(to: url, atomically: true, encoding: .utf8) }
        catch { errorMessage = error.localizedDescription }
    }

    /// Guarda la ventana (con su barra de título) como PNG, igual que "Save (Image)" del original.
    /// Se dibuja la propia ventana, así que no hace falta permiso de grabación de pantalla.
    func saveImage() {
        guard let window = NSApp.mainWindow ?? NSApp.windows.first(where: { $0.isVisible && !($0 is NSPanel) })
        else { errorMessage = "Could not capture the window."; return }
        window.makeFirstResponder(nil)   // sin el cursor parpadeando en el comentario
        window.displayIfNeeded()
        guard let png = Self.snapshot(of: window) else {
            errorMessage = "Could not capture the window."
            return
        }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "GlassDiskMark_\(Date().formatted(.iso8601.year().month().day())).png"
        panel.allowedContentTypes = [.png]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try png.write(to: url, options: .atomic) }
        catch { errorMessage = error.localizedDescription }
    }

    static func snapshot(of window: NSWindow) -> Data? {
        // La supervista del contenido es el marco de la ventana: incluye la barra de título.
        guard let view = window.contentView?.superview ?? window.contentView,
              let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return nil }
        view.cacheDisplay(in: view.bounds, to: rep)
        return rep.representation(using: .png, properties: [:])
    }
}


/// Informe de texto con el mismo formato que el original (lo usan la ventana y `--cli --report`).
func makeReport(specs: [TestSpec], results: (Int, Bool) -> TestResult?, profile: String,
                sizeMiB: Int, runs: Int, target: String, drive: String?, duration: Double, interval: Double,
                date: Date, comment: String) -> String {
    let line = String(repeating: "-", count: 78)
    func row(_ spec: TestSpec, _ r: TestResult?) -> String {
        let kind = spec.sequential ? "SEQ" : "RND"
        let size = spec.blockSize >= 1 << 20 ? "\(spec.blockSize >> 20)MiB" : "\(spec.blockSize >> 10)KiB"
        let head = "  \(kind) \(size.leftPad(6)) (Q=\(String(spec.queues).leftPad(3)), T=\(String(spec.threads).leftPad(2))):"
        guard let r else { return head + "      0.000 MB/s [      0.0 IOPS] <     0.00 us>" }
        return head + String(format: " %10.3f MB/s [%9.1f IOPS] <%9.2f us>",
                             r.megabytesPerSecond, r.iops, r.avgLatencyMicros)
    }
    var out = [
        line,
        appTitle,
        line,
        "* MB/s = 1,000,000 bytes/s",
        "* KB = 1000 bytes, KiB = 1024 bytes",
        "",
        "[Read]",
    ]
    for (i, spec) in specs.enumerated() { out.append(row(spec, results(i, false))) }
    out += ["", "[Write]"]
    for (i, spec) in specs.enumerated() { out.append(row(spec, results(i, true))) }
    let stamp = date.formatted(.dateTime.year().month(.twoDigits).day(.twoDigits)
        .hour(.twoDigits(amPM: .omitted)).minute(.twoDigits).second(.twoDigits))
    let os = ProcessInfo.processInfo.operatingSystemVersion
    let size = sizeLabel(sizeMiB).replacingOccurrences(of: "GiB", with: " GiB").replacingOccurrences(of: "MiB", with: " MiB")
    out += [
        "",
        "Profile: \(profile)",
        "   Test: \(size) (x\(runs)) [\(target)]",
    ]
    if let drive { out.append("  Drive: \(drive)") }
    out += [
        "   Time: Measure \(Int(duration)) sec / Interval \(Int(interval)) sec",
        "   Date: \(stamp)",
        "     OS: macOS \(os.majorVersion).\(os.minorVersion).\(os.patchVersion)",
    ]
    if !comment.isEmpty { out.append("Comment: \(comment)") }
    return out.joined(separator: "\n") + "\n"
}

private extension String {
    func leftPad(_ width: Int) -> String {
        count >= width ? self : String(repeating: " ", count: width - count) + self
    }
}
