import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

/// Which AI engines can run on this phone.
enum AIEngines {
    /// Apple's on-device model (iOS 26+, Apple Intelligence on, free, private). nil when not available.
    static func apple() -> QueryPlanner? {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *), AppleIntelligencePlanner.isAvailable { return AppleIntelligencePlanner() }
        #endif
        return nil
    }

    /// Human-readable status for Settings.
    static func appleStatus() -> (ok: Bool, text: String) {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) { return AppleIntelligencePlanner.status }
        #endif
        return (false, "Needs iOS 26 or later with Apple Intelligence – not available on this iPhone")
    }

    /// Groq first when the user added a key (smarter), then Apple on-device, then the built-in keywords (always on).
    static func planners(http: HTTPClient) -> [QueryPlanner] {
        var list: [QueryPlanner] = []
        if let key = Keychain.read(account: Keychain.groqAccount), !key.isEmpty { list.append(GroqPlanner(http: http, apiKey: key)) }
        if let a = apple() { list.append(a) }
        return list
    }

    static var activeName: String {
        if Keychain.read(account: Keychain.groqAccount) != nil { return "Groq" }
        if apple() != nil { return "Apple on-device AI" }
        return "Built-in keywords"
    }
}

#if canImport(FoundationModels)
@available(iOS 26.0, *)
struct AppleIntelligencePlanner: QueryPlanner {
    var name: String { "Apple on-device AI" }

    static var isAvailable: Bool {
        if case .available = SystemLanguageModel.default.availability { return true }
        return false
    }

    static var status: (ok: Bool, text: String) {
        switch SystemLanguageModel.default.availability {
        case .available: return (true, "Ready – runs on this iPhone, nothing leaves the device")
        case .unavailable(let reason):
            switch reason {
            case .deviceNotEligible: return (false, "This iPhone doesn't support Apple Intelligence")
            case .appleIntelligenceNotEnabled: return (false, "Turn on Apple Intelligence in Settings → Apple Intelligence & Siri")
            case .modelNotReady: return (false, "The model is still downloading – try again later")
            @unknown default: return (false, "Not available right now")
            }
        }
    }

    func plan(for text: String) async throws -> QueryPlan {
        let session = LanguageModelSession(instructions: QueryPlan.instructions)
        let response = try await session.respond(to: String(text.prefix(300)))
        return try QueryPlan.parse(response.content, engine: name)
    }
}
#endif
