// swift-tools-version: 6.2
import PackageDescription

let package = Package(
  name: "IOSCommon",
  platforms: [.iOS(.v18), .macOS(.v15)],
  products: [.library(name: "IOSCommon", targets: ["IOSCommon"])],
  targets: [
    .target(name: "IOSCommon"),
    .testTarget(name: "IOSCommonTests", dependencies: ["IOSCommon"]),
  ],
  swiftLanguageModes: [.v6]
)
