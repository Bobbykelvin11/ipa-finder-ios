import SwiftUI
import UIKit

// MARK: one download's live status + controls

/// Progress bar, size, speed, Cancel / Retry and – once done – Share / Open in and Save to Files.
struct DownloadStatusView: View {
    @EnvironmentObject var downloads: DownloadManager
    let item: DownloadItem
    var showLog = false
    @State private var share: ShareItem?
    @State private var export: ShareItem?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if showLog { LogLines(lines: item.log, running: item.isActive) }
            switch item.state {
            case .queued, .downloading:
                if let f = item.fraction { ProgressView(value: f).tint(Theme.green) } else { ProgressView().tint(Theme.green).frame(maxWidth: .infinity, alignment: .leading) }
                HStack {
                    Text(sizeLine).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    Spacer()
                    Button { downloads.cancel(item.id) } label: { Label("Cancel", systemImage: "xmark.circle.fill") }
                        .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                }
            case .extracting:
                HStack(spacing: 8) {
                    ProgressView().tint(Theme.green)
                    Text(item.candidate.kind == .ipa ? "Checking the IPA…" : "Unzipping the IPA…").font(.caption).foregroundStyle(.secondary)
                }
            case .failed, .cancelled:
                if let e = item.error, item.state == .failed { Text(e).font(.caption).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true) }
                HStack(spacing: 8) {
                    Button { downloads.retry(item.id) } label: {
                        Label(item.resumable ? "Resume" : "Retry", systemImage: "arrow.clockwise")
                    }.buttonStyle(PrimaryButtonStyle())
                    Button(role: .destructive) { downloads.remove(item.id) } label: { Image(systemName: "trash") }
                        .buttonStyle(SecondaryButtonStyle()).frame(width: 54)
                }
            case .done:
                let urls = item.fileURLs
                if urls.isEmpty {
                    Text("The file was deleted.").font(.caption).foregroundStyle(.secondary)
                    Button { downloads.retry(item.id) } label: { Label("Download again", systemImage: "arrow.down.circle.fill") }
                        .buttonStyle(PrimaryButtonStyle())
                }
                ForEach(urls, id: \.self) { u in
                    VStack(alignment: .leading, spacing: 6) {
                        Label("\(u.lastPathComponent) · \(FileRow.size(u))", systemImage: "checkmark.circle.fill")
                            .font(.caption.weight(.semibold)).foregroundStyle(Theme.green).lineLimit(1)
                        HStack(spacing: 8) {
                            Button { share = ShareItem(url: u) } label: { Label("Open in…", systemImage: "square.and.arrow.up") }
                                .buttonStyle(PrimaryButtonStyle())
                            Button { export = ShareItem(url: u) } label: { Label("Save to Files", systemImage: "folder") }
                                .buttonStyle(SecondaryButtonStyle())
                        }
                    }
                }
                if !urls.isEmpty {
                    Text("Install: Open in… → AltStore or SideStore, or AirDrop / Files to your computer for Sideloadly.")
                        .font(.caption2).foregroundStyle(.secondary)
                }
            }
        }
        .sheet(item: $share) { ActivityView(items: [$0.url]) }
        .sheet(item: $export) { ExportPicker(url: $0.url) }
    }

    var sizeLine: String {
        var s = item.received.fileSize
        if item.expected > 0 { s += " of " + item.expected.fileSize }
        if item.speed > 1 { s += " · " + Int64(item.speed).fileSize + "/s" }
        if item.speed > 1, item.expected > item.received {
            let left = Double(item.expected - item.received) / item.speed
            s += left < 60 ? " · \(Int(left))s left" : " · \(Int(left / 60))m left"
        }
        return item.state == .queued && item.received == 0 ? "Connecting…" : s
    }
}

