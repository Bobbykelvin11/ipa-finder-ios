import Foundation

/// Looks at a repo's file list (GitHub git tree) and decides whether it has buildable iOS source.
public enum ProjectDetector {
    public struct Detection: Hashable, Sendable {
        public var type: ProjectType
        /// Directory (for Flutter / RN / XcodeGen / .swiftpm) or .xcodeproj / .xcworkspace path, relative to the repo root.
        public var path: String
        public var depth: Int { path.isEmpty ? 0 : path.split(separator: "/").count }
    }

    static let ignoredDirs = ["Pods/", "node_modules/", "Carthage/", ".build/", "vendor/", "third_party/", "ThirdParty/",
                              "External/", "external/", "deps/", "submodules/", ".git/", "build/", "DerivedData/",
                              "Tests/", "Example/", "Examples/", "example/", "examples/", "Demo/", "demo/", "Sample/", "Samples/", "fastlane/"]

    static func ignored(_ p: String) -> Bool {
        for d in ignoredDirs where p.hasPrefix(d) || p.contains("/" + d) { return true }
        return false
    }

    static func dir(of p: String) -> String {
        guard let r = p.range(of: "/", options: .backwards) else { return "" }
        return String(p[..<r.upperBound])  // keeps trailing "/"
    }

    /// All buildable iOS projects, best first.
    public static func detect(paths allPaths: [String]) -> [Detection] {
        let paths = allPaths.filter { !ignored($0) }
        let set = Set(paths)
        let hasSwiftOrObjC = allPaths.contains { $0.hasSuffix(".swift") || $0.hasSuffix(".m") || $0.hasSuffix(".mm") }
        var found: [Detection] = []

        func hasPrefix(_ p: String) -> Bool { paths.contains { $0.hasPrefix(p) } }

        for p in paths {
            let name = (p as NSString).lastPathComponent
            let d = dir(of: p)
            switch name {
            case "pubspec.yaml":
                guard set.contains(d + "lib/main.dart") else { continue }
                if hasPrefix(d + "ios/Runner") || set.contains(d + "ios/Podfile") || hasPrefix(d + "ios/Runner.xcodeproj/") {
                    found.append(.init(type: .flutter, path: d))
                } else {
                    found.append(.init(type: .flutterNoIOS, path: d))
                }
            case "package.json":
                let iosDir = d + "ios/"
                let hasIOS = paths.contains { $0.hasPrefix(iosDir) && ($0.hasSuffix(".xcodeproj/project.pbxproj") || $0 == iosDir + "Podfile") }
                if hasIOS && (set.contains(d + "index.js") || set.contains(d + "index.ts") || set.contains(d + "app.json")
                              || set.contains(d + "metro.config.js") || set.contains(d + "babel.config.js") || set.contains(d + "App.tsx") || set.contains(d + "App.js")) {
                    found.append(.init(type: .reactNative, path: d))
                } else if !hasIOS && (set.contains(d + "app.json") || set.contains(d + "app.config.js") || set.contains(d + "app.config.ts"))
                            && (set.contains(d + "babel.config.js") || set.contains(d + "metro.config.js") || hasPrefix(d + "app/") || set.contains(d + "App.tsx") || set.contains(d + "App.js")) {
                    found.append(.init(type: .expo, path: d))  // must be confirmed from package.json ("expo" dependency)
                }
            case "project.yml", "project.yaml":
                if hasSwiftOrObjC { found.append(.init(type: .xcodegen, path: d)) }
            case "contents.xcworkspacedata":
                let ws = String(d.dropLast())
                if ws.hasSuffix(".xcworkspace"), !ws.contains(".xcodeproj/") { found.append(.init(type: .xcodeWorkspace, path: ws)) }
            case "project.pbxproj":
                let pj = String(d.dropLast())
                if pj.hasSuffix(".xcodeproj") { found.append(.init(type: .xcodeProject, path: pj)) }
            case "Package.swift":
                let pd = String(d.dropLast())
                if pd.hasSuffix(".swiftpm") { found.append(.init(type: .swiftPlaygroundsApp, path: d)) }
            default: break
            }
        }

        // Flutter / RN own their ios/ folder; drop the Xcode entries inside it.
        let owners = found.filter { [.flutter, .reactNative].contains($0.type) }.map(\.path)
        found.removeAll { det in
            (det.type == .xcodeProject || det.type == .xcodeWorkspace) && owners.contains { o in det.path.hasPrefix(o + "ios/") }
        }
        // A workspace next to its project wins; drop the duplicate project.
        let wsDirs = Set(found.filter { $0.type == .xcodeWorkspace }.map { dir(of: $0.path) })
        found.removeAll { $0.type == .xcodeProject && wsDirs.contains(dir(of: $0.path)) }
        // XcodeGen generates the project; drop committed projects in the same folder.
        let genDirs = Set(found.filter { $0.type == .xcodegen }.map(\.path))
        found.removeAll { ($0.type == .xcodeProject || $0.type == .xcodeWorkspace) && genDirs.contains(dir(of: $0.path)) }

        let rank: [ProjectType: Int] = [.flutter: 0, .reactNative: 1, .xcodegen: 2, .xcodeWorkspace: 3, .xcodeProject: 4,
                                        .swiftPlaygroundsApp: 5, .expo: 6, .flutterNoIOS: 7]
        func key(_ d: Detection) -> Int { rank[d.type]! + 3 * d.depth }
        return found.sorted { a, b in key(a) != key(b) ? key(a) < key(b) : a.path < b.path }
    }

    /// True if a project.pbxproj targets iOS, false if it clearly targets only macOS/tvOS/watchOS, nil if unknown.
    public static func pbxprojSupportsIOS(_ text: String) -> Bool? {
        if text.contains("iphoneos") || text.contains("IPHONEOS_DEPLOYMENT_TARGET") || text.contains("TARGETED_DEVICE_FAMILY") { return true }
        if text.contains("SDKROOT = macosx") || text.contains("SDKROOT = appletvos") || text.contains("SDKROOT = watchos") { return false }
        return nil
    }

    /// package.json: is this really React Native / Expo?
    public static func packageJSONKind(_ data: Data) -> (reactNative: Bool, expo: Bool) {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return (false, false) }
        var deps: [String: Any] = [:]
        for k in ["dependencies", "devDependencies", "peerDependencies"] {
            (obj[k] as? [String: Any])?.forEach { deps[$0.key] = $0.value }
        }
        return (deps["react-native"] != nil, deps["expo"] != nil)
    }
}
