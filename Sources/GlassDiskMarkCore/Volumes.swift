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
        guard let free, let total, total > 0 else { return name }
        let gib = 1_073_741_824.0
        let used = Double(total - free)
        let percent = Int((used / Double(total) * 100).rounded())
        return "\(name) \(percent)% (\(Int((used / gib).rounded()))/\(Int((Double(total) / gib).rounded()))GiB)"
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
        let option = VolumeOption(
            id: mp,
            name: displayName(mountPoint: mp),
            testDirectory: URL(fileURLWithPath: directory, isDirectory: true),
            free: capacity?.free,
            total: capacity?.total,
            drive: DriveInfo.forPath(mp)?.description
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

/// "/" se queda tal cual; los discos externos (/media/usuario/ETIQUETA) se muestran por su etiqueta.
func displayName(mountPoint mp: String) -> String {
    let parts = mp.split(separator: "/")
    if (mp.hasPrefix("/media/") || mp.hasPrefix("/run/media/")), parts.count >= 3, let last = parts.last {
        return String(last)
    }
    return mp
}
#endif
