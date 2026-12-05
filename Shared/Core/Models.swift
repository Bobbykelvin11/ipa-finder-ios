import Foundation

/// What kind of link the user gave us.
public enum LinkKind: Codable, Hashable, Sendable {
    case github(owner: String, repo: String, tag: String?)
    case directIPA(URL)
    case altSource(URL)
    case appStore(id: String, country: String)
    case playStore(package: String)
    case fdroid(package: String)
    case web(URL)
    case search(String)
    case blocked(host: String)

    public var label: String {
        switch self {
        case .github: return "GitHub"
        case .directIPA: return "Direct IPA link"
        case .altSource: return "AltStore / SideStore source"
        case .appStore: return "App Store"
        case .playStore: return "Google Play"
        case .fdroid: return "F-Droid"
        case .web: return "Website"
        case .search: return "App name search"
        case .blocked: return "Blocked site"
        }
    }
}

public enum CandidateSource: String, Codable, Hashable, Sendable {
    case githubRelease, altSource, directLink, webpage, factoryBuild, repoFile, actionsArtifact

    public var label: String {
        switch self {
        case .githubRelease: return "GitHub release"
        case .altSource: return "AltStore source"
        case .directLink: return "Direct link"
        case .webpage: return "Official website"
        case .factoryBuild: return "Built by IPA Factory"
        case .repoFile: return "File in the repo"
        case .actionsArtifact: return "GitHub Actions build"
        }
    }
}

/// How sure we are this IPA really is the app the user asked for.
public enum Trust: String, Codable, Hashable, Sendable {
    case official     // published by the project / developer itself
    case curated      // from a curated AltStore/SideStore source
    case unofficial   // a repo with a similar name: double-check it

    public var label: String {
        switch self {
        case .official: return "Official"
        case .curated: return "Trusted source"
        case .unofficial: return "Similar name – check it"
        }
    }
}

/// A downloadable, sideloadable IPA.
public struct IPACandidate: Codable, Hashable, Identifiable, Sendable {
    public var id: String { downloadURL.absoluteString }
    public var name: String
    public var version: String?
    public var fileName: String
    public var downloadURL: URL
    public var sizeBytes: Int64?
    public var source: CandidateSource
    public var sourceLabel: String
    public var trust: Trust
    public var pageURL: URL?
    public var bundleID: String?
    public var published: String?
    public var iconURL: URL?
    /// nil / .ipa = a plain IPA. .zip = a zip that should contain an IPA. .artifact = a GitHub Actions artifact (zip, needs a token).
    public var container: IPAContainer?
    /// Set for Actions artifacts that have expired.
    public var expired: Bool?

    public var kind: IPAContainer { container ?? .ipa }
    public var needsToken: Bool { kind == .artifact }

    public init(name: String, version: String? = nil, fileName: String, downloadURL: URL, sizeBytes: Int64? = nil,
                source: CandidateSource, sourceLabel: String, trust: Trust, pageURL: URL? = nil,
                bundleID: String? = nil, published: String? = nil, iconURL: URL? = nil, container: IPAContainer? = nil,
                expired: Bool? = nil) {
        self.name = name; self.version = version; self.fileName = fileName; self.downloadURL = downloadURL
        self.sizeBytes = sizeBytes; self.source = source; self.sourceLabel = sourceLabel; self.trust = trust
        self.pageURL = pageURL; self.bundleID = bundleID; self.published = published; self.iconURL = iconURL
        self.container = container; self.expired = expired
    }
}

public enum IPAContainer: String, Codable, Hashable, Sendable {
    case ipa, zip, artifact
    public var label: String {
        switch self {
        case .ipa: return "IPA"
        case .zip: return "ZIP with IPA"
        case .artifact: return "Actions artifact"
        }
    }
}

public enum ProjectType: String, Codable, Hashable, Sendable, CaseIterable {
    case flutter, flutterNoIOS, reactNative, expo, xcodegen, xcodeWorkspace, xcodeProject, swiftPlaygroundsApp

    public var displayName: String {
        switch self {
        case .flutter: return "Flutter"
        case .flutterNoIOS: return "Flutter (Android-only, iOS project generated)"
        case .reactNative: return "React Native"
        case .expo: return "Expo / React Native (iOS project generated)"
        case .xcodegen: return "XcodeGen project"
        case .xcodeWorkspace: return "Xcode workspace"
        case .xcodeProject: return "Xcode project"
        case .swiftPlaygroundsApp: return "Swift Playgrounds app (.swiftpm)"
        }
    }

    /// Builds that generate a missing iOS project are much less likely to work.
    public var experimental: Bool { self == .flutterNoIOS || self == .expo || self == .swiftPlaygroundsApp }
}

/// A repo the IPA Factory can try to build.
public struct BuildOption: Codable, Hashable, Identifiable, Sendable {
    public var id: String { repoURL.absoluteString + "#" + (projectPath ?? "") }
    public var repoURL: URL
    public var displayName: String
    public var ref: String?
    public var projectType: ProjectType?   // nil = let the factory auto-detect
    public var projectPath: String?
    public var note: String?
    public var stars: Int?

    public init(repoURL: URL, displayName: String, ref: String? = nil, projectType: ProjectType? = nil,
                projectPath: String? = nil, note: String? = nil, stars: Int? = nil) {
        self.repoURL = repoURL; self.displayName = displayName; self.ref = ref; self.projectType = projectType
        self.projectPath = projectPath; self.note = note; self.stars = stars
    }
}

/// Extra links: the App Store page, open-source alternatives to inspect, etc.
public struct RelatedLink: Codable, Hashable, Identifiable, Sendable {
    public enum Kind: String, Codable, Sendable { case appStore, repo, website }
    public var id: String { url.absoluteString }
    public var title: String
    public var subtitle: String?
    public var url: URL
    public var kind: Kind
    public init(title: String, subtitle: String? = nil, url: URL, kind: Kind) {
        self.title = title; self.subtitle = subtitle; self.url = url; self.kind = kind
    }
}

public struct ResolveResult: Codable, Hashable, Sendable {
    public var input: String
    public var kind: LinkKind
    public var title: String
    public var subtitle: String?
    public var iconURL: URL?
    public var notes: [String]
    public var candidates: [IPACandidate]
    public var buildOptions: [BuildOption]
    public var related: [RelatedLink]

    public init(input: String, kind: LinkKind, title: String, subtitle: String? = nil, iconURL: URL? = nil,
                notes: [String] = [], candidates: [IPACandidate] = [], buildOptions: [BuildOption] = [],
                related: [RelatedLink] = []) {
        self.input = input; self.kind = kind; self.title = title; self.subtitle = subtitle; self.iconURL = iconURL
        self.notes = notes; self.candidates = candidates; self.buildOptions = buildOptions; self.related = related
    }

    /// Removes duplicates while keeping the first (best) entry.
    public mutating func dedupe() {
        var seen = Set<String>()
        candidates = candidates.filter { seen.insert($0.downloadURL.absoluteString.lowercased()).inserted }
        var seenB = Set<String>()
        buildOptions = buildOptions.filter { seenB.insert($0.repoURL.absoluteString.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "/"))).inserted }
        var seenR = Set<String>()
        let repoSet = Set(buildOptions.map { $0.repoURL.absoluteString.lowercased() })
        related = related.filter { !repoSet.contains($0.url.absoluteString.lowercased()) && seenR.insert($0.url.absoluteString.lowercased()).inserted }
        var seenN = Set<String>()
        notes = notes.filter { seenN.insert($0).inserted }
    }
}
