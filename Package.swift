// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Bellyflop",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "Bellyflop", targets: ["Bellyflop"])],
    targets: [
        .target(name: "Flight"),
        .target(name: "Desktop", dependencies: ["Flight"]),
        .target(name: "Voice"),
        .target(name: "Providers"),
        .executableTarget(name: "Bellyflop", dependencies: ["Flight", "Desktop", "Voice", "Providers"]),
        .testTarget(name: "BellyflopTests", dependencies: ["Bellyflop", "Flight"]),
        .testTarget(name: "FlightTests", dependencies: ["Flight"]),
        .testTarget(name: "DesktopTests", dependencies: ["Desktop", "Flight"]),
        .testTarget(name: "VoiceTests", dependencies: ["Voice"]),
        .testTarget(name: "ProvidersTests", dependencies: ["Providers"]),
    ]
)
