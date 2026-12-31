// swift-tools-version: 6.0
import PackageDescription

let vendor = Context.packageDirectory + "/Vendor"
// Fast rebuilds while working on the design: scripts/build-app.sh quick
let quick = Context.environment["QUICK"] != nil
let package = Package(
    name: "Sprechfeld", platforms: [.macOS(.v14)],
    dependencies: [.package(url: "https://github.com/FluidInference/FluidAudio", exact: "0.18.8")],
    targets: [
        .systemLibrary(name: "CTranscribe", path: "Vendor/CTranscribe"),
        // Swift wrapper from transcribe.cpp 0.6.0; Vendor/lib is built by scripts/build-runtime.sh.
        .target(name: "TranscribeCpp", dependencies: ["CTranscribe"], path: "Vendor/TranscribeCpp",
                linkerSettings: [.unsafeFlags(["-L", vendor + "/lib"])]),
        .target(name: "Caught"),
        .executableTarget(
            name: "Sprechfeld",
            dependencies: ["Caught", "TranscribeCpp", .product(name: "FluidAudio", package: "FluidAudio")],
            swiftSettings: quick ? [.unsafeFlags(["-Onone", "-no-whole-module-optimization"])] : [],
            linkerSettings: [.unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks",
                                           "-Xlinker", "-rpath", "-Xlinker", vendor + "/lib"])])
    ], swiftLanguageModes: [.v5])
