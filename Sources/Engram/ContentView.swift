import AppKit
import SwiftUI

struct ContentView: View {
    @ObservedObject var store: EngramStore
    @State private var showingAddURLSheet = false
    @State private var urlInput = ""
    @State private var showingBatchImportSheet = false
    @State private var showingCalendarImportSheet = false
    @State private var showingNewTomeSheet = false
    @State private var newTomeName = ""
    @State private var renamingTome: Tome?
    @State private var renameInput = ""
    @State private var pickingTomeForArticle: SavedArticleBundle?
    @State private var deletingArticle: SavedArticleBundle?

    var body: some View {
        NavigationSplitView {
            sidebar
                .navigationSplitViewColumnWidth(min: 180, ideal: 220, max: 320)
        } content: {
            articleList
                .navigationSplitViewColumnWidth(min: 240, ideal: 300, max: 440)
        } detail: {
            detailView
        }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    urlInput = NSPasteboard.general.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                    if !urlInput.hasPrefix("http") { urlInput = "" }
                    showingAddURLSheet = true
                } label: {
                    Label(String(localized: "Save URL"), systemImage: "plus")
                }
                .keyboardShortcut("n", modifiers: .command)
                .disabled(store.isWorking)
            }
            ToolbarItem(placement: .automatic) {
                Menu {
                    Button(String(localized: "Add Multiple URLs…")) {
                        showingBatchImportSheet = true
                    }
                    Button(String(localized: "Import Advent Calendar…")) {
                        showingCalendarImportSheet = true
                    }
                    Divider()
                    Button(String(localized: "Re-fetch Partial/Failed (\(store.partialOrFailedCount))")) {
                        store.refetchPartialOrFailed()
                    }
                    .disabled(store.partialOrFailedCount == 0 || store.importProgress != nil)
                } label: {
                    Label(String(localized: "Import"), systemImage: "square.and.arrow.down")
                }
            }
            ToolbarItem(placement: .automatic) {
                if let tome = store.selectedTome, tome.sourceCalendarURL != nil {
                    Button {
                        store.refreshCalendar(for: tome)
                    } label: {
                        Label(String(localized: "Update Calendar"), systemImage: "calendar.badge.clock")
                    }
                    .disabled(store.isWorking || store.importProgress != nil)
                }
            }
            ToolbarItem(placement: .automatic) {
                Button {
                    store.reload()
                } label: {
                    Label(String(localized: "Reload"), systemImage: "arrow.clockwise")
                }
            }
        }
        .sheet(isPresented: $showingAddURLSheet) {
            AddURLSheet(urlInput: $urlInput) { url in
                store.saveURL(url, addToTome: store.selectedTome)
            }
        }
        .sheet(isPresented: $showingBatchImportSheet) {
            BatchURLImportSheet(store: store)
        }
        .sheet(isPresented: $showingCalendarImportSheet) {
            AdventCalendarImportSheet(store: store)
        }
        .sheet(isPresented: $showingNewTomeSheet) {
            TextPromptSheet(
                title: String(localized: "New Tome"),
                placeholder: String(localized: "e.g. Botter Advent Calendar 2026"),
                text: $newTomeName,
                actionTitle: String(localized: "Create")
            ) { name in
                if let created = store.createTome(title: name) {
                    store.sidebarSelection = .tome(created.id)
                }
            }
        }
        .sheet(item: $renamingTome) { tome in
            TextPromptSheet(
                title: String(localized: "Rename Tome"),
                placeholder: tome.title,
                text: $renameInput,
                actionTitle: String(localized: "Rename")
            ) { newTitle in
                store.renameTome(tome, to: newTitle)
            }
        }
        .sheet(item: $pickingTomeForArticle) { article in
            TomePickerSheet(store: store, article: article)
        }
        .confirmationDialog(
            String(localized: "Move article to Trash?"),
            isPresented: Binding(
                get: { deletingArticle != nil },
                set: { if !$0 { deletingArticle = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button(String(localized: "Move to Trash"), role: .destructive) {
                if let target = deletingArticle {
                    store.moveArticleToTrash(target)
                }
                deletingArticle = nil
            }
            Button(String(localized: "Cancel"), role: .cancel) {
                deletingArticle = nil
            }
        } message: {
            Text(String(localized: "The article folder and its saved images will be moved to the Trash."))
        }
        .safeAreaInset(edge: .bottom) {
            if let prog = store.importProgress {
                HStack(spacing: 10) {
                    if prog.isRunning {
                        ProgressView()
                            .controlSize(.small)
                    }
                    Text(String(localized: "Importing \(prog.completed) / \(prog.total) into “\(prog.targetTitle)”"))
                        .font(.callout)
                    Text("+\(prog.added) · dup \(prog.duplicates) · inv \(prog.invalid) · fail \(prog.failed)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                    Spacer()
                    if prog.isPaused {
                        Button(String(localized: "Resume")) { store.resumeImport() }
                    } else {
                        Button(String(localized: "Pause")) { store.pauseImport() }
                    }
                    Button(String(localized: "Cancel")) { store.cancelImport() }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 6)
                .background(.bar)
            } else if let message = store.statusMessage {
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

    private var sidebar: some View {
        List(selection: $store.sidebarSelection) {
            Section {
                Label {
                    HStack {
                        Text(String(localized: "All Articles"))
                        Spacer()
                        Text("\(store.articles.count)")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                } icon: {
                    Image(systemName: "tray.full")
                }
                .tag(SidebarSelection.allArticles)
            }

            Section(String(localized: "Tomes")) {
                ForEach(store.tomes) { tome in
                    Label {
                        HStack {
                            Text(tome.isReadLater ? String(localized: "Read Later") : tome.title)
                                .lineLimit(1)
                            Spacer()
                            if !tome.entries.isEmpty {
                                Text("\(tome.entries.count)")
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                        }
                    } icon: {
                        Image(systemName: tome.isReadLater ? "bookmark" : "book.closed")
                    }
                    .tag(SidebarSelection.tome(tome.id))
                    .contextMenu {
                        if !tome.isReadLater {
                            if tome.sourceCalendarURL != nil {
                                Button(String(localized: "Update Calendar")) {
                                    store.refreshCalendar(for: tome)
                                }
                            }
                            Button(String(localized: "Rename…")) {
                                renameInput = tome.title
                                renamingTome = tome
                            }
                            Divider()
                            Button(String(localized: "Remove Tome"), role: .destructive) {
                                store.deleteTome(tome)
                            }
                        }
                        Button(String(localized: "Reveal in Finder")) {
                            NSWorkspace.shared.activateFileViewerSelecting([tome.fileURL])
                        }
                    }
                }

                Button {
                    newTomeName = ""
                    showingNewTomeSheet = true
                } label: {
                    Label(String(localized: "New Tome…"), systemImage: "plus.circle")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
        }
        .navigationTitle("Engram")
    }

    private var articleList: some View {
        List(selection: $store.selectedArticleID) {
            if let tome = store.selectedTome {
                if tome.isReadLater,
                   store.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                   !store.resurfacedArticles.isEmpty {
                    Section(String(localized: "From Your Archive")) {
                        ForEach(store.resurfacedArticles) { article in
                            ArticleRow(
                                article: article,
                                progress: store.progress(for: article.id),
                                showSavedDateLabel: true
                            )
                            .tag(article.id)
                            .contextMenu { articleContextMenu(article, in: tome) }
                        }
                    }
                    Section(String(localized: "Read Later")) {
                        ForEach(store.visibleArticles) { article in
                            ArticleRow(article: article, progress: store.progress(for: article.id))
                                .tag(article.id)
                                .contextMenu { articleContextMenu(article, in: tome) }
                        }
                        .onMove { source, destination in
                            store.reorderTome(tome, fromOffsets: source, toOffset: destination)
                        }
                    }
                } else {
                    ForEach(store.visibleArticles) { article in
                        ArticleRow(article: article, progress: store.progress(for: article.id))
                            .tag(article.id)
                            .contextMenu { articleContextMenu(article, in: tome) }
                    }
                    .onMove { source, destination in
                        store.reorderTome(tome, fromOffsets: source, toOffset: destination)
                    }
                }
            } else {
                ForEach(store.visibleArticles) { article in
                    ArticleRow(article: article, progress: store.progress(for: article.id))
                        .tag(article.id)
                        .contextMenu { articleContextMenu(article, in: nil) }
                }
            }
        }
        .searchable(text: $store.searchQuery, prompt: String(localized: "Search title, author, or body"))
        .overlay {
            if store.visibleArticles.isEmpty {
                ContentUnavailableView(
                    !store.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        ? String(localized: "No Matching Articles")
                        : store.selectedTome == nil
                            ? String(localized: "No Saved Articles")
                            : String(localized: "This Tome Is Empty"),
                    systemImage: !store.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        ? "magnifyingglass"
                        : store.selectedTome == nil ? "tray" : "book",
                    description: Text(store.selectedTome == nil
                        ? String(localized: "Articles are saved under ~/brain/engram/articles/.")
                        : String(localized: "Add saved articles to read them in order."))
                )
            }
        }
        .navigationTitle(store.selectedTome.map { $0.isReadLater ? String(localized: "Read Later") : $0.title } ?? String(localized: "All Articles"))
    }

    @ViewBuilder
    private func articleContextMenu(_ article: SavedArticleBundle, in tome: Tome?) -> some View {
        if let readLater = store.readLaterTome,
           !readLater.entries.contains(where: { $0.articleID == article.id }) {
            Button(String(localized: "Save to Read Later")) {
                store.add(article: article, to: readLater)
            }
        }
        Button(String(localized: "Add to Tome…")) {
            pickingTomeForArticle = article
        }
        if let tome {
            Button(String(localized: "Remove from Tome")) {
                store.remove(articleID: article.id, from: tome)
            }
        }
        Divider()
        let prog = store.progress(for: article.id)
        Button(prog.status == .finished ? String(localized: "Mark as Unread") : String(localized: "Mark as Finished")) {
            store.setReadingStatus(prog.status == .finished ? .unread : .finished, for: article.id)
        }
        Button(String(localized: "Re-fetch")) {
            store.refetch(article)
        }
        Button(String(localized: "Open Original Page")) {
            if let url = URL(string: article.metadata.url) {
                NSWorkspace.shared.open(url)
            }
        }
        Button(String(localized: "Reveal in Finder")) {
            NSWorkspace.shared.activateFileViewerSelecting([article.fileURL])
        }
        Divider()
        Button(String(localized: "Move Article to Trash…"), role: .destructive) {
            deletingArticle = article
        }
    }

    @ViewBuilder
    private var detailView: some View {
        if let article = store.selectedArticle {
            ArticleReaderView(
                store: store,
                article: article,
                onAddToTome: { pickingTomeForArticle = article }
            )
        } else {
            ContentUnavailableView(
                String(localized: "No Article Selected"),
                systemImage: "doc.text",
                description: Text(String(localized: "Select an article to read, or press ⌘N to save a URL."))
            )
        }
    }
}

private struct ArticleRow: View {
    let article: SavedArticleBundle
    let progress: ArticleProgress
    var showSavedDateLabel = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                statusDot
                Text(article.metadata.title.isEmpty ? article.metadata.url : article.metadata.title)
                    .font(.headline)
                    .foregroundStyle(progress.status == .finished ? .secondary : .primary)
                    .lineLimit(2)
                Spacer(minLength: 6)
                Text(showSavedDateLabel
                     ? article.metadata.saved.formatted(date: .abbreviated, time: .omitted)
                     : shortDate(article.metadata.saved))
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
                ConversionBadge(status: article.metadata.conversion)
            }
        }
        .padding(.vertical, 2)
    }

    @ViewBuilder
    private var statusDot: some View {
        switch progress.status {
        case .unread:
            Circle()
                .fill(Color.accentColor)
                .frame(width: 7, height: 7)
        case .reading:
            Image(systemName: "circle.lefthalf.filled")
                .font(.caption2)
                .foregroundStyle(Color.accentColor)
        case .finished:
            Image(systemName: "checkmark.circle.fill")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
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

private struct ConversionBadge: View {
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

private struct ArticleReaderView: View {
    @ObservedObject var store: EngramStore
    let article: SavedArticleBundle
    let onAddToTome: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            if !article.metadata.missing.isEmpty {
                missingBanner
                    .padding(.horizontal, 16)
                    .padding(.top, 10)
            }

            if store.showRawMarkdown {
                ScrollView {
                    Text(article.body.isEmpty ? String(localized: "(No extracted body)") : article.body)
                        .font(.system(.body, design: .monospaced))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(24)
                }
            } else {
                ArticleWebView(
                    article: article,
                    fontSize: store.fontSize,
                    initialScroll: store.progress(for: article.id).scrollPosition
                ) { pos in
                    store.updateScrollPosition(pos, for: article.id)
                }
            }
        }
        .toolbar {
            ToolbarItemGroup(placement: .automatic) {
                Button {
                    store.selectAdjacentArticle(delta: -1)
                } label: {
                    Label(String(localized: "Previous"), systemImage: "chevron.up")
                }
                .keyboardShortcut(.leftArrow, modifiers: [])

                Button {
                    store.selectAdjacentArticle(delta: 1)
                } label: {
                    Label(String(localized: "Next"), systemImage: "chevron.down")
                }
                .keyboardShortcut(.rightArrow, modifiers: [])

                Button(action: onAddToTome) {
                    Label(String(localized: "Add to Tome"), systemImage: "book.closed")
                }
                .keyboardShortcut("t", modifiers: [])

                Button {
                    if let readLater = store.readLaterTome {
                        store.add(article: article, to: readLater)
                        store.selectAdjacentArticle(delta: 1)
                    }
                } label: {
                    Label(String(localized: "Save to Read Later"), systemImage: "bookmark")
                }
                .keyboardShortcut("l", modifiers: [])

                let isFinished = store.progress(for: article.id).status == .finished
                Button {
                    store.setReadingStatus(isFinished ? .unread : .finished, for: article.id)
                } label: {
                    Label(
                        isFinished ? String(localized: "Mark as Unread") : String(localized: "Mark as Finished"),
                        systemImage: isFinished ? "checkmark.circle.fill" : "checkmark.circle"
                    )
                }

                Button {
                    store.adjustFontSize(by: -1)
                } label: {
                    Label(String(localized: "Smaller Text"), systemImage: "textformat.size.smaller")
                }
                .keyboardShortcut("-", modifiers: .command)

                Button {
                    store.adjustFontSize(by: 1)
                } label: {
                    Label(String(localized: "Bigger Text"), systemImage: "textformat.size.larger")
                }
                .keyboardShortcut("+", modifiers: .command)

                Button {
                    store.showRawMarkdown.toggle()
                } label: {
                    Label(
                        store.showRawMarkdown ? String(localized: "Reader View") : String(localized: "Markdown Source"),
                        systemImage: store.showRawMarkdown ? "doc.richtext" : "chevron.left.forwardslash.chevron.right"
                    )
                }

                Button {
                    store.refetch(article)
                } label: {
                    Label(String(localized: "Re-fetch"), systemImage: "arrow.triangle.2.circlepath")
                }
                .disabled(store.isWorking)

                Button {
                    if let url = URL(string: article.metadata.url) {
                        NSWorkspace.shared.open(url)
                    }
                } label: {
                    Label(String(localized: "Open Original Page"), systemImage: "safari")
                }
            }
        }
    }

    private var missingBanner: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: article.metadata.conversion == .failed ? "xmark.octagon.fill" : "exclamationmark.triangle.fill")
                .foregroundStyle(article.metadata.conversion == .failed ? .red : .orange)
            VStack(alignment: .leading, spacing: 2) {
                Text(article.metadata.conversion == .failed
                     ? String(localized: "Conversion failed")
                     : String(localized: "Missing structures detected"))
                    .font(.callout.weight(.semibold))
                Text(article.metadata.missing.joined(separator: ", "))
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding(10)
        .background(article.metadata.conversion == .failed ? Color.red.opacity(0.10) : Color.orange.opacity(0.10),
                    in: RoundedRectangle(cornerRadius: 8))
    }
}

private struct TomePickerSheet: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var store: EngramStore
    let article: SavedArticleBundle

    @State private var query = ""
    @State private var newName = ""

    private var filtered: [Tome] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return store.orderedTomesForPicker }
        return store.orderedTomesForPicker.filter { $0.title.localizedCaseInsensitiveContains(q) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(String(localized: "Add to Tome"))
                .font(.headline)
            TextField(String(localized: "Filter Tomes…"), text: $query)
                .textFieldStyle(.roundedBorder)

            List(filtered) { tome in
                Button {
                    store.add(article: article, to: tome)
                    dismiss()
                } label: {
                    HStack {
                        Image(systemName: tome.isReadLater ? "bookmark" : "book.closed")
                        Text(tome.isReadLater ? String(localized: "Read Later") : tome.title)
                        Spacer()
                        Text("\(tome.entries.count)")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .frame(width: 360, height: 220)

            Divider()

            HStack {
                TextField(String(localized: "New Tome name…"), text: $newName)
                    .textFieldStyle(.roundedBorder)
                Button(String(localized: "Create & Add")) {
                    if let created = store.createTome(title: newName) {
                        store.add(article: article, to: created)
                        dismiss()
                    }
                }
                .disabled(newName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }

            HStack {
                Spacer()
                Button(String(localized: "Cancel"), role: .cancel) {
                    dismiss()
                }
            }
        }
        .padding(20)
    }
}

private struct TextPromptSheet: View {
    @Environment(\.dismiss) private var dismiss
    let title: String
    let placeholder: String
    @Binding var text: String
    let actionTitle: String
    let onSubmit: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(title)
                .font(.headline)
            TextField(placeholder, text: $text)
                .textFieldStyle(.roundedBorder)
                .frame(width: 360)
                .onSubmit(submit)
            HStack {
                Spacer()
                Button(String(localized: "Cancel"), role: .cancel) {
                    dismiss()
                }
                Button(actionTitle, action: submit)
                    .buttonStyle(.borderedProminent)
                    .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(20)
    }

    private func submit() {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        onSubmit(trimmed)
        dismiss()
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
                .onSubmit(submit)
            HStack {
                Spacer()
                Button(String(localized: "Cancel"), role: .cancel) {
                    dismiss()
                }
                Button(String(localized: "Save"), action: submit)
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

private struct BatchURLImportSheet: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var store: EngramStore
    @State private var text = ""
    @State private var selectedTomeID: String = TomeStore.readLaterID

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(String(localized: "Add Multiple URLs"))
                .font(.headline)
            Text(String(localized: "Paste one or more lines containing http or https URLs. Articles are fetched one at a time."))
                .font(.callout)
                .foregroundStyle(.secondary)

            TextEditor(text: $text)
                .font(.system(.body, design: .monospaced))
                .frame(width: 480, height: 200)
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.secondary.opacity(0.25)))

            Picker(String(localized: "Save to"), selection: $selectedTomeID) {
                ForEach(store.tomes) { tome in
                    Text(tome.isReadLater ? String(localized: "Read Later") : tome.title).tag(tome.id)
                }
            }
            .frame(width: 300)

            HStack {
                Spacer()
                Button(String(localized: "Cancel"), role: .cancel) { dismiss() }
                Button(String(localized: "Import")) {
                    let extracted = URLNormalizer.extractURLs(from: text)
                    let target = store.tomes.first { $0.id == selectedTomeID }
                    store.startBatchImport(urls: extracted.urls, targetTome: target, invalidCount: extracted.invalidCount)
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(20)
        .onAppear {
            if let active = store.selectedTome {
                selectedTomeID = active.id
            } else if let rl = store.readLaterTome {
                selectedTomeID = rl.id
            }
        }
    }
}

private struct AdventCalendarImportSheet: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var store: EngramStore
    @State private var calendarURL = ""
    @State private var isLoading = false
    @State private var errorMessage: String?
    @State private var parsed: ParsedCalendar?
    @State private var entries: [CalendarEntry] = []
    @State private var existingIDs = Set<String>()

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(String(localized: "Import Advent Calendar"))
                .font(.headline)
            Text(String(localized: "Supports Adventar and Qiita Advent Calendar URLs."))
                .font(.callout)
                .foregroundStyle(.secondary)

            HStack {
                TextField("https://qiita.com/advent-calendar/2026/…", text: $calendarURL)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(loadCalendar)
                Button(String(localized: "Load"), action: loadCalendar)
                    .disabled(isLoading || URLNormalizer.normalize(calendarURL) == nil)
            }

            if isLoading {
                ProgressView()
                    .controlSize(.small)
            }

            if let errorMessage {
                Text(errorMessage)
                    .font(.callout)
                    .foregroundStyle(.red)
            }

            if let parsed {
                Text("\(parsed.title) — \(entries.filter(\.isIncluded).count) selected (\(parsed.skippedCount) skipped)")
                    .font(.subheadline.weight(.semibold))
                List($entries) { $entry in
                    let alreadyAdded = isAlreadyAdded(entry)
                    Toggle(isOn: $entry.isIncluded) {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text("S\(entry.series) D\(entry.day)")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                            Text(entry.title)
                                .foregroundStyle(alreadyAdded ? .secondary : .primary)
                                .lineLimit(1)
                            if alreadyAdded {
                                Spacer()
                                Text(String(localized: "Added"))
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                .frame(width: 520, height: 240)
            }

            HStack {
                Spacer()
                Button(String(localized: "Cancel"), role: .cancel) { dismiss() }
                if let parsed {
                    Button(String(localized: "Start Import")) {
                        store.startCalendarImport(calendar: parsed, selectedEntries: entries.filter(\.isIncluded))
                        dismiss()
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(entries.filter(\.isIncluded).isEmpty)
                }
            }
        }
        .padding(20)
        .frame(minWidth: 520)
    }

    private func isAlreadyAdded(_ entry: CalendarEntry) -> Bool {
        guard let norm = URLNormalizer.normalize(entry.url) else { return false }
        return existingIDs.contains(URLNormalizer.deterministicID(for: norm))
    }

    private func loadCalendar() {
        isLoading = true
        errorMessage = nil
        parsed = nil
        entries = []
        existingIDs = []
        let raw = calendarURL.trimmingCharacters(in: .whitespacesAndNewlines)
        Task {
            defer { isLoading = false }
            do {
                let cal = try await AdventCalendarParser.fetch(url: raw)
                let matchedTome = store.tomes.first(where: { !$0.isReadLater && $0.sourceCalendarURL == cal.sourceURL })
                    ?? store.tomes.first(where: { !$0.isReadLater && $0.title == cal.title })
                let addedSet = Set(matchedTome?.entries.compactMap(\.articleID) ?? [])
                existingIDs = addedSet
                parsed = cal
                entries = cal.entries.map { entry in
                    var copy = entry
                    if let norm = URLNormalizer.normalize(entry.url),
                       addedSet.contains(URLNormalizer.deterministicID(for: norm)) {
                        copy.isIncluded = false
                    }
                    return copy
                }
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
}
