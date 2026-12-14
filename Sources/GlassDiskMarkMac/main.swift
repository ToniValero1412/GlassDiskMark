import Foundation
import GlassDiskMarkCore

let arguments = CommandLine.arguments
if arguments.contains("--cli") {
    exit(CLI.run(arguments))
}
GlassDiskMarkApp.main()
