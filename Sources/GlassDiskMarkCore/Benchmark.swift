import Foundation
import Synchronization

/// Una prueba: secuencial o aleatoria, tamaño de bloque, profundidad de cola (Q) e hilos (T).
public struct TestSpec: Hashable, Sendable {
    public var sequential: Bool
    public var blockSize: Int
    public var queues: Int
    public var threads: Int

    public init(sequential: Bool, blockSize: Int, queues: Int, threads: Int) {
        self.sequential = sequential
        self.blockSize = blockSize
        self.queues = queues
        self.threads = threads
    }

    public static func seq(_ blockSize: Int, q: Int, t: Int) -> TestSpec {
        TestSpec(sequential: true, blockSize: blockSize, queues: q, threads: t)
    }
    public static func rnd(_ blockSize: Int, q: Int, t: Int) -> TestSpec {
        TestSpec(sequential: false, blockSize: blockSize, queues: q, threads: t)
    }

    public var sizeName: String { blockSize >= 1 << 20 ? "\(blockSize >> 20)M" : "\(blockSize >> 10)K" }
    public var title: String { (sequential ? "SEQ" : "RND") + sizeName }
    public var detail: String { "Q\(queues)T\(threads)" }

    /// Cada petición en vuelo es un hilo con E/S bloqueante (macOS no tiene E/S asíncrona útil
    /// para esto). Se limita a 64, que basta para saturar un SSD NVMe.
    public var workers: Int { min(queues * threads, 64) }
}

public struct TestResult: Sendable, Equatable {
    public var bytesPerSecond: Double
    public var iops: Double
    public var avgLatencyMicros: Double

    public init(bytesPerSecond: Double, iops: Double, avgLatencyMicros: Double) {
        self.bytesPerSecond = bytesPerSecond
        self.iops = iops
        self.avgLatencyMicros = avgLatencyMicros
    }

    public var megabytesPerSecond: Double { bytesPerSecond / 1_000_000 }
}

public enum BenchError: LocalizedError {
    case system(String, Int32)
    case notEnoughSpace(needed: Int64, available: Int64)
    case memoryFilesystem
    case directIOUnsupported
    case cancelled

    public var errorDescription: String? {
        switch self {
        case let .system(what, code):
            return "\(what): \(systemErrorMessage(code))"
        case let .notEnoughSpace(needed, available):
            return "No hay espacio: la prueba necesita \(formatBytes(needed)) y quedan \(formatBytes(available))."
        case .memoryFilesystem:
            return "Esta carpeta está en memoria (tmpfs), no en un disco: la prueba mediría la RAM. Elige una carpeta en el disco que quieres medir."
        case .directIOUnsupported:
            return "El sistema de archivos de esta carpeta no admite E/S directa (O_DIRECT), así que no se puede medir sin la caché del sistema. Pasa con algunos sistemas FUSE o de red: elige otra carpeta."
        case .cancelled:
            return "Prueba detenida."
        }
    }
}

public func formatBytes(_ bytes: Int64) -> String {
    ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
}

public final class CancelToken: Sendable {
    private let flag = Atomic<Bool>(false)
    public init() {}
    public func cancel() { flag.store(true, ordering: .relaxed) }
    public var isCancelled: Bool { flag.load(ordering: .relaxed) }
}

public struct BenchConfig: Sendable {
    public var directory: URL
    public var fileSize: Int
    public var duration: Double
    public var runs: Int

    public init(directory: URL, fileSize: Int, duration: Double, runs: Int) {
        self.directory = directory
        self.fileSize = fileSize
        self.duration = duration
        self.runs = runs
    }
}

private struct SplitMix64 {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

private final class RunShared: Sendable {
    let cursor = Atomic<Int>(0)
    let deadline = Atomic<UInt64>(0)
    let failure = Atomic<Int32>(0)
}

/// Mide un disco con un archivo temporal de datos aleatorios, abierto sin la caché del sistema
/// (F_NOCACHE en macOS, O_DIRECT en Linux) para que la RAM no infle los resultados.
public final class DiskBenchmark: @unchecked Sendable {
    public let config: BenchConfig
    public let cancel: CancelToken
    public let fileURL: URL

