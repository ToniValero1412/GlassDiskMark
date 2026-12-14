#if os(Linux)
import Foundation
import Glibc

/// Una línea de /proc/self/mountinfo.
struct MountEntry: Equatable {
    let device: String          // "259:2" (en btrfs es un número virtual: no sirve para buscar el disco)
    let mountPoint: String
    let readOnly: Bool
    let fsType: String
    let source: String          // "/dev/nvme0n1p2", "/dev/mapper/…", "tmpfs", "pool/dataset"…
}

enum Mounts {
    static func all() -> [MountEntry] {
        guard let text = try? String(contentsOfFile: "/proc/self/mountinfo", encoding: .utf8) else { return [] }
        return text.split(separator: "\n").compactMap(parse)
    }

    /// Formato: `36 35 98:0 /raíz /punto rw,noatime [opcionales…] - ext4 /dev/sda1 rw,…`
    static func parse(_ line: Substring) -> MountEntry? {
        let fields = line.split(separator: " ", omittingEmptySubsequences: true)
        guard fields.count >= 10, let dash = fields.firstIndex(of: "-"), dash + 2 < fields.count else { return nil }
        let options = fields[5].split(separator: ",")
        return MountEntry(device: String(fields[2]),
                          mountPoint: unescape(fields[4]),
                          readOnly: options.contains("ro"),
                          fsType: String(fields[dash + 1]),
                          source: unescape(fields[dash + 2]))
    }

    /// Los espacios y otros caracteres van como \040 (octal).
    static func unescape(_ field: Substring) -> String {
        guard field.contains("\\") else { return String(field) }
        var bytes: [UInt8] = []
        var chars = Array(field.utf8)[...]
        while let c = chars.first {
            if c == UInt8(ascii: "\\"), chars.count >= 4,
               let value = UInt8(String(decoding: chars.dropFirst().prefix(3), as: UTF8.self), radix: 8) {
                bytes.append(value)
                chars = chars.dropFirst(4)
            } else {
                bytes.append(c)
                chars = chars.dropFirst()
            }
        }
        return String(decoding: bytes, as: UTF8.self)
    }

    /// Montaje donde está `path`: el punto de montaje más largo que lo contiene (el último si se tapan).
    static func containing(_ path: String, in entries: [MountEntry] = all()) -> MountEntry? {
        let resolved = URL(fileURLWithPath: path).resolvingSymlinksInPath().path
        var best: MountEntry?
        for entry in entries {
            let mp = entry.mountPoint
            let inside = mp == "/" || resolved == mp || resolved.hasPrefix(mp + "/")
            if inside, mp.count >= (best?.mountPoint.count ?? 0) { best = entry }
        }
        return best
    }

    /// Nombre del dispositivo de bloques del montaje en /sys/class/block (p. ej. "nvme0n1p2", "dm-0").
    static func blockDevice(of entry: MountEntry) -> String? {
        if entry.source.hasPrefix("/dev/") {
            let name = URL(fileURLWithPath: entry.source).resolvingSymlinksInPath().lastPathComponent
            if FileManager.default.fileExists(atPath: "\(SysBlock.root)/\(name)") { return name }
        }
        // /dev/root y similares: el número mayor:menor del montaje apunta al dispositivo.
        let link = "/sys/dev/block/\(entry.device)"
        guard FileManager.default.fileExists(atPath: link) else { return nil }
        return URL(fileURLWithPath: link).resolvingSymlinksInPath().lastPathComponent
    }
}
#endif
