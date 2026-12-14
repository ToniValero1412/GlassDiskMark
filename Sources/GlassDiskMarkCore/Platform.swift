import Foundation
import CSystem
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#elseif os(Windows)
import WinSDK
import ucrt
#endif

// Lo único que cambia entre sistemas en el motor: abrir el archivo sin caché, leer y escribir
// en una posición, vaciar la caché del disco, el reloj y unas pocas utilidades de procesos.

/// Archivo de prueba abierto sin la caché del sistema.
///
/// - macOS: `F_NOCACHE` y `F_FULLFSYNC`.
/// - Linux: `O_DIRECT` y `fsync` (que en Linux sí vacía la caché interna del disco).
/// - Windows: `FILE_FLAG_NO_BUFFERING` y `FlushFileBuffers`.
struct RawFile {
    enum Mode { case create, read, readWrite }

#if os(Windows)
    let handle: HANDLE

    /// En Windows, la E/S síncrona sobre un mismo handle se hace de una en una: cada hilo abre el suyo.
    static let shareableAcrossThreads = false

    static func open(_ path: String, _ mode: Mode) throws -> RawFile {
        let genericRead: DWORD = 0x8000_0000
        let genericWrite: DWORD = 0x4000_0000
        let shareAll: DWORD = 0x1 | 0x2 | 0x4            // READ | WRITE | DELETE
        let createAlways: DWORD = 2
        let openExisting: DWORD = 3
        let hidden: DWORD = 0x2
        let noBuffering: DWORD = 0x2000_0000
        let access = mode == .read ? genericRead : genericRead | genericWrite
        let disposition = mode == .create ? createAlways : openExisting
        let handle = path.withCString(encodedAs: UTF16.self) {
            CreateFileW($0, access, shareAll, nil, disposition, hidden | noBuffering, nil)
        }
        guard let handle, handle != INVALID_HANDLE_VALUE else {
            throw BenchError.system(mode == .create ? "No se pudo crear el archivo de prueba"
                                                    : "No se pudo abrir el archivo de prueba", lastErrorCode())
        }
        return RawFile(handle: handle)
    }

    func read(_ buffer: UnsafeMutableRawPointer, _ count: Int, at offset: Int64) -> Int {
        var overlapped = OVERLAPPED()
        overlapped.Offset = DWORD(truncatingIfNeeded: offset)
        overlapped.OffsetHigh = DWORD(truncatingIfNeeded: offset >> 32)
        var done: DWORD = 0
        return ReadFile(handle, buffer, DWORD(count), &done, &overlapped) ? Int(done) : -1
    }

    func write(_ buffer: UnsafeRawPointer, _ count: Int, at offset: Int64) -> Int {
        var overlapped = OVERLAPPED()
        overlapped.Offset = DWORD(truncatingIfNeeded: offset)
        overlapped.OffsetHigh = DWORD(truncatingIfNeeded: offset >> 32)
        var done: DWORD = 0
        return WriteFile(handle, buffer, DWORD(count), &done, &overlapped) ? Int(done) : -1
    }

    func flushToDisk() { _ = FlushFileBuffers(handle) }
    func close() { _ = CloseHandle(handle) }
#else
    let fd: Int32

    static let shareableAcrossThreads = true

    static func open(_ path: String, _ mode: Mode) throws -> RawFile {
        // En macOS gdm_o_direct() es 0 y la caché se desactiva después con F_NOCACHE.
        let direct = gdm_o_direct()
        let fd: Int32
        switch mode {
        case .create: fd = Glue.open(path, O_RDWR | O_CREAT | O_TRUNC | direct, 0o600)
        case .read: fd = Glue.open(path, O_RDONLY | direct, 0)
        case .readWrite: fd = Glue.open(path, O_RDWR | direct, 0)
        }
        guard fd >= 0 else {
            let code = errno
            if direct != 0 && code == EINVAL { throw BenchError.directIOUnsupported }
            throw BenchError.system(mode == .create ? "No se pudo crear el archivo de prueba"
                                                    : "No se pudo abrir el archivo de prueba", code)
        }
#if canImport(Darwin)
        _ = fcntl(fd, F_NOCACHE, 1)
#endif
        return RawFile(fd: fd)
    }

    func read(_ buffer: UnsafeMutableRawPointer, _ count: Int, at offset: Int64) -> Int {
        pread(fd, buffer, count, off_t(offset))
    }

    func write(_ buffer: UnsafeRawPointer, _ count: Int, at offset: Int64) -> Int {
        pwrite(fd, buffer, count, off_t(offset))
    }

    /// Vacía también la caché interna del disco.
    func flushToDisk() {
#if canImport(Darwin)
        if fcntl(fd, F_FULLFSYNC) != 0 { fsync(fd) }
#else
        fsync(fd)
#endif
    }

    func close() { _ = Glue.close(fd) }
#endif
}

/// Evita que `open`/`close` de RawFile se confundan con sus propios métodos.
private enum Glue {
#if !os(Windows)
    static func open(_ path: String, _ flags: Int32, _ mode: mode_t) -> Int32 {
#if canImport(Darwin)
        Darwin.open(path, flags, mode)
#elseif canImport(Glibc)
        Glibc.open(path, flags, mode)
#else
        Musl.open(path, flags, mode)
#endif
    }

