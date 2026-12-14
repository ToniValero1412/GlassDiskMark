import Foundation
#if canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif

/// Informe de texto con el mismo formato que el original (lo usan la ventana y `--cli --report`).
public func makeReport(specs: [TestSpec], results: (Int, Bool) -> TestResult?, profile: String,
                       sizeMiB: Int, runs: Int, target: String, drive: String?, duration: Double,
                       interval: Double, date: Date, comment: String) -> String {
    let line = String(repeating: "-", count: 78)
    func row(_ spec: TestSpec, _ r: TestResult?) -> String {
        let kind = spec.sequential ? "SEQ" : "RND"
        let size = spec.blockSize >= 1 << 20 ? "\(spec.blockSize >> 20)MiB" : "\(spec.blockSize >> 10)KiB"
        let head = "  \(kind) \(size.leftPad(6)) (Q=\(String(spec.queues).leftPad(3)), T=\(String(spec.threads).leftPad(2))):"
        guard let r else { return head + "      0.000 MB/s [      0.0 IOPS] <     0.00 us>" }
        return head + String(format: " %10.3f MB/s [%9.1f IOPS] <%9.2f us>",
                             r.megabytesPerSecond, r.iops, r.avgLatencyMicros)
    }
    var out = [
        line,
        appTitle,
        line,
        "* MB/s = 1,000,000 bytes/s",
        "* KB = 1000 bytes, KiB = 1024 bytes",
        "",
        "[Read]",
    ]
    for (i, spec) in specs.enumerated() { out.append(row(spec, results(i, false))) }
    out += ["", "[Write]"]
    for (i, spec) in specs.enumerated() { out.append(row(spec, results(i, true))) }
    let stamp = date.formatted(.dateTime.year().month(.twoDigits).day(.twoDigits)
        .hour(.twoDigits(amPM: .omitted)).minute(.twoDigits).second(.twoDigits))
    let size = sizeLabel(sizeMiB).replacingOccurrences(of: "GiB", with: " GiB").replacingOccurrences(of: "MiB", with: " MiB")
    out += [
        "",
        "Profile: \(profile)",
        "   Test: \(size) (x\(runs)) [\(target)]",
    ]
    if let drive { out.append("  Drive: \(drive)") }
    out += [
        "   Time: Measure \(Int(duration)) sec / Interval \(Int(interval)) sec",
        "   Date: \(stamp)",
        "     OS: \(osDescription())",
    ]
    if !comment.isEmpty { out.append("Comment: \(comment)") }
    return out.joined(separator: "\n") + "\n"
}

/// Sistema operativo para el informe: "macOS 15.2.0", "Ubuntu 24.04.5 LTS (Linux 6.14.0-37-generic)".
public func osDescription() -> String {
    let version = ProcessInfo.processInfo.operatingSystemVersion
#if os(macOS)
    return "macOS \(version.majorVersion).\(version.minorVersion).\(version.patchVersion)"
#elseif os(Linux)
    let kernel = "Linux \(kernelRelease() ?? "\(version.majorVersion).\(version.minorVersion).\(version.patchVersion)")"
    guard let distro = linuxDistribution() else { return kernel }
    return "\(distro) (\(kernel))"
#elseif os(Windows)
    return "Windows \(version.majorVersion).\(version.minorVersion) (build \(version.patchVersion))"
#else
    return ProcessInfo.processInfo.operatingSystemVersionString
#endif
}

#if os(Linux)
/// PRETTY_NAME de /etc/os-release, p. ej. "Ubuntu 24.04.5 LTS".
func linuxDistribution() -> String? {
    for path in ["/etc/os-release", "/usr/lib/os-release"] {
        guard let text = try? String(contentsOfFile: path, encoding: .utf8) else { continue }
        for line in text.split(separator: "\n") where line.hasPrefix("PRETTY_NAME=") {
            let value = line.dropFirst("PRETTY_NAME=".count).trimmingCharacters(in: CharacterSet(charactersIn: "\"' "))
            if !value.isEmpty { return value }
        }
    }
    return nil
}

func kernelRelease() -> String? {
    var info = utsname()
    guard uname(&info) == 0 else { return nil }
    let capacity = MemoryLayout.size(ofValue: info.release)
    return withUnsafePointer(to: &info.release) {
        $0.withMemoryRebound(to: CChar.self, capacity: capacity) { String(cString: $0) }
    }
}
#endif

extension String {
    func leftPad(_ width: Int) -> String {
        count >= width ? self : String(repeating: " ", count: width - count) + self
    }
}
