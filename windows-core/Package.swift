// swift-tools-version: 5.10
import PackageDescription

// On the Mac the system has its own CryptoKit.
#if os(macOS)
let crypto: [Target.Dependency] = []
let cryptoTargets: [Target] = []
#else
let crypto: [Target.Dependency] = ["CryptoKit"]
let cryptoTargets: [Target] = [.target(name: "CryptoKit", path: "Sources/Modules/CryptoKit")]
#endif

let package = Package(
    name: "ParrotFlowCore",
    platforms: [.macOS("15.0")],
    dependencies: [
        .package(url: "https://github.com/jpsim/Yams.git", from: "5.1.0"),
    ],
    targets: [
        .target(name: "FluidAudio", path: "Sources/Modules/FluidAudio"),
        .target(name: "NaturalLanguage", path: "Sources/Modules/NaturalLanguage"),
        .target(name: "MLXLMCommon", path: "Sources/Modules/MLXLMCommon"),
        .executableTarget(
            name: "ParrotFlow",
            dependencies: ["Yams", "FluidAudio", "NaturalLanguage", "MLXLMCommon"] + crypto,
            path: "Sources/ParrotFlow",
            linkerSettings: [.linkedLibrary("_FoundationICU", .when(platforms: [.windows]))]
        ),
    ] + cryptoTargets
)
