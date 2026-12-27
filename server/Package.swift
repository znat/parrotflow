// swift-tools-version: 5.10
import PackageDescription

let modules = "Sources/Modules/"
#if os(macOS)
let crypto: [Target.Dependency] = []
let cryptoTargets: [Target] = []
#else
let crypto: [Target.Dependency] = ["CryptoKit"]
let cryptoTargets: [Target] = [.target(name: "CryptoKit", path: modules + "CryptoKit")]
#endif

let package = Package(
    name: "ParrotFlowServer",
    platforms: [.macOS("15.0")],
    dependencies: [.package(url: "https://github.com/jpsim/Yams.git", from: "5.1.0")],
    targets: [
        .target(name: "COrt", path: modules + "COrt"),
        .target(name: "OnnxRuntime", dependencies: ["COrt"], path: modules + "OnnxRuntime"),
        .target(name: "CLlama", path: modules + "CLlama", cSettings: [.unsafeFlags(["-O3", "-Wno-deprecated-declarations"])]),
        .target(name: "Llama", dependencies: ["CLlama"], path: modules + "Llama"),
        .target(name: "CoreML", dependencies: ["OnnxRuntime"], path: modules + "CoreML", swiftSettings: [.unsafeFlags(["-O"])]),
        .target(name: "Accelerate", path: modules + "Accelerate", swiftSettings: [.unsafeFlags(["-O"])]),
        .target(name: "FluidAudio", dependencies: ["CoreML", "Accelerate", "OnnxRuntime"], path: modules + "FluidAudio"),
        .target(name: "NaturalLanguage", path: modules + "NaturalLanguage"),
        .target(name: "MLXLMCommon", path: modules + "MLXLMCommon"),
        .executableTarget(
            name: "ParrotFlow",
            dependencies: ["Yams", "FluidAudio", "NaturalLanguage", "MLXLMCommon", "CoreML", "Accelerate", "Llama"] + crypto,
            path: "Sources/ParrotFlow",
            linkerSettings: [.linkedLibrary("_FoundationICU", .when(platforms: [.linux]))]
        ),
    ] + cryptoTargets
)
