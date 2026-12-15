// swift-tools-version: 6.2
import PackageDescription

let package = Package(
  name: "yap", platforms: [.macOS(.v26)],
  dependencies: [
    .package(url: "https://github.com/FluidInference/FluidAudio.git", exact: "0.18.7", traits: []),
    .package(url: "https://github.com/sparkle-project/Sparkle.git", exact: "2.11.0"),
  ],
  targets: [
    .executableTarget(
      name: "yap", dependencies: ["FluidAudio", "Sparkle"], path: "Sources",
      linkerSettings: [
        .unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])
      ])
  ],
  swiftLanguageModes: [.v5])