/// The step-by-step log ("Checking GitHub releases…", "Found iSH.ipa (4.6 MB)…").
struct LogLines: View {
    let lines: [String]
    var running: Bool
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(Array(lines.suffix(10).enumerated()), id: \.offset) { i, line in
                let last = i == min(lines.count, 10) - 1
                HStack(alignment: .top, spacing: 6) {
                    if last && running { ProgressView().scaleEffect(0.6).frame(width: 14, height: 14) }
                    else { Image(systemName: icon(line)).font(.caption2).foregroundStyle(color(line)).frame(width: 14) }
                    Text(line).font(.caption).foregroundStyle(last ? .primary : .secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
    func icon(_ l: String) -> String {
        let x = l.lowercased()
        if x.hasPrefix("found") || x.hasPrefix("saved") || x.hasPrefix("downloaded") || x.hasPrefix("unzipped") || x.hasPrefix("already") { return "checkmark.circle.fill" }
        if x.contains("error") || x.contains("failed") || x.hasPrefix("no ") || x.contains("http ") { return "exclamationmark.circle.fill" }
        return "circle.fill"
    }
    func color(_ l: String) -> Color {
        switch icon(l) {
        case "checkmark.circle.fill": return Theme.green
        case "exclamationmark.circle.fill": return .orange
        default: return .secondary.opacity(0.5)
        }
    }
}

// MARK: the Find tab's live card for a pasted / shared link

struct FetchCard: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var downloads: DownloadManager
    let fetch: FetchState
    @State private var tokenSheet = false

    var body: some View {
        let item = fetch.downloadID.flatMap { downloads.item($0) }
        Card {
            HStack(alignment: .top, spacing: 12) {
                AppIconView(url: nil, systemName: item?.state == .done ? "checkmark.circle.fill" : "arrow.down.circle.fill", size: 46)
                VStack(alignment: .leading, spacing: 3) {
                    Text(item?.title ?? fetch.title).font(.headline).lineLimit(2)
                    Text(fetch.subtitle ?? fetch.link).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 0)
                if fetch.running {
                    Button("Stop") { model.cancelFetch() }.font(.subheadline.weight(.semibold))
                }
            }
            LogLines(lines: fetch.log + Array(item?.log.dropFirst() ?? []), running: fetch.running || item?.isActive == true)
            if let item { DownloadStatusView(item: item) }

            ForEach(fetch.notes, id: \.self) { n in
                Label(n, systemImage: "info.circle.fill").font(.caption).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            }
            if fetch.needsToken && !model.hasToken {
                Button { tokenSheet = true } label: { Label("Add GitHub token (free, one time)", systemImage: "key.fill") }
                    .buttonStyle(PrimaryButtonStyle())
            }
            if !fetch.running, fetch.choices.count > (item == nil ? 0 : 1) {
                Divider()
                Text(fetch.choices.count == 1 ? "FILE" : "PICK A FILE").font(.caption.weight(.bold)).foregroundStyle(.secondary)
                ForEach(fetch.choices.prefix(12)) { c in ChoiceRow(candidate: c, current: item?.candidate.downloadURL == c.downloadURL) }
            }
        }
        .sheet(isPresented: $tokenSheet) {
            NavigationStack { TokenSetupView(onDone: { tokenSheet = false; model.retryFetch() }) }.inAppBrowser()
        }
    }
}

struct ChoiceRow: View {
    @EnvironmentObject var model: AppModel
    let candidate: IPACandidate
    var current = false
    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: candidate.kind == .ipa ? "shippingbox.fill" : "doc.zipper").foregroundStyle(Theme.green).frame(width: 22)
            VStack(alignment: .leading, spacing: 2) {
                Text(candidate.fileName.removingPercentEncoding ?? candidate.fileName).font(.subheadline.weight(.semibold)).lineLimit(1)
                Text([candidate.version, candidate.sizeBytes.map { $0.fileSize }, candidate.kind == .ipa ? nil : candidate.kind.label,
                      candidate.expired == true ? "expired" : nil].compactMap { $0 }.joined(separator: " · "))
                    .font(.caption2).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            if current { Image(systemName: "checkmark").foregroundStyle(Theme.green) }
            else {
                Button { model.startFetchDownload(candidate) } label: { Image(systemName: "arrow.down.circle.fill").font(.title3) }
                    .disabled(candidate.expired == true)
            }
        }
    }
}

