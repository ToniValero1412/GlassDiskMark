import Foundation
import Darwin
import Synchronization

/// Una prueba: secuencial o aleatoria, tamaño de bloque, profundidad de cola (Q) e hilos (T).
struct TestSpec: Hashable, Sendable {
    var sequential: Bool
    var blockSize: Int
    var queues: Int
    var threads: Int

    static func seq(_ blockSize: Int, q: Int, t: Int) -> TestSpec {
        TestSpec(sequential: true, blockSize: blockSize, queues: q, threads: t)
    }
    static func rnd(_ blockSize: Int, q: Int, t: Int) -> TestSpec {
        TestSpec(sequential: false, blockSize: blockSize, queues: q, threads: t)
    }

    var sizeName: String { blockSize >= 1 << 20 ? "\(blockSize >> 20)M" : "\(blockSize >> 10)K" }
    var title: String { (sequential ? "SEQ" : "RND") + sizeName }
    var detail: String { "Q\(queues)T\(threads)" }

    /// macOS no tiene E/S asíncrona útil para esto: cada petición en vuelo es un hilo
    /// con E/S bloqueante. Se limita a 64, que basta para saturar un SSD NVMe.
    var workers: Int { min(queues * threads, 64) }
}

struct TestResult: Sendable, Equatable {
    var bytesPerSecond: Double
    var iops: Double
    var avgLatencyMicros: Double

    var megabytesPerSecond: Double { bytesPerSecond / 1_000_000 }
}

enum BenchError: LocalizedError {
    case posix(String, Int32)
    case notEnoughSpace(needed: Int64, available: Int64)
    case cancelled

    var errorDescription: String? {
        switch self {
        case let .posix(what, code):
            return "\(what): \(String(cString: strerror(code)))"
        case let .notEnoughSpace(needed, available):
            return "No hay espacio: la prueba necesita \(formatBytes(needed)) y quedan \(formatBytes(available))."
        case .cancelled:
            return "Prueba detenida."
        }
    }
}

func formatBytes(_ bytes: Int64) -> String {
    ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
}

final class CancelToken: Sendable {
    private let flag = Atomic<Bool>(false)
    func cancel() { flag.store(true, ordering: .relaxed) }
    var isCancelled: Bool { flag.load(ordering: .relaxed) }
}

struct BenchConfig: Sendable {
    var directory: URL
    var fileSize: Int
    var duration: Double
    var runs: Int
}

@inline(__always) private func now() -> UInt64 { clock_gettime_nsec_np(CLOCK_UPTIME_RAW) }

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

private func alignedBuffer(_ size: Int) -> UnsafeMutableRawPointer {
    var pointer: UnsafeMutableRawPointer?
    guard posix_memalign(&pointer, 16 << 10, size) == 0, let pointer else { fatalError("Sin memoria") }
    return pointer
}

/// Mide un disco con un archivo temporal de datos aleatorios, abierto con F_NOCACHE
/// para que la caché de macOS no infle los resultados.
final class DiskBenchmark: @unchecked Sendable {
    let config: BenchConfig
    let cancel: CancelToken
    let fileURL: URL

    init(config: BenchConfig, cancel: CancelToken) {
        self.config = config
        self.cancel = cancel
        // El PID en el nombre permite saber después si el proceso que lo creó sigue vivo.
        fileURL = config.directory.appendingPathComponent(
            "\(Self.filePrefix)\(getpid())-\(UUID().uuidString)\(Self.fileSuffix)")
    }

    static let filePrefix = ".glassdiskmark-"
    static let fileSuffix = ".tmp"
    /// Prefijos de versiones anteriores (sin PID en el nombre).
    private static let legacyPrefixes = [".velodisk-"]

    /// Borra archivos de prueba que quedaron tras un cierre forzado. Solo toca los creados por
    /// procesos que ya no existen, así que nunca interfiere con una prueba en marcha.
    @discardableResult
    static func removeOrphans(in directories: [URL]) -> (files: Int, bytes: Int64) {
        var files = 0
        var bytes: Int64 = 0
        for directory in Set(directories.map(\.standardizedFileURL)) {
            guard let names = try? FileManager.default.contentsOfDirectory(atPath: directory.path) else { continue }
            for name in names where name.hasSuffix(fileSuffix) && isOrphan(name) {
                let path = directory.appendingPathComponent(name).path
                let size = (try? FileManager.default.attributesOfItem(atPath: path)[.size] as? Int64) ?? 0
                if unlink(path) == 0 {
                    files += 1
                    bytes += size
                }
            }
        }
        return (files, bytes)
    }

    private static func isOrphan(_ name: String) -> Bool {
        if legacyPrefixes.contains(where: name.hasPrefix) { return true }
        guard name.hasPrefix(filePrefix) else { return false }
        let rest = name.dropFirst(filePrefix.count)
        guard let pid = rest.split(separator: "-").first.flatMap({ pid_t($0) }) else {
            // Formato de la 0.1 (solo UUID): no se sabe qué proceso lo creó.
            return true
        }
        // kill(pid, 0) no envía nada: solo comprueba si el proceso existe.
        return kill(pid, 0) != 0 && errno == ESRCH
    }

