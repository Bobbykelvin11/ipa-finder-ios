import Foundation

struct HistoryItem: Codable, Identifiable, Hashable {
    enum Kind: String, Codable { case found, built, downloaded, failed }
    var id = UUID()
    var date = Date()
    var kind: Kind
    var title: String
    var input: String
    var candidate: IPACandidate?
    var localFileName: String?
    var runURL: URL?
    var detail: String?
}

@MainActor
final class HistoryStore: ObservableObject {
    @Published private(set) var items: [HistoryItem] = Storage.load([HistoryItem].self, "history.json") ?? []

    func add(_ item: HistoryItem) {
        // one entry per IPA url / input+kind, newest on top
        items.removeAll { old in
            (item.candidate != nil && old.candidate?.downloadURL == item.candidate?.downloadURL && old.kind == item.kind)
                || (item.candidate == nil && old.candidate == nil && old.input == item.input && old.kind == item.kind)
        }
        items.insert(item, at: 0)
        if items.count > 300 { items.removeLast(items.count - 300) }
        persist()
    }

    func remove(at offsets: IndexSet) { items.remove(atOffsets: offsets); persist() }
    func clear() { items.removeAll(); persist() }
    private func persist() { Storage.save(items, "history.json") }
}
