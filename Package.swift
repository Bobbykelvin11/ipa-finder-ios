// swift-tools-version:5.9
// Lets CI (and Linux) run the pure-Swift resolver unit tests with `swift test`.
// The iOS app itself is built by XcodeGen + xcodebuild.
import PackageDescription

let package = Package(
    name: "IPAFinderCore",
    platforms: [.macOS(.v13), .iOS(.v16)],
    dependencies: [
        .package(url: "https://github.com/weichsel/ZIPFoundation", from: "0.9.19"),
    ],
    targets: [
        .target(name: "IPAFinderCore", path: "Shared/Core"),
        .target(name: "IPAFinderZip", dependencies: ["ZIPFoundation"], path: "Shared/Zip"),
        .executableTarget(name: "ipafinder-probe", dependencies: ["IPAFinderCore", "IPAFinderZip"], path: "Probe"),
        .testTarget(name: "IPAFinderCoreTests", dependencies: ["IPAFinderCore", "IPAFinderZip"], path: "Tests/IPAFinderCoreTests",
                    resources: [.copy("Fixtures")]),
    ]
)
