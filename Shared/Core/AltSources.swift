import Foundation

/// Curated AltStore / SideStore sources that publish their own (or open-source) apps.
/// The user can edit this list in Settings. Sources that redistribute tweaked or cracked apps are not included.
public struct AltSourceRef: Codable, Hashable, Identifiable, Sendable {
    public var id: String { url.absoluteString }
    public var name: String
    public var url: URL
    public init(name: String, url: URL) { self.name = name; self.url = url }
}

public enum AltSources {
    public static let defaults: [AltSourceRef] = [
        ("AltStore", "https://cdn.altstore.io/file/altstore/apps.json"),
        ("SideStore", "https://apps.sidestore.io"),
        ("SideStore Team Picks", "https://community-apps.sidestore.io/sidecommunity.json"),
        ("AltStore Complete (Quark)", "https://quarksources.github.io/altstore-complete.json"),
        ("UTM", "https://alt.getutm.app"),
        ("Provenance", "https://provenance-emu.com/apps.json"),
        ("iSH", "https://ish.app/altstore.json"),
        ("Flycast", "https://flyinghead.github.io/flycast-builds/altstore.json"),
        ("Amethyst / PojavLauncher", "https://alt.crystall1ne.dev"),
        ("DolphiniOS (OatmealDome)", "https://altstore.oatmealdome.me"),
        ("Aidoku", "https://raw.githubusercontent.com/Aidoku/Aidoku/altstore/apps.json"),
        ("PokeMMO", "https://pokemmo.com/altstore/"),
    ].compactMap { name, s in URL(string: s).map { AltSourceRef(name: name, url: $0) } }
}
