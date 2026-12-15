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
        .target(
            name: "FieldSupport", dependencies: ["Desktop", "Flight"], path: "Scripts/Field",
            exclude: ["FieldPad.swift", "FieldMain.swift", "README.md", "run.sh", "build.sh"],
            sources: ["FieldRoutine.swift"]),
        .testTarget(name: "BellyflopTests", dependencies: ["Bellyflop", "Flight", "Voice", "FieldSupport"]),
        .testTarget(name: "FlightTests", dependencies: ["Flight"]),
        .testTarget(name: "DesktopTests", dependencies: ["Desktop", "Flight"]),
        .testTarget(name: "VoiceTests", dependencies: ["Voice"]),
        .testTarget(name: "ProvidersTests", dependencies: ["Providers"]),
    ]
)
