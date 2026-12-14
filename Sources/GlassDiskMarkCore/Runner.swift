import Foundation

/// Cambios que la ventana tiene que mostrar mientras corre una prueba.
public enum BenchEvent: Sendable {
    /// Texto que va tras el título de la ventana (`Preparing... 45%`); nil, solo el título.
    case status(String?)
    /// Casilla que se está midiendo.
    case active(CellKey?)
    /// Mejor resultado hasta el momento de una casilla.
    case result(CellKey, TestResult)
}

/// Prepara el archivo de prueba y ejecuta las filas indicadas: primero todas las lecturas y luego
/// todas las escrituras, con la pausa `interval` entre pruebas. Bloquea: se llama desde un hilo
/// secundario, y `emit` recibe los cambios desde ese hilo. Borra el archivo al terminar.
/// Devuelve el mensaje de error, o nil si terminó bien o se detuvo.
public func runBenchmark(_ bench: DiskBenchmark, specs: [TestSpec], rows: [Int], interval: Double,
                         emit: (BenchEvent) -> Void) -> String? {
    defer { bench.cleanup() }
    let runs = max(1, bench.config.runs)
    let token = bench.cancel
    do {
        var lastPercent = -1
        try bench.prepare { p in
            let percent = Int(p * 100)
            guard percent != lastPercent else { return }
            lastPercent = percent
            emit(.status("Preparing... \(percent)%"))
        }
        var first = true
        for write in [false, true] {
            for row in rows {
                if !first && interval > 0 {
                    emit(.active(nil))
                    emit(.status("Interval Time"))
                    let end = Date().addingTimeInterval(interval)
                    while Date() < end {
                        if token.isCancelled { throw BenchError.cancelled }
                        Thread.sleep(forTimeInterval: 0.05)
                    }
                }
                first = false
                let spec = specs[row]
                let key = CellKey(row: row, write: write)
                let name = "\(spec.title) \(spec.detail) [\(write ? "Write" : "Read")]"
                emit(.active(key))
                emit(.status("\(name) (1/\(runs))"))
                _ = try bench.run(spec, write: write) { best, done in
                    emit(.result(key, best))
                    if done < runs { emit(.status("\(name) (\(done + 1)/\(runs))")) }
                }
            }
        }
    } catch BenchError.cancelled {
    } catch {
        return error.localizedDescription
    }
    return nil
}
