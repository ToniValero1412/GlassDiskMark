#if os(Linux)
import Foundation

// En Linux, el disco de una carpeta se encuentra así: punto de montaje (/proc/self/mountinfo)
// → dispositivo (/dev/nvme0n1p2, /dev/mapper/…) → /sys/class/block, bajando por LUKS, LVM o RAID
// (slaves/) y subiendo de la partición al disco entero. Allí están el modelo, si gira y por dónde
// se conecta.

extension DriveInfo {
    static func linuxDrive(_ path: String) -> DriveInfo? {
        guard let mount = Mounts.containing(path), let block = Mounts.blockDevice(of: mount),
              let disk = SysBlock.physicalDisk(block) else { return nil }
        return SysBlock.info(disk)
    }
}

enum SysBlock {
    static let root = "/sys/class/block"

    static func read(_ path: String) -> String? {
        DriveInfo.clean(try? String(contentsOfFile: path, encoding: .utf8))
    }

    /// Disco físico bajo un dispositivo de bloques: sigue slaves/ (dm-crypt, LVM, md) y pasa
    /// de la partición (nvme0n1p2) al disco (nvme0n1).
    static func physicalDisk(_ name: String, depth: Int = 0) -> String? {
        let base = "\(root)/\(name)"
        guard depth < 8, FileManager.default.fileExists(atPath: base) else { return nil }
        if let slaves = try? FileManager.default.contentsOfDirectory(atPath: base + "/slaves"),
           let first = slaves.sorted().first {
            return physicalDisk(first, depth: depth + 1)
        }
        if FileManager.default.fileExists(atPath: base + "/partition") {
            let resolved = URL(fileURLWithPath: base).resolvingSymlinksInPath()
            return resolved.deletingLastPathComponent().lastPathComponent
        }
        return name
    }

    static func info(_ disk: String) -> DriveInfo? {
        let base = "\(root)/\(disk)"
        let devicePath = URL(fileURLWithPath: base).resolvingSymlinksInPath().path

        let interconnect: String?
        if devicePath.contains("/usb") { interconnect = "USB" }
        else if devicePath.contains("/nvme") { interconnect = "NVMe" }
        else if devicePath.contains("/ata") { interconnect = "SATA" }
        else if devicePath.contains("/mmc") { interconnect = "SD/MMC" }
        else if devicePath.contains("/virtio") { interconnect = "VirtIO" }
        else { interconnect = nil }

        var model = read(base + "/device/model") ?? read(base + "/device/name")
        // Los discos SATA dicen "ATA" como fabricante: no aporta nada.
        let vendor = read(base + "/device/vendor").flatMap { $0 == "ATA" ? nil : $0 }
        if let current = model { model = DriveInfo.join(vendor: vendor, model: current) }
        guard let model else { return nil }

        let external = interconnect == "USB" || devicePath.contains("thunderbolt") || read(base + "/removable") == "1"
        // Las memorias USB suelen decir que giran aunque no lo hagan: solo se cree el "no gira".
        let rotational = read(base + "/queue/rotational")
        let medium: String?
        if rotational == "0" { medium = "Solid State" }
        else if rotational == "1" && interconnect != "USB" && interconnect != "SD/MMC" { medium = "Rotational" }
        else { medium = nil }

        return DriveInfo(model: model, interconnect: interconnect,
                         location: external ? "External" : "Internal", medium: medium)
    }
}
#endif
