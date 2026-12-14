import XCTest
@testable import GlassDiskMarkCore

final class CoreTests: XCTestCase {
    func testSpecNames() {
        XCTAssertEqual(TestSpec.seq(1 << 20, q: 8, t: 1).title, "SEQ1M")
        XCTAssertEqual(TestSpec.rnd(4 << 10, q: 32, t: 16).title, "RND4K")
        XCTAssertEqual(TestSpec.rnd(4 << 10, q: 32, t: 16).detail, "Q32T16")
        XCTAssertEqual(TestSpec.rnd(4 << 10, q: 32, t: 16).workers, 64)
        XCTAssertEqual(TestSpec.seq(1 << 20, q: 1, t: 1).workers, 1)
    }

    func testPresetsMatchCrystalDiskMark() {
        XCTAssertEqual(Preset.nvme.specs.map { "\($0.title) \($0.detail)" },
                       ["SEQ1M Q8T1", "SEQ128K Q32T1", "RND4K Q32T16", "RND4K Q1T1"])
        XCTAssertEqual(Preset.standard.specs.map { "\($0.title) \($0.detail)" },
                       ["SEQ1M Q8T1", "SEQ1M Q1T1", "RND4K Q32T1", "RND4K Q1T1"])
        XCTAssertEqual(Preset.macOS16K.specs.map { "\($0.title) \($0.detail)" },
                       ["SEQ1M Q8T1", "SEQ128K Q32T1", "RND16K Q32T16", "RND16K Q1T1"])
        for preset in Preset.allCases { XCTAssertEqual(Preset(cliName: preset.cliName), preset) }
        XCTAssertNil(Preset(cliName: "nope"))
    }

    func testBarCalibration() {
        func bar(_ mbps: Double) -> Double {
            barFraction(TestResult(bytesPerSecond: mbps * 1_000_000, iops: 0, avgLatencyMicros: 0))
        }
        XCTAssertEqual(bar(87), 0.49, accuracy: 0.01)
        XCTAssertEqual(bar(14_700), 0.86, accuracy: 0.01)
        XCTAssertEqual(bar(0), 0)
        XCTAssertEqual(bar(1e12), 1)
    }

    func testDisplayValues() {
        let r = TestResult(bytesPerSecond: 1_740_362_000, iops: 1659.7, avgLatencyMicros: 4809.3)
        XCTAssertEqual(displayValue(r, .mbps), "1740.36")
        XCTAssertEqual(displayValue(r, .gbps), "1.740")
        XCTAssertEqual(displayValue(r, .iops), "1659.70")
        XCTAssertEqual(displayValue(r, .micros), "4809.30")
        XCTAssertEqual(placeholderValue(.gbps), "0.000")
        XCTAssertEqual(sizeLabel(1024), "1GiB")
        XCTAssertEqual(sizeLabel(512), "512MiB")
    }

    func testVolumeLabel() {
        let gib: Int64 = 1 << 30
        let v = VolumeOption(id: "/", name: "Macintosh HD", testDirectory: URL(fileURLWithPath: "/tmp"),
                             free: 164 * gib, total: 228 * gib)
        XCTAssertEqual(v.label, "Macintosh HD 28% (64/228GiB)")
    }

    func testDriveDescription() {
        let d = DriveInfo(model: "APPLE SSD AP0256Z", interconnect: "Apple Fabric", location: "Internal", medium: "Solid State")
        XCTAssertEqual(d.description, "APPLE SSD AP0256Z [Apple Fabric, Internal, SSD]")
        XCTAssertEqual(DriveInfo.join(vendor: "Samsung", model: "Portable SSD T5"), "Samsung Portable SSD T5")
        XCTAssertEqual(DriveInfo.join(vendor: "Samsung", model: "Samsung SSD 980"), "Samsung SSD 980")
    }

