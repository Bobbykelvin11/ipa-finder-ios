import Foundation

/// IPA Finder only offers legitimately published IPAs. These sites and words point at cracked,
/// decrypted or tweaked ("++") copies of paid / closed apps, so they are never fetched or shown.
public enum Blocklist {
    public static let hosts: [String] = [
        "iosgods.com", "appdb.to", "appdb.store", "appdb.cc", "ipaomtk.com", "ipalibrary.me", "iosninja.io",
        "ipa4fun.com", "tutuapp.vip", "tutuapp.com", "tweakbox.mobi", "pandahelp.vip", "panda-helper.com",
        "appvalley.vip", "ignition.fun", "cypwn.xyz", "ipaspot.app", "iphonecake.com", "appcake.net",
        "decrypt.day", "armconverter.com", "ipadecrypt.com", "iosipas.com", "ipa.vin", "nabzclan.vip",
        "4pda.to", "4pda.ru", "scarlet.ios", "usescarlet.com", "esign.yyyue.xyz", "app.ipa.store",
        "ipaarchive.com", "apptesters.org", "repo.apptesters.org", "iosmode.com", "ipa-apps.me",
        "iosgame.com", "hackyouriphone.org", "ipabox.store", "baller.store", "appsnoob.com",
    ]

    /// Lower-cased fragments that mark modded / cracked builds of other people's apps.
    public static let words: [String] = [
        "crack", "cracked", "decrypted", "decrypt", "tweaked", "++", "premium unlocked", "unlocked", "modded",
        "mod menu", "hacked", "pirate", "piracy", "jailed tweak", "sideloadable tweak", "ytlite", "uyou",
        "watusi", "rocketgram", "spotilife", "eeveespotify", "instagram rocket", "bhtwitter", "appdb",
    ]

    public static func isBlocked(host: String?) -> Bool {
        guard let h = host?.lowercased() else { return false }
        return hosts.contains { h == $0 || h.hasSuffix("." + $0) }
    }

    public static func isBlocked(url: URL?) -> Bool { isBlocked(host: url?.host) }

    public static func isSuspicious(_ text: String?) -> Bool {
        guard let t = text?.lowercased(), !t.isEmpty else { return false }
        for w in words {
            if w.count <= 3 || w.contains(" ") || w == "++" {
                if t.contains(w) { return true }
            } else if t.range(of: "\\b\(NSRegularExpression.escapedPattern(for: w))", options: .regularExpression) != nil {
                return true
            }
        }
        return false
    }
}