    /// Crea el archivo de prueba lleno de datos aleatorios (no comprimibles).
    func prepare(progress: (Double) -> Void) throws {
        let keys: Set<URLResourceKey> = [.volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey]
        if let values = try? config.directory.resourceValues(forKeys: keys) {
            let available = values.volumeAvailableCapacityForImportantUsage ?? values.volumeAvailableCapacity.map(Int64.init)
            let needed = Int64(config.fileSize) + (512 << 20)
            if let available, available > 0, available < needed {
                throw BenchError.notEnoughSpace(needed: needed, available: available)
            }
        }

        let fd = open(fileURL.path, O_RDWR | O_CREAT | O_TRUNC, 0o600)
        guard fd >= 0 else { throw BenchError.posix("No se pudo crear el archivo de prueba", errno) }
        defer { close(fd) }
        _ = fcntl(fd, F_NOCACHE, 1)

        let chunk = 8 << 20
        let buffer = alignedBuffer(chunk)
        defer { free(buffer) }
        var written = 0
        while written < config.fileSize {
            if cancel.isCancelled { throw BenchError.cancelled }
            let count = min(chunk, config.fileSize - written)
            arc4random_buf(buffer, count)
            let result = pwrite(fd, buffer, count, off_t(written))
            guard result == count else {
                throw BenchError.posix("Error al escribir el archivo de prueba", result < 0 ? errno : EIO)
            }
            written += count
            progress(Double(written) / Double(config.fileSize))
        }
        if fcntl(fd, F_FULLFSYNC) != 0 { fsync(fd) }
    }

    func cleanup() {
        unlink(fileURL.path)
    }

    /// Ejecuta la prueba `config.runs` veces y devuelve la mejor; `onRun` recibe la mejor hasta el momento.
    func run(_ kind: TestSpec, write: Bool, onRun: (TestResult, Int) -> Void) throws -> TestResult {
        var best: TestResult?
        for index in 0..<max(1, config.runs) {
            if cancel.isCancelled { throw BenchError.cancelled }
            if index > 0 { usleep(300_000) }
            let result = try runOnce(kind, write: write)
            if best == nil || result.bytesPerSecond > best!.bytesPerSecond { best = result }
            onRun(best!, index + 1)
        }
        return best!
    }

    private func runOnce(_ kind: TestSpec, write: Bool) throws -> TestResult {
        let fd = open(fileURL.path, write ? O_RDWR : O_RDONLY)
        guard fd >= 0 else { throw BenchError.posix("No se pudo abrir el archivo de prueba", errno) }
        defer { close(fd) }
        _ = fcntl(fd, F_NOCACHE, 1)

        let blockSize = kind.blockSize
        let blocks = max(1, config.fileSize / blockSize)
        let workers = kind.workers
        let sequential = kind.sequential
        let shared = RunShared()
        let cancel = self.cancel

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
                let buffer = alignedBuffer(blockSize)
                defer { free(buffer) }
                if write { arc4random_buf(buffer, blockSize) }
                var rng = SplitMix64(state: now() &+ UInt64(index) &* 0x2545_F491_4F6C_DD1D)

                gate.wait()
                let deadline = shared.deadline.load(ordering: .acquiring)
                var count = 0
                var elapsed: UInt64 = 0
                while !cancel.isCancelled {
                    let start = now()
                    if start >= deadline { break }
                    let block = sequential
                        ? shared.cursor.wrappingAdd(1, ordering: .relaxed).oldValue % blocks
                        : Int(rng.next() % UInt64(blocks))
                    let offset = off_t(block) * off_t(blockSize)
                    let result = write
                        ? pwrite(fd, buffer, blockSize, offset)
                        : pread(fd, buffer, blockSize, offset)
                    if result != blockSize {
                        shared.failure.store(result < 0 ? errno : EIO, ordering: .relaxed)
                        break
                    }
                    elapsed &+= now() &- start
                    count += 1
                }
                ops[index] = count
                busy[index] = elapsed
                finished.leave()
            }
            thread.qualityOfService = .userInitiated
            thread.start()
        }

        let start = now()
        shared.deadline.store(start + UInt64(config.duration * 1e9), ordering: .releasing)
        for _ in 0..<workers { gate.signal() }
        finished.wait()
        // En escritura, el tiempo incluye vaciar la caché interna del disco.
        if write, fcntl(fd, F_FULLFSYNC) != 0 { fsync(fd) }
        let seconds = Double(now() - start) / 1e9

        let failure = shared.failure.load(ordering: .relaxed)
        if failure != 0 { throw BenchError.posix("Error de lectura o escritura", failure) }
        if cancel.isCancelled { throw BenchError.cancelled }

        var totalOps = 0
        var totalBusy: UInt64 = 0
        for index in 0..<workers {
            totalOps += ops[index]
            totalBusy += busy[index]
        }
        guard totalOps > 0 else { throw BenchError.posix("La prueba no completó ninguna operación", EIO) }

        return TestResult(
            bytesPerSecond: Double(totalOps) * Double(blockSize) / seconds,
            iops: Double(totalOps) / seconds,
            avgLatencyMicros: Double(totalBusy) / Double(totalOps) / 1000
        )
    }
}