    /// El informe tiene que salir igual en todos los sistemas (salvo fecha y línea del sistema).
    func testReportFormat() {
        let specs = Preset.nvme.specs
        let report = makeReport(
            specs: specs,
            results: { row, write in
                row == 0 && !write ? TestResult(bytesPerSecond: 1_740_362_000, iops: 1659.7, avgLatencyMicros: 4809.3) : nil
            },
            profile: Preset.nvme.rawValue, sizeMiB: 1024, runs: 3, target: "Disco 28% (64/228GiB)",
            drive: "Modelo [NVMe, Internal, SSD]", duration: 5, interval: 1, date: Date(), comment: "hola")
        let lines = report.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        XCTAssertEqual(lines[1], appTitle)
        XCTAssertEqual(lines[0].count, 78)
        XCTAssertEqual(lines[7], "  SEQ   1MiB (Q=  8, T= 1):   1740.362 MB/s [   1659.7 IOPS] <  4809.30 us>")
        XCTAssertEqual(lines[8], "  SEQ 128KiB (Q= 32, T= 1):      0.000 MB/s [      0.0 IOPS] <     0.00 us>")
        XCTAssertEqual(lines[9], "  RND   4KiB (Q= 32, T=16):      0.000 MB/s [      0.0 IOPS] <     0.00 us>")
        XCTAssertTrue(lines.contains("Profile: NVMe SSD"))
        XCTAssertTrue(lines.contains("   Test: 1 GiB (x3) [Disco 28% (64/228GiB)]"))
        XCTAssertTrue(lines.contains("  Drive: Modelo [NVMe, Internal, SSD]"))
        XCTAssertTrue(lines.contains("   Time: Measure 5 sec / Interval 1 sec"))
        XCTAssertTrue(lines.contains { $0.hasPrefix("     OS: ") })
        XCTAssertTrue(lines.contains("Comment: hola"))
    }

    func testOrphanNames() {
        XCTAssertTrue(DiskBenchmark.isOrphan(".velodisk-ABC.tmp"))
        XCTAssertTrue(DiskBenchmark.isOrphan(".glassdiskmark-ABCDEF.tmp"))       // formato 0.1, sin PID
        XCTAssertFalse(DiskBenchmark.isOrphan(".glassdiskmark-\(currentProcessID())-X.tmp"))
        XCTAssertFalse(DiskBenchmark.isOrphan("otro.tmp"))
    }

    /// Prueba real y corta en la carpeta del paquete (en disco, no en tmpfs).
    func testShortRealRun() throws {
        let directory = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        let bench = DiskBenchmark(config: BenchConfig(directory: directory, fileSize: 16 << 20, duration: 0.2, runs: 1),
                                  cancel: CancelToken())
        var events: [BenchEvent] = []
        let failure = runBenchmark(bench, specs: Preset.nvme.specs, rows: [0, 3], interval: 0) { events.append($0) }
        XCTAssertNil(failure)
        let results = events.compactMap { event -> TestResult? in
            if case let .result(_, r) = event { return r } else { return nil }
        }
        XCTAssertEqual(results.count, 4)
        XCTAssertTrue(results.allSatisfy { $0.bytesPerSecond > 0 && $0.iops > 0 })
        XCTAssertFalse(FileManager.default.fileExists(atPath: bench.fileURL.path), "el archivo de prueba se borra")
    }

#if os(Linux)
    func testMountInfoParsing() {
        let line: Substring = "36 35 259:2 / /media/toni/MI\\040DISCO rw,nosuid,nodev shared:1 - exfat /dev/sda1 rw,uid=1000"
        let entry = Mounts.parse(line)
        XCTAssertEqual(entry?.mountPoint, "/media/toni/MI DISCO")
        XCTAssertEqual(entry?.fsType, "exfat")
        XCTAssertEqual(entry?.source, "/dev/sda1")
        XCTAssertEqual(entry?.readOnly, false)
        XCTAssertEqual(entry.map { displayName(mountPoint: $0.mountPoint) }, "MI DISCO")
        XCTAssertEqual(displayName(mountPoint: "/"), "/")
        XCTAssertEqual(displayName(mountPoint: "/mnt/datos"), "/mnt/datos")
        XCTAssertEqual(unescapeUdev("MI\\x20DISCO"), "MI DISCO")
        XCTAssertEqual(unescapeUdev("Datos"), "Datos")
    }

    func testMemoryFilesystemIsRejected() throws {
        guard isMemoryFilesystem("/dev/shm") else { throw XCTSkip("/dev/shm no es tmpfs aquí") }
        let bench = DiskBenchmark(config: BenchConfig(directory: URL(fileURLWithPath: "/dev/shm"), fileSize: 1 << 20,
                                                      duration: 0.1, runs: 1), cancel: CancelToken())
        XCTAssertThrowsError(try bench.prepare { _ in }) { error in
            guard case BenchError.memoryFilesystem = error else { return XCTFail("\(error)") }
        }
    }
#endif
}
