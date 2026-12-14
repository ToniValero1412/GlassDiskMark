import Foundation
#if canImport(IOKit)
import IOKit
import IOKit.storage
#endif

/// Modelo e interfaz del disco físico que hay debajo de una carpeta.
///
/// El número de serie se ignora a propósito: identifica el equipo y no debe acabar en informes
/// que se comparten.
public struct DriveInfo: Equatable, Sendable {
    public let model: String
    public let interconnect: String?
    public let location: String?
    public let medium: String?

    public init(model: String, interconnect: String?, location: String?, medium: String?) {
        self.model = model
        self.interconnect = interconnect
        self.location = location
        self.medium = medium
    }

    /// Ejemplos: "APPLE SSD AP0256Z [Apple Fabric, Internal, SSD]", "Samsung SSD 980 1TB [NVMe, Internal, SSD]"
    public var description: String {
        let medium = self.medium.map { $0 == "Solid State" ? "SSD" : $0 == "Rotational" ? "HDD" : $0 }
        let extras = [interconnect, location, medium].compactMap { $0 }.filter { !$0.isEmpty }
        return extras.isEmpty ? model : "\(model) [\(extras.joined(separator: ", "))]"
    }

    public static func forPath(_ path: String) -> DriveInfo? {
#if canImport(IOKit)
        return darwinDrive(path)
#elseif os(Linux)
        return linuxDrive(path)
#else
        return nil
#endif
    }

    static func clean(_ value: Any?) -> String? {
        guard let s = (value as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty else { return nil }
        return s
    }

    /// "Samsung" + "SSD 980" → "Samsung SSD 980"; no repite la marca si el modelo ya la lleva.
    static func join(vendor: String?, model: String) -> String {
        guard let vendor, !model.localizedCaseInsensitiveContains(vendor) else { return model }
        return "\(vendor) \(model)"
    }

#if canImport(IOKit)
    /// En APFS el volumen es virtual (por ejemplo disk3s5), así que se sube por el registro de IOKit
    /// hasta el dispositivo de almacenamiento real.
    private static func darwinDrive(_ path: String) -> DriveInfo? {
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

        guard let model = clean(device_?[kIOPropertyProductNameKey]) else { return nil }
        return DriveInfo(model: join(vendor: clean(device_?[kIOPropertyVendorNameKey]), model: model),
                         interconnect: clean(protocol_?[kIOPropertyPhysicalInterconnectTypeKey]),
                         location: clean(protocol_?[kIOPropertyPhysicalInterconnectLocationKey]),
                         medium: clean(device_?[kIOPropertyMediumTypeKey]))
    }
#endif
}
