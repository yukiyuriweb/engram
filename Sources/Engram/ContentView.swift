import AppKit
import SwiftUI

struct ContentView: View {
    @ObservedObject var store: EngramStore
    @State private var showingAddSheet = false
    @State private var urlInput = ""

    var body: some View {
        NavigationSplitView {
            articleList
                .navigationSplitViewColumnWidth(min: 260, ideal: 320, max: 460)
        } detail: {
            if let article = store.selectedArticle {
                ArticleDetailView(article: article, isWorking: store.isWorking) {
                    store.refetch(article)
                }
            } else {
                ContentUnavailableView(
                    String(localized: "No Article Selected"),
                    systemImage: "doc.text",
                    description: Text(String(localized: "Add a URL to save an article as a Markdown bundle."))
                )
            }
        }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    urlInput = NSPasteboard.general.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                    if !urlInput.hasPrefix("http") { urlInput = "" }
                    showingAddSheet = true
                } label: {
                    Label(String(localized: "Save URL"), systemImage: "plus")
                }
                .keyboardShortcut("n", modifiers: .command)
                .disabled(store.isWorking)
            }
            ToolbarItem(placement: .automatic) {
                Button {
                    store.reload()
                } label: {
                    Label(String(localized: "Reload"), systemImage: "arrow.clockwise")
                }
            }
        }
        .sheet(isPresented: $showingAddSheet) {
            AddURLSheet(urlInput: $urlInput) { url in
                store.saveURL(url)
            }
        }
        .safeAreaInset(edge: .bottom) {
            if let message = store.statusMessage {
                HStack(spacing: 8) {
                    if store.isWorking {
                        ProgressView()
                            .controlSize(.small)
                    }
                    Text(message)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    Spacer()
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 6)
                .background(.bar)
            }
        }
    }

    private var articleList: some View {
        List(selection: $store.selectedID) {
            ForEach(store.articles) { article in
                ArticleRow(article: article)
                    .tag(article.id)
                    .contextMenu {
                        Button(String(localized: "Re-fetch")) {
                            store.refetch(article)
                        }
                        Button(String(localized: "Open Original Page")) {
                            if let url = URL(string: article.metadata.url) {
                                NSWorkspace.shared.open(url)
                            }
                        }
                        Divider()
                        Button(String(localized: "Reveal in Finder")) {
                            NSWorkspace.shared.activateFileViewerSelecting([article.fileURL])
                        }
                    }
            }
        }
        .overlay {
            if store.articles.isEmpty {
                ContentUnavailableView(
                    String(localized: "No Saved Articles"),
                    systemImage: "tray",
                    description: Text(String(localized: "Articles are saved under ~/brain/engram/articles/."))
                )
            }
        }
        .navigationTitle("Engram")
    }
}

private struct ArticleRow: View {
    let article: SavedArticleBundle

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text(article.metadata.title.isEmpty ? article.metadata.url : article.metadata.title)
                    .font(.headline)
                    .lineLimit(2)
                Spacer(minLength: 6)
                Text(shortDate(article.metadata.saved))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            HStack(spacing: 6) {
                if let site = article.metadata.site {
                    Text(site)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
                StatusBadge(status: article.metadata.conversion)
            }
        }
        .padding(.vertical, 2)
    }

    private func shortDate(_ date: Date) -> String {
        let cal = Calendar.current
        if cal.isDateInToday(date) {
            return date.formatted(date: .omitted, time: .shortened)
        }
        if cal.isDateInYesterday(date) {
            return String(localized: "Yesterday")
        }
        return date.formatted(.dateTime.month().day())
    }
}

private struct StatusBadge: View {
    let status: ConversionStatus

    var body: some View {
        switch status {
        case .ok:
            EmptyView()
        case .partial:
            Label(String(localized: "Partial"), systemImage: "exclamationmark.triangle.fill")
                .font(.caption2)
                .foregroundStyle(.orange)
        case .failed:
            Label(String(localized: "Failed"), systemImage: "xmark.octagon.fill")
                .font(.caption2)
                .foregroundStyle(.red)
        }
    }
}

private struct ArticleDetailView: View {
    let article: SavedArticleBundle
    let isWorking: Bool
    let onRefetch: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                header
                if !article.metadata.missing.isEmpty {
                    missingBanner
                }
                Divider()
                Text(article.body.isEmpty ? String(localized: "(No extracted body)") : article.body)
                    .font(.system(.body, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(24)
        }
        .toolbar {
            ToolbarItemGroup(placement: .automatic) {
                Button(action: onRefetch) {
                    Label(String(localized: "Re-fetch"), systemImage: "arrow.triangle.2.circlepath")
                }
                .disabled(isWorking)

                Button {
                    if let url = URL(string: article.metadata.url) {
                        NSWorkspace.shared.open(url)
                    }
                } label: {
                    Label(String(localized: "Open Original Page"), systemImage: "safari")
                }

                Button {
                    NSWorkspace.shared.activateFileViewerSelecting([article.fileURL])
                } label: {
                    Label(String(localized: "Reveal in Finder"), systemImage: "folder")
                }
            }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(article.metadata.title.isEmpty ? article.metadata.url : article.metadata.title)
                .font(.title2.bold())
                .textSelection(.enabled)
            HStack(spacing: 12) {
                if !article.metadata.author.isEmpty {
                    Text(article.metadata.author.joined(separator: ", "))
                }
                if let site = article.metadata.site {
                    Text(site)
                }
                if let published = article.metadata.published {
                    Text(published)
                }
                Text("conversion: \(article.metadata.conversion.rawValue)")
            }
            .font(.subheadline)
            .foregroundStyle(.secondary)
            Text(article.metadata.url)
                .font(.caption)
                .foregroundStyle(.tertiary)
                .textSelection(.enabled)
        }
    }

    private var missingBanner: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(article.metadata.conversion == .failed
                 ? String(localized: "Conversion failed")
                 : String(localized: "Missing structures detected"))
                .font(.callout.weight(.semibold))
            ForEach(article.metadata.missing, id: \.self) { item in
                Text("• \(item)")
                    .font(.caption.monospaced())
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(article.metadata.conversion == .failed ? Color.red.opacity(0.12) : Color.orange.opacity(0.12),
                    in: RoundedRectangle(cornerRadius: 8))
    }
}

private struct AddURLSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Binding var urlInput: String
    let onSave: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(String(localized: "Save Article from URL"))
                .font(.headline)
            TextField("https://zenn.dev/…", text: $urlInput)
                .textFieldStyle(.roundedBorder)
                .frame(width: 420)
                .onSubmit {
                    submit()
                }
            HStack {
                Spacer()
                Button(String(localized: "Cancel"), role: .cancel) {
                    dismiss()
                }
                Button(String(localized: "Save")) {
                    submit()
                }
                .buttonStyle(.borderedProminent)
                .disabled(URLNormalizer.normalize(urlInput) == nil)
            }
        }
        .padding(20)
    }

    private func submit() {
        guard URLNormalizer.normalize(urlInput) != nil else { return }
        onSave(urlInput)
        dismiss()
    }
}
