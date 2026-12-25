// swift-tools-version: 5.10
import PackageDescription

#if os(macOS)
let crypto: [Target.Dependency] = []
let cryptoTargets: [Target] = []
#else
let crypto: [Target.Dependency] = ["CryptoKit"]
let cryptoTargets: [Target] = [
    .target(name: "CryptoKit", dependencies: [.product(name: "Crypto", package: "swift-crypto")],
            path: "Sources/Modules/CryptoKit"),
]
#endif

let package = Package(
    name: "ParrotFlowCore",
    platforms: [.macOS("15.0")],
    dependencies: [
        .package(url: "https://github.com/jpsim/Yams.git", from: "5.1.0"),
        .package(url: "https://github.com/apple/swift-crypto.git", "3.0.0" ..< "5.0.0"),
    ],
    targets: [
        .target(name: "FluidAudio", path: "Sources/Modules/FluidAudio"),
        .target(name: "NaturalLanguage", path: "Sources/Modules/NaturalLanguage"),
        .target(name: "MLXLMCommon", path: "Sources/Modules/MLXLMCommon"),
        .executableTarget(
            name: "ParrotFlow",
            dependencies: ["Yams", "FluidAudio", "NaturalLanguage", "MLXLMCommon"] + crypto,
            path: "Sources/ParrotFlow"
        ),
    ] + cryptoTargets
)
