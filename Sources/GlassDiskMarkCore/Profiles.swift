import Foundation

public let appVersion = "0.4"
#if arch(arm64)
public let appArch = "arm64"
#else
public let appArch = "x64"
#endif
public let appTitle = "GlassDiskMark \(appVersion) \(appArch)"

public enum DisplayUnit: String, CaseIterable, Identifiable, Sendable {
    case mbps = "MB/s", gbps = "GB/s", iops = "IOPS", micros = "μs"
    public var id: String { rawValue }
}

public enum Preset: String, CaseIterable, Identifiable, Sendable {
    case standard = "Default"
    case nvme = "NVMe SSD"
    /// Pruebas aleatorias con el tamaño de página nativo de macOS en chips Apple (16 KB).
    case macOS16K = "macOS (16K)"

    public var id: String { rawValue }

    /// Nombre en la línea de órdenes (`--preset`).
    public var cliName: String {
        switch self {
        case .standard: return "default"
        case .nvme: return "nvme"
        case .macOS16K: return "macos16k"
        }
    }

    public init?(cliName: String) {
        guard let preset = Preset.allCases.first(where: { $0.cliName == cliName }) else { return nil }
        self = preset
    }

    public var specs: [TestSpec] {
        switch self {
        case .standard:
            return [.seq(1 << 20, q: 8, t: 1), .seq(1 << 20, q: 1, t: 1),
                    .rnd(4 << 10, q: 32, t: 1), .rnd(4 << 10, q: 1, t: 1)]
        case .nvme:
            return [.seq(1 << 20, q: 8, t: 1), .seq(128 << 10, q: 32, t: 1),
                    .rnd(4 << 10, q: 32, t: 16), .rnd(4 << 10, q: 1, t: 1)]
        case .macOS16K:
            return [.seq(1 << 20, q: 8, t: 1), .seq(128 << 10, q: 32, t: 1),
                    .rnd(16 << 10, q: 32, t: 16), .rnd(16 << 10, q: 1, t: 1)]
        }
    }
}

public struct CellKey: Hashable, Sendable {
    public let row: Int
    public let write: Bool

    public init(row: Int, write: Bool) {
        self.row = row
        self.write = write
    }
}

public let runChoices = Array(1...9)
public let sizeChoices = [16, 32, 64, 128, 256, 512, 1024, 2048, 4096, 8192, 16384, 32768, 65536]
public let durationChoices = [1.0, 3.0, 5.0, 10.0, 20.0, 30.0, 60.0]
public let intervalChoices = [0.0, 1.0, 3.0, 5.0, 10.0, 30.0]

public func sizeLabel(_ mib: Int) -> String {
    mib >= 1024 ? "\(mib / 1024)GiB" : "\(mib)MiB"
}

public func displayValue(_ result: TestResult, _ unit: DisplayUnit) -> String {
    switch unit {
    case .mbps: return String(format: "%.2f", result.megabytesPerSecond)
    case .gbps: return String(format: "%.3f", result.megabytesPerSecond / 1000)
    case .iops: return String(format: "%.2f", result.iops)
    case .micros: return String(format: "%.2f", result.avgLatencyMicros)
    }
}

public func placeholderValue(_ unit: DisplayUnit) -> String {
    unit == .gbps ? "0.000" : "0.00"
}

/// Texto del aviso al pasar el ratón por una casilla: MB/s, IOPS y latencia a la vez.
public func resultSummary(_ result: TestResult) -> String {
    String(format: "%.3f MB/s  [%.1f IOPS]  <%.2f us>",
           result.megabytesPerSecond, result.iops, result.avgLatencyMicros)
}

/// Barra de nivel en escala logarítmica, ajustada para coincidir con la de CrystalDiskMark
/// (≈49 % a 87 MB/s, ≈86 % a 14.700 MB/s).
public func barFraction(_ result: TestResult) -> Double {
    let mbps = result.megabytesPerSecond
    guard mbps > 0 else { return 0 }
    return min(1, max(0, 0.168 + 0.166 * log10(mbps)))
}