// MARK: Downloads tab

struct DownloadsView: View {
    @EnvironmentObject var downloads: DownloadManager
    @EnvironmentObject var model: AppModel
    @State private var share: ShareItem?
    @State private var export: ShareItem?
    @State private var link = ""

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack {
                        TextField("Paste any IPA or GitHub link", text: $link)
                            .textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
                            .onSubmit(go)
                        Button { if let s = UIPasteboard.general.string { link = s; go() } } label: { Image(systemName: "doc.on.clipboard") }
                        Button(action: go) { Image(systemName: "arrow.down.circle.fill").font(.title3) }.disabled(link.isEmpty)
                    }
                } footer: { Text("Downloads happen inside IPA Finder – you'll see every step in the Find tab.") }

                let unfinished = downloads.items.filter { $0.state != .done }
                if !unfinished.isEmpty {
                    Section("In progress & failed") {
                        ForEach(unfinished) { it in
                            VStack(alignment: .leading, spacing: 6) {
                                Text(it.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                                Text(it.candidate.fileName.removingPercentEncoding ?? it.candidate.fileName).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                                DownloadStatusView(item: it)
                            }
                            .padding(.vertical, 4)
                        }
                        .onDelete { idx in idx.map { unfinished[$0].id }.forEach(downloads.remove) }
                    }
                }

                Section {
                    if downloads.files.isEmpty {
                        Text("No IPAs yet. Paste a link above or in the Find tab, or share a link to IPA Finder from Safari.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    ForEach(downloads.files, id: \.self) { f in
                        FileRow(file: f, item: downloads.owner(of: f), share: { share = ShareItem(url: f) }, export: { export = ShareItem(url: f) })
                    }
                    .onDelete { idx in idx.map { downloads.files[$0] }.forEach(downloads.delete) }
                } header: { Text("IPA files") } footer: {
                    Text("Also in the Files app → On My iPhone → IPA Finder → IPAs. To install: Open in… → AltStore or SideStore, or send the file to your computer and use Sideloadly.")
                }
            }
            .navigationTitle("Downloads")
            .toolbar {
                if downloads.items.contains(where: { !$0.isActive && $0.state != .done }) {
                    Button("Clear failed") { downloads.clearFinished() }
                }
            }
            .sheet(item: $share) { ActivityView(items: [$0.url]) }
            .sheet(item: $export) { ExportPicker(url: $0.url) }
            .onAppear { downloads.refresh() }
            .refreshable { downloads.refresh() }
        }
    }

    func go() {
        let s = link.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return }
        link = ""
        model.fetchLink(s)
    }
}

struct FileRow: View {
    let file: URL
    let item: DownloadItem?
    var share: () -> Void
    var export: () -> Void
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "shippingbox.fill").foregroundStyle(Theme.green).frame(width: 24)
            VStack(alignment: .leading, spacing: 2) {
                Text(file.lastPathComponent).font(.subheadline.weight(.semibold)).lineLimit(1)
                Text([Self.size(file), item?.candidate.version, item.map { $0.created.formatted(date: .abbreviated, time: .shortened) }]
                    .compactMap { $0 }.joined(separator: " · "))
                    .font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                if let src = item?.candidate.sourceLabel { Text(src).font(.caption2).foregroundStyle(.secondary).lineLimit(1) }
            }
            Spacer()
            Button(action: export) { Image(systemName: "folder") }.buttonStyle(.borderless)
            Button(action: share) { Image(systemName: "square.and.arrow.up") }.buttonStyle(.borderless)
        }
    }

    static func size(_ u: URL) -> String {
        Int64((try? u.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0).fileSize
    }
}
