import SwiftUI
import AppKit
import GlassDiskMarkCore

// Perfiles, unidades, informe y motor de pruebas están en GlassDiskMarkCore, comunes a todos los sistemas.

func onMain(_ work: @escaping @MainActor () -> Void) {
    DispatchQueue.main.async { MainActor.assumeIsolated { work() } }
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
        let interval = self.interval

        // El bucle de pruebas es el mismo en todos los sistemas (GlassDiskMarkCore/Runner.swift).
        Thread.detachNewThread {
            let failure = runBenchmark(bench, specs: specs, rows: rows, interval: interval) { event in
                onMain { self.apply(event) }
            }
            onMain {
                self.active = nil
                self.isRunning = false
                self.token = nil
                self.current = nil
                self.windowTitle = appTitle
                self.lastRunDate = Date()
                self.errorMessage = failure
                self.refreshVolumes()
            }
        }
    }

    private func apply(_ event: BenchEvent) {
        switch event {
        case let .status(text): windowTitle = text.map { "\(appTitle) - \($0)" } ?? appTitle
        case let .active(key): active = key
        case let .result(key, result): results[key] = result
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
