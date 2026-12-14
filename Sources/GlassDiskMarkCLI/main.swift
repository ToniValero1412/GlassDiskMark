import Foundation
import GlassDiskMarkCore

// Solo el modo terminal, sin interfaz gráfica: sirve en servidores y no necesita GTK.
exit(CLI.run(CommandLine.arguments))
