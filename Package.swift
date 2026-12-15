// swift-tools-version: 6.2
import PackageDescription

let package = Package(
  name: "yap", platforms: [.macOS(.v26)],
  dependencies: [
    .package(url: "https://github.com/FluidInference/FluidAudio.git", exact: "0.18.7", traits: [])
  ],
  targets: [.executableTarget(name: "yap", dependencies: ["FluidAudio"], path: "Sources")],
  swiftLanguageModes: [.v5])