    public init(config: BenchConfig, cancel: CancelToken) {
        self.config = config
        self.cancel = cancel
        // El PID en el nombre permite saber después si el proceso que lo creó sigue vivo.
        fileURL = config.directory.appendingPathComponent(
            "\(Self.filePrefix)\(currentProcessID())-\(UUID().uuidString)\(Self.fileSuffix)")
    }

    public static let filePrefix = ".glassdiskmark-"
    public static let fileSuffix = ".tmp"
    /// Prefijos de versiones anteriores (sin PID en el nombre).
    private static let legacyPrefixes = [".velodisk-"]

    /// Borra archivos de prueba que quedaron tras un cierre forzado. Solo toca los creados por
    /// procesos que ya no existen, así que nunca interfiere con una prueba en marcha.
    @discardableResult
    public static func removeOrphans(in directories: [URL]) -> (files: Int, bytes: Int64) {
        var files = 0
        var bytes: Int64 = 0
        for directory in Set(directories.map(\.standardizedFileURL)) {
            guard let names = try? FileManager.default.contentsOfDirectory(atPath: directory.path) else { continue }
            for name in names where name.hasSuffix(fileSuffix) && isOrphan(name) {
                let path = directory.appendingPathComponent(name).path
                let size = (try? FileManager.default.attributesOfItem(atPath: path)[.size] as? Int64) ?? 0
                if removeFile(path) {
                    files += 1
                    bytes += size
                }
            }
        }
        return (files, bytes)
    }

    static func isOrphan(_ name: String) -> Bool {
        if legacyPrefixes.contains(where: name.hasPrefix) { return true }
        guard name.hasPrefix(filePrefix) else { return false }
        let rest = name.dropFirst(filePrefix.count)
        guard let pid = rest.split(separator: "-").first.flatMap({ Int($0) }) else {
            // Formato de la 0.1 (solo UUID): no se sabe qué proceso lo creó.
            return true
        }
        return processIsGone(pid)
    }

    /// Crea el archivo de prueba lleno de datos aleatorios (no comprimibles).
    public func prepare(progress: (Double) -> Void) throws {
#if os(Linux)
        if isMemoryFilesystem(config.directory.path) { throw BenchError.memoryFilesystem }
#endif
        if let available = availableSpace(in: config.directory) {
            let needed = Int64(config.fileSize) + (512 << 20)
            if available > 0, available < needed {
                throw BenchError.notEnoughSpace(needed: needed, available: available)
            }
        }

        let file = try RawFile.open(fileURL.path, .create)
        defer { file.close() }

        let chunk = 8 << 20
        let buffer = alignedAlloc(chunk)
        defer { alignedFree(buffer) }
        var written = 0
        while written < config.fileSize {
            if cancel.isCancelled { throw BenchError.cancelled }
            let count = min(chunk, config.fileSize - written)
            fillRandom(buffer, count)
            let result = file.write(buffer, count, at: Int64(written))
            guard result == count else {
                throw BenchError.system("Error al escribir el archivo de prueba", result < 0 ? lastErrorCode() : 5)
            }
            written += count
            progress(Double(written) / Double(config.fileSize))
        }
        file.flushToDisk()
    }

    public func cleanup() {
        removeFile(fileURL.path)
    }

    /// Ejecuta la prueba `config.runs` veces y devuelve la mejor; `onRun` recibe la mejor hasta el momento.
    public func run(_ kind: TestSpec, write: Bool, onRun: (TestResult, Int) -> Void) throws -> TestResult {
        var best: TestResult?
        for index in 0..<max(1, config.runs) {
            if cancel.isCancelled { throw BenchError.cancelled }
            if index > 0 { Thread.sleep(forTimeInterval: 0.3) }
            let result = try runOnce(kind, write: write)
            if best == nil || result.bytesPerSecond > best!.bytesPerSecond { best = result }
            onRun(best!, index + 1)
        }
        return best!
    }

