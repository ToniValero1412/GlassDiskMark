import Foundation
import GlassDiskMarkCore

// PENDIENTE: interfaz de Windows (WinUI). De momento este ejecutable solo tiene el modo terminal,
// el mismo que en Mac y Linux. Ver packaging/windows/README.md.

let arguments = CommandLine.arguments
if arguments.contains("--cli") {
    exit(CLI.run(arguments))
}
print("""
\(appTitle)

La interfaz de Windows todavía está en desarrollo. Mientras tanto, el modo terminal ya funciona:

  GlassDiskMark --cli --size 1024 --duration 5 --runs 3

""")
print(CLI.usage)
