// swift-tools-version: 6.2
// speaker-diarize: the runtime adapter for the "区分说话人" role. A separate executable so a model crash cannot take
// the app down and the app itself builds without FluidAudio. FluidAudio is pinned to v0.18.8 (fetch_fluidaudio.sh
// checks out that tag shallowly and verifies its commit); only its Diarizer trait is built.
import PackageDescription

let package = Package(
    name: "speaker-diarize",
    platforms: [.macOS(.v14)],
    dependencies: [
        .package(path: "vendor/FluidAudio", traits: ["Diarizer"]),
    ],
    targets: [
        .executableTarget(
            name: "speaker-diarize",
            dependencies: [.product(name: "FluidAudio", package: "FluidAudio")],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
    ]
)
