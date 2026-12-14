// swift-tools-version:6.0
import PackageDescription

// Un solo paquete para los tres sistemas: el motor (GlassDiskMarkCore) y el modo terminal son
// comunes; cada sistema compila además su propia interfaz.

var products: [Product] = [
    .executable(name: "glassdiskmark-cli", targets: ["GlassDiskMarkCLI"]),
]

var targets: [Target] = [
    .target(name: "CSystem"),
    .target(name: "GlassDiskMarkCore", dependencies: ["CSystem"]),
    .executableTarget(name: "GlassDiskMarkCLI", dependencies: ["GlassDiskMarkCore"]),
    .testTarget(name: "GlassDiskMarkCoreTests", dependencies: ["GlassDiskMarkCore"]),
]

#if os(macOS)
// SwiftUI + AppKit. build.sh la empaqueta como GlassDiskMark.app.
products.append(.executable(name: "GlassDiskMark", targets: ["GlassDiskMarkMac"]))
targets.append(.executableTarget(name: "GlassDiskMarkMac", dependencies: ["GlassDiskMarkCore"]))
#elseif os(Linux)
// GTK 4 directamente desde Swift, sin más dependencias que la propia GTK.
products.append(.executable(name: "glassdiskmark", targets: ["GlassDiskMarkLinux"]))
targets += [
    .systemLibrary(name: "CGtk", pkgConfig: "gtk4",
                   providers: [.apt(["libgtk-4-dev"]), .yum(["gtk4-devel"])]),
    .executableTarget(name: "GlassDiskMarkLinux", dependencies: ["GlassDiskMarkCore", "CGtk"]),
]
#elseif os(Windows)
// Pendiente: interfaz de Windows. De momento el ejecutable solo tiene el modo terminal.
products.append(.executable(name: "GlassDiskMark", targets: ["GlassDiskMarkWindows"]))
targets.append(.executableTarget(name: "GlassDiskMarkWindows", dependencies: ["GlassDiskMarkCore"]))
#endif

let package = Package(
    name: "GlassDiskMark",
    platforms: [.macOS(.v15)],
    products: products,
    targets: targets,
    swiftLanguageModes: [.v5]
)