    private func runOnce(_ kind: TestSpec, write: Bool) throws -> TestResult {
        let mode: RawFile.Mode = write ? .readWrite : .read
        let path = fileURL.path
        let file = try RawFile.open(path, mode)
        defer { file.close() }

        let blockSize = kind.blockSize
        let blocks = max(1, config.fileSize / blockSize)
        let workers = kind.workers
        let sequential = kind.sequential
        let shared = RunShared()
        let cancel = self.cancel

        // Donde no se puede compartir (Windows), cada hilo abre su propio archivo antes de empezar.
        var perWorker: [RawFile] = []
        if !RawFile.shareableAcrossThreads {
            for _ in 0..<workers { perWorker.append(try RawFile.open(path, mode)) }
        }
        defer { perWorker.forEach { $0.close() } }
        let files = perWorker

        let ops = UnsafeMutablePointer<Int>.allocate(capacity: workers)
        let busy = UnsafeMutablePointer<UInt64>.allocate(capacity: workers)
        ops.initialize(repeating: 0, count: workers)
        busy.initialize(repeating: 0, count: workers)
        defer {
            ops.deallocate()
            busy.deallocate()
        }

        let gate = DispatchSemaphore(value: 0)
        let finished = DispatchGroup()

        for index in 0..<workers {
            finished.enter()
            let thread = Thread {
                let target = files.isEmpty ? file : files[index]
                let buffer = alignedAlloc(blockSize)
                defer { alignedFree(buffer) }
                if write { fillRandom(buffer, blockSize) }
                var rng = SplitMix64(state: monotonicNanos() &+ UInt64(index) &* 0x2545_F491_4F6C_DD1D)

                gate.wait()
                let deadline = shared.deadline.load(ordering: .acquiring)
                var count = 0
                var elapsed: UInt64 = 0
                while !cancel.isCancelled {
                    let start = monotonicNanos()
                    if start >= deadline { break }
                    let block = sequential
                        ? shared.cursor.wrappingAdd(1, ordering: .relaxed).oldValue % blocks
                        : Int(rng.next() % UInt64(blocks))
                    let offset = Int64(block) * Int64(blockSize)
                    let result = write
                        ? target.write(buffer, blockSize, at: offset)
                        : target.read(buffer, blockSize, at: offset)
                    if result != blockSize {
                        shared.failure.store(result < 0 ? lastErrorCode() : 5, ordering: .relaxed)
                        break
                    }
                    elapsed &+= monotonicNanos() &- start
                    count += 1
                }
                ops[index] = count
                busy[index] = elapsed
                finished.leave()
            }
            thread.qualityOfService = .userInitiated
            thread.start()
        }

        let start = monotonicNanos()
        shared.deadline.store(start + UInt64(config.duration * 1e9), ordering: .releasing)
        for _ in 0..<workers { gate.signal() }
        finished.wait()
        // En escritura, el tiempo incluye vaciar la caché interna del disco.
        if write { file.flushToDisk() }
        let seconds = Double(monotonicNanos() - start) / 1e9

        let failure = shared.failure.load(ordering: .relaxed)
        if failure != 0 { throw BenchError.system("Error de lectura o escritura", failure) }
        if cancel.isCancelled { throw BenchError.cancelled }

        var totalOps = 0
        var totalBusy: UInt64 = 0
        for index in 0..<workers {
            totalOps += ops[index]
            totalBusy += busy[index]
        }
        guard totalOps > 0 else { throw BenchError.system("La prueba no completó ninguna operación", 5) }

        return TestResult(
            bytesPerSecond: Double(totalOps) * Double(blockSize) / seconds,
            iops: Double(totalOps) / seconds,
            avgLatencyMicros: Double(totalBusy) / Double(totalOps) / 1000
        )
    }
}
