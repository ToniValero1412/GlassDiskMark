import Foundation
import GlassDiskMarkCore

let arguments = CommandLine.arguments
if arguments.contains("--cli") {
    exit(CLI.run(arguments))
}
let app = LinuxApp(options: LaunchOptions(arguments))
exit(app.run())
