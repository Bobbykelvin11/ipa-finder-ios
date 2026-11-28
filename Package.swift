// swift-tools-version:5.9
// Lets CI (and Linux) run the pure-Swift resolver unit tests with `swift test`.
// The iOS app itself is built by XcodeGen + xcodebuild.
import PackageDescription

let package = Package(
    name: "IPAFinderCore",
    platforms: [.macOS(.v13), .iOS(.v16)],
    targets: [
        .target(name: "IPAFinderCore", path: "Shared/Core"),
        .executableTarget(name: "ipafinder-probe", dependencies: ["IPAFinderCore"], path: "Probe"),
        .testTarget(name: "IPAFinderCoreTests", dependencies: ["IPAFinderCore"], path: "Tests/IPAFinderCoreTests",
                    resources: [.copy("Fixtures")]),
    ]
)
