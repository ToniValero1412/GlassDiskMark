import Foundation
import IOKit
import IOKit.storage

/// Modelo e interfaz del disco físico que hay debajo de una carpeta.
///
/// En APFS el volumen es virtual (por ejemplo disk3s5), así que se sube por el registro de IOKit
/// hasta el dispositivo de almacenamiento real. El número de serie se ignora a propósito:
/// identifica el equipo y no debe acabar en informes que se comparten.
struct DriveInfo: Equatable {
    let model: String
    let interconnect: String?
    let location: String?
    let medium: String?

    /// Ejemplo: "APPLE SSD AP0256Z [Apple Fabric, Internal, SSD]"
    var description: String {
        let medium = self.medium.map { $0 == "Solid State" ? "SSD" : $0 == "Rotational" ? "HDD" : $0 }
        let extras = [interconnect, location, medium].compactMap { $0 }.filter { !$0.isEmpty }
        return extras.isEmpty ? model : "\(model) [\(extras.joined(separator: ", "))]"
    }

    static func forPath(_ path: String) -> DriveInfo? {
        var fs = statfs()
        guard statfs(path, &fs) == 0 else { return nil }
        let device = withUnsafePointer(to: &fs.f_mntfromname) {
            $0.withMemoryRebound(to: CChar.self, capacity: Int(MAXPATHLEN)) { String(cString: $0) }
        }
        guard device.hasPrefix("/dev/") else { return nil }   // discos de red, RAM, etc.
        let bsdName = String(device.dropFirst(5))

        guard let matching = IOBSDNameMatching(kIOMainPortDefault, 0, bsdName) else { return nil }
        let media = IOServiceGetMatchingService(kIOMainPortDefault, matching)
        guard media != 0 else { return nil }
        defer { IOObjectRelease(media) }

        func search(_ key: String) -> [String: Any]? {
            IORegistryEntrySearchCFProperty(media, kIOServicePlane, key as CFString, kCFAllocatorDefault,
                                            IOOptionBits(kIORegistryIterateRecursively | kIORegistryIterateParents))
                as? [String: Any]
        }
        let device_ = search(kIOPropertyDeviceCharacteristicsKey)
        let protocol_ = search(kIOPropertyProtocolCharacteristicsKey)

        func clean(_ value: Any?) -> String? {
            guard let s = (value as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty else { return nil }
            return s
        }
        let vendor = clean(device_?[kIOPropertyVendorNameKey])
        guard var model = clean(device_?[kIOPropertyProductNameKey]) else { return nil }
        if let vendor, !model.localizedCaseInsensitiveContains(vendor) { model = "\(vendor) \(model)" }
        return DriveInfo(model: model,
                         interconnect: clean(protocol_?[kIOPropertyPhysicalInterconnectTypeKey]),
                         location: clean(protocol_?[kIOPropertyPhysicalInterconnectLocationKey]),
                         medium: clean(device_?[kIOPropertyMediumTypeKey]))
    }
}
