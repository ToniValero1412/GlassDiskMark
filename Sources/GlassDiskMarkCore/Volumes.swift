import Foundation
#if canImport(Glibc)
import Glibc
#endif

public struct VolumeOption: Identifiable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let testDirectory: URL
    public let free: Int64?
    public let total: Int64?
    /// Modelo del disco físico, p. ej. "APPLE SSD AP0256Z [Apple Fabric, Internal, SSD]".
    public var drive: String?

    public init(id: String, name: String, testDirectory: URL, free: Int64?, total: Int64?, drive: String? = nil) {
        self.id = id
        self.name = name
        self.testDirectory = testDirectory
        self.free = free
        self.total = total
        self.drive = drive
    }

    /// Como en Windows: "Macintosh HD 27% (61/228GiB)"
    public var label: String {
        guard let usage else { return name }
        return "\(name) \(usage)"
    }

    /// Ocupación: "27% (61/228GiB)".
    public var usage: String? {
        guard let free, let total, total > 0 else { return nil }
        let gib = 1_073_741_824.0
        let used = Double(total - free)
        let percent = Int((used / Double(total) * 100).rounded())
        return "\(percent)% (\(Int((used / gib).rounded()))/\(Int((Double(total) / gib).rounded()))GiB)"
    }
}

/// Carpeta por defecto del modo terminal: la temporal del usuario, en el disco del sistema.
public func defaultTestDirectory() -> URL {
#if os(Linux)
    // /tmp suele estar en RAM (tmpfs) en muchas distribuciones; /var/tmp va siempre a disco.
    let candidates = [ProcessInfo.processInfo.environment["TMPDIR"], "/var/tmp", NSHomeDirectory()]
    for case let path? in candidates where !path.isEmpty && access(path, W_OK) == 0 && !isMemoryFilesystem(path) {
        return URL(fileURLWithPath: path, isDirectory: true)
    }
    return URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
#else
    return URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
#endif
}

#if os(Linux)
/// Discos montados donde se puede medir, empezando por el del sistema.
public func listVolumes() -> [VolumeOption] {
    let entries = Mounts.all()
    let home = URL(fileURLWithPath: NSHomeDirectory()).resolvingSymlinksInPath().path
    let skippedPrefixes = ["/boot", "/efi", "/snap", "/var/snap", "/var/lib/", "/proc", "/sys", "/dev"]
    var seenSources = Set<String>()
    var volumes: [VolumeOption] = []

    for entry in entries {
        let mp = entry.mountPoint
        guard !entry.readOnly, entry.source.hasPrefix("/dev/") || entry.fsType == "zfs" || entry.fsType == "bcachefs"
        else { continue }
        if entry.source.hasPrefix("/dev/loop") { continue }                   // imágenes, snaps
        if skippedPrefixes.contains(where: { mp == $0 || mp.hasPrefix($0 + "/") || ($0.hasSuffix("/") && mp.hasPrefix($0)) }) { continue }
        if mp.hasPrefix("/run/") && !mp.hasPrefix("/run/media/") { continue }
        // Un mismo dispositivo montado varias veces (subvolúmenes de btrfs, montajes bind): solo el primero.
        guard seenSources.insert(entry.source).inserted else { continue }

        // Dónde crear el archivo: el propio punto de montaje si se puede escribir; en el del sistema,
        // la carpeta personal o /var/tmp.
        let candidates = [mp, home.hasPrefix(mp == "/" ? "/" : mp + "/") ? home : nil, mp == "/" ? "/var/tmp" : nil]
        guard let directory = candidates.compactMap({ $0 }).first(where: {
            access($0, W_OK) == 0 && Mounts.containing($0, in: entries)?.source == entry.source
        }) else { continue }

        let capacity = volumeCapacity(mp)
        let drive = DriveInfo.forPath(mp)
        // Como "Macintosh HD" en Mac: la etiqueta del volumen; si el del sistema no tiene, el modelo del disco.
        let name = filesystemLabel(source: entry.source)
            ?? (mp == "/" ? drive?.model : nil)
            ?? displayName(mountPoint: mp)
        let option = VolumeOption(
            id: mp,
            name: name,
            testDirectory: URL(fileURLWithPath: directory, isDirectory: true),
            free: capacity?.free,
            total: capacity?.total,
            drive: drive?.description
        )
        if mp == "/" { volumes.insert(option, at: 0) } else { volumes.append(option) }
    }
    return volumes
}

/// Opción para una carpeta elegida a mano.
public func folderVolume(_ url: URL) -> VolumeOption {
    let capacity = volumeCapacity(url.path)
    return VolumeOption(id: "folder:" + url.path, name: url.path, testDirectory: url,
                        free: capacity?.free, total: capacity?.total,
                        drive: DriveInfo.forPath(url.path)?.description)
}

/// Etiqueta del sistema de archivos (la de /dev/disk/by-label), p. ej. "MI DISCO".
func filesystemLabel(source: String) -> String? {
    guard source.hasPrefix("/dev/") else { return nil }
    let device = URL(fileURLWithPath: source).resolvingSymlinksInPath().path
    let directory = "/dev/disk/by-label"
    guard let labels = try? FileManager.default.contentsOfDirectory(atPath: directory) else { return nil }
    for label in labels.sorted()
    where URL(fileURLWithPath: "\(directory)/\(label)").resolvingSymlinksInPath().path == device {
        return unescapeUdev(label)
    }
    return nil
}

/// udev escribe los caracteres especiales de las etiquetas como \xHH ("MI\x20DISCO").
func unescapeUdev(_ text: String) -> String {
    guard text.contains("\\x") else { return text }
    var bytes: [UInt8] = []
    var rest = Array(text.utf8)[...]
    while let c = rest.first {
        if c == UInt8(ascii: "\\"), rest.count >= 4, rest.dropFirst().first == UInt8(ascii: "x"),
           let value = UInt8(String(decoding: rest.dropFirst(2).prefix(2), as: UTF8.self), radix: 16) {
            bytes.append(value)
            rest = rest.dropFirst(4)
        } else {
            bytes.append(c)
            rest = rest.dropFirst()
        }
    }
    return String(decoding: bytes, as: UTF8.self)
}

/// "/" se queda tal cual; los discos externos (/media/usuario/ETIQUETA) se muestran por su etiqueta.
func displayName(mountPoint mp: String) -> String {
    let parts = mp.split(separator: "/")
    if (mp.hasPrefix("/media/") || mp.hasPrefix("/run/media/")), parts.count >= 3, let last = parts.last {
        return String(last)
    }
    return mp
}
#endif