    static func close(_ fd: Int32) -> Int32 {
#if canImport(Darwin)
        Darwin.close(fd)
#elseif canImport(Glibc)
        Glibc.close(fd)
#else
        Musl.close(fd)
#endif
    }
#endif
}

/// Último código de error del sistema (errno o GetLastError).
func lastErrorCode() -> Int32 {
#if os(Windows)
    Int32(bitPattern: GetLastError())
#else
    errno
#endif
}

func systemErrorMessage(_ code: Int32) -> String {
#if os(Windows)
    "error de Windows \(code)"
#else
    String(cString: strerror(code))
#endif
}

/// Reloj monótono en nanosegundos.
@inline(__always) func monotonicNanos() -> UInt64 {
#if canImport(Darwin)
    clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
#elseif os(Windows)
    var counter = LARGE_INTEGER()
    QueryPerformanceCounter(&counter)
    return UInt64(counter.QuadPart) &* 1_000_000_000 / performanceFrequency
#else
    var ts = timespec()
    clock_gettime(CLOCK_MONOTONIC, &ts)
    return UInt64(ts.tv_sec) &* 1_000_000_000 &+ UInt64(ts.tv_nsec)
#endif
}

#if os(Windows)
private let performanceFrequency: UInt64 = {
    var frequency = LARGE_INTEGER()
    QueryPerformanceFrequency(&frequency)
    return UInt64(frequency.QuadPart)
}()
#endif

func alignedAlloc(_ size: Int, alignment: Int = 16 << 10) -> UnsafeMutableRawPointer {
#if os(Windows)
    guard let pointer = _aligned_malloc(size, alignment) else { fatalError("Sin memoria") }
    return pointer
#else
    var pointer: UnsafeMutableRawPointer?
    guard posix_memalign(&pointer, alignment, size) == 0, let pointer else { fatalError("Sin memoria") }
    return pointer
#endif
}

func alignedFree(_ pointer: UnsafeMutableRawPointer) {
#if os(Windows)
    _aligned_free(pointer)
#else
    free(pointer)
#endif
}

func fillRandom(_ buffer: UnsafeMutableRawPointer, _ count: Int) {
    if gdm_fill_random(buffer, count) != 0 {
        // No debería pasar; por si acaso, datos pseudoaleatorios igual de incompresibles.
        var rng = SystemRandomNumberGenerator()
        let words = buffer.bindMemory(to: UInt64.self, capacity: count / 8)
        for index in 0..<(count / 8) { words[index] = rng.next() }
    }
}

func currentProcessID() -> Int {
#if os(Windows)
    Int(GetCurrentProcessId())
#else
    Int(getpid())
#endif
}

/// Si el proceso ya no existe. Ante la duda (por ejemplo, sin permiso para consultarlo) dice que existe.
func processIsGone(_ pid: Int) -> Bool {
#if os(Windows)
    let queryLimitedInformation: DWORD = 0x1000
    guard let process = OpenProcess(queryLimitedInformation, false, DWORD(truncatingIfNeeded: pid)) else {
        return GetLastError() == DWORD(ERROR_INVALID_PARAMETER)
    }
    defer { CloseHandle(process) }
    var code: DWORD = 0
    let stillActive: DWORD = 259
    return GetExitCodeProcess(process, &code) && code != stillActive
#else
    // kill(pid, 0) no envía nada: solo comprueba si el proceso existe.
    return kill(pid_t(truncatingIfNeeded: pid), 0) != 0 && errno == ESRCH
#endif
}

@discardableResult
func removeFile(_ path: String) -> Bool {
#if os(Windows)
    path.withCString(encodedAs: UTF16.self) { DeleteFileW($0) }
#else
    unlink(path) == 0
#endif
}

/// Espacio libre para el usuario en el volumen de `directory`, en bytes.
func availableSpace(in directory: URL) -> Int64? {
#if canImport(Darwin)
    let keys: Set<URLResourceKey> = [.volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey]
    guard let values = try? directory.resourceValues(forKeys: keys) else { return nil }
    return values.volumeAvailableCapacityForImportantUsage ?? values.volumeAvailableCapacity.map(Int64.init)
#elseif os(Windows)
    var free = ULARGE_INTEGER()
    let ok = directory.path.withCString(encodedAs: UTF16.self) { GetDiskFreeSpaceExW($0, &free, nil, nil) }
    return ok ? Int64(free.QuadPart) : nil
#else
    return volumeCapacity(directory.path)?.free
#endif
}

#if !os(Windows) && !canImport(Darwin)
/// Espacio libre y total del sistema de archivos de `path` (statvfs).
func volumeCapacity(_ path: String) -> (free: Int64, total: Int64)? {
    var info = statvfs()
    guard statvfs(path, &info) == 0 else { return nil }
    let unit = Int64(info.f_frsize)
    return (Int64(info.f_bavail) * unit, Int64(info.f_blocks) * unit)
}

/// Sistemas de archivos en memoria: medirlos daría la velocidad de la RAM, no la de un disco.
func isMemoryFilesystem(_ path: String) -> Bool {
    let tmpfs = 0x0102_1994
    let ramfs = 0x8584_58F6
    let magic = gdm_fs_magic(path)
    return magic == tmpfs || magic == ramfs
}
#endif
