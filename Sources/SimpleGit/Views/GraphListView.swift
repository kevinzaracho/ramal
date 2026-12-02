import AppKit
import SwiftUI
import SimpleGitCore

struct GraphListView: View {
    @Bindable var store: RepoStore

    @AppStorage(Prefs.density) private var densityRaw = RowDensity.compact.rawValue
    @AppStorage(Prefs.showDates) private var showDates = true
    @AppStorage(Prefs.showAuthors) private var showAuthors = true
    @AppStorage(Prefs.hoverCards) private var hoverCards = true
    @Environment(\.openWindow) private var openWindow
    @FocusState private var isFocused: Bool

    private var density: RowDensity { RowDensity(rawValue: densityRaw) ?? .compact }

    var body: some View {
        let items = store.items
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(items) { item in
                        row(for: item)
                            .id(item.id)
                    }
                }
                .padding(.vertical, 6)
            }
            .scrollContentBackground(.hidden)
            .focusable()
            .focused($isFocused)
            .focusEffectDisabled()
            .onKeyPress(.upArrow) { store.moveSelection(by: -1); return .handled }
            .onKeyPress(.downArrow) { store.moveSelection(by: 1); return .handled }
            .onKeyPress(.return) { activateSelection(); return .handled }
            .onKeyPress(.space) { activateSelection(); return .handled }
            .onKeyPress(.rightArrow) { setSelectionExpanded(true); return .handled }
            .onKeyPress(.leftArrow) { setSelectionExpanded(false); return .handled }
            .onKeyPress(.escape) {
                if store.isSearching { store.searchText = "" } else { store.select(nil) }
                return .handled
            }
            .onCopyCommand { copySelection() }
            .onScrollPhaseChange { _, phase in
                if phase != .idle { HoverCardController.shared.hideNow() }
            }
            .onChange(of: store.scrollRequest) { _, request in
                guard let request else { return }
                withAnimation(.snappy(duration: 0.25)) {
                    proxy.scrollTo(request.id)
                }
            }
            .onAppear { isFocused = true }
        }
    }

    // MARK: Filas

    @ViewBuilder
    private func row(for item: GraphItem) -> some View {
        switch item {
        case .working(let row, let count):
            let totals = store.workingCounts.values.reduce((0, 0)) {
                ($0.0 + ($1.additions ?? 0), $0.1 + ($1.deletions ?? 0))
            }
            WorkingRowView(
                row: row, count: count,
                counts: store.workingCounts.isEmpty ? nil : totals,
                branch: store.status.branch,
                isExpanded: store.expanded.contains(RepoStore.workingID),
                isSelected: store.selection == item.id,
                isFocused: isFocused,
                density: density)
            .onTapGesture { click(item) }

        case .workingFile(let file, let lanes):
            let counts = store.workingCounts[file.path]
            FileRowView(
                path: file.path, oldPath: file.oldPath, status: file.status,
                additions: counts?.additions, deletions: counts?.deletions,
                lanes: lanes,
                isSelected: store.selection == item.id, isFocused: isFocused,
                height: density.fileHeight)
            .onTapGesture { click(item) }
            .contextMenu { fileMenu(path: file.path) }

        case .commit(let commit, let graphRow, let color):
            let isHead = commit.id == store.status.headOid
            let node: GraphCellContent.Node = isHead ? .head : (commit.isMerge ? .merge : .normal)
            CommitRowView(
                commit: commit,
                graph: graphRow.map { .node($0, node) } ?? .dot(color: color, node),
                color: color,
                isHead: isHead,
                isSelected: store.selection == item.id,
                isFocused: isFocused,
                density: density,
                showDate: showDates,
                showAuthor: showAuthors,
                onHoverChange: { inside, location in
                    hoverChanged(commit: commit, color: color, inside: inside, location: location)
                })
            .onTapGesture { click(item) }
            .contextMenu { commitMenu(commit) }

        case .file(_, let file, let lanes):
            FileRowView(
                path: file.path, oldPath: file.oldPath, status: file.status,
                additions: file.additions, deletions: file.deletions,
                lanes: lanes,
                isSelected: store.selection == item.id, isFocused: isFocused,
                height: density.fileHeight)
            .onTapGesture { click(item) }
            .contextMenu { fileMenu(path: file.path) }

        case .note(let id, let text, let lanes):
            NoteRowView(text: text, lanes: lanes, height: density.fileHeight,
                        showsSpinner: id.hasPrefix("loading:"))

        case .loadMore:
            NoteRowView(text: "Cargando más commits…", lanes: [], height: density.fileHeight, showsSpinner: true)
                .onAppear { store.loadMore() }
        }
    }

    // MARK: Acciones

    private func click(_ item: GraphItem) {
        isFocused = true
        HoverCardController.shared.hideNow()
        store.select(item.id)
        activate(item)
    }

    private func activate(_ item: GraphItem) {
        switch item {
        case .working:
            withAnimation(.snappy(duration: 0.2)) { store.toggleExpanded(RepoStore.workingID) }
        case .commit(let commit, _, _):
            withAnimation(.snappy(duration: 0.2)) { store.toggleExpanded(commit.id) }
        case .file(let commit, let file, _):
            openWindow(id: "diff", value: DiffTarget(
                repoPath: store.repository.root.path,
                commit: commit.id, parent: commit.parents.first,
                path: file.path, oldPath: file.oldPath,
                status: file.status.rawValue, untracked: false,
                subtitle: "\(commit.shortHash) · \(commit.subject)"))
        case .workingFile(let file, _):
            openWindow(id: "diff", value: DiffTarget(
                repoPath: store.repository.root.path,
                commit: nil, parent: store.status.headOid,
                path: file.path, oldPath: file.oldPath,
                status: file.status.rawValue, untracked: file.isUntracked,
                subtitle: "Cambios sin confirmar"))
        case .note, .loadMore:
            break
        }
    }

    private func activateSelection() {
        guard let selection = store.selection,
              let item = store.items.first(where: { $0.id == selection }) else { return }
        activate(item)
    }

    private func setSelectionExpanded(_ expand: Bool) {
        guard let selection = store.selection else { return }
        if selection.hasPrefix("f:"), !expand, let commit = store.selectedCommit {
            store.select(commit.id, scroll: true)
            return
        }
        if selection.hasPrefix("w:"), !expand {
            store.select(RepoStore.workingID, scroll: true)
            return
        }
        let isCommitLike = selection == RepoStore.workingID || store.commit(withID: selection) != nil
        guard isCommitLike, store.expanded.contains(selection) != expand else { return }
        withAnimation(.snappy(duration: 0.2)) { store.toggleExpanded(selection) }
    }

    private func copySelection() -> [NSItemProvider] {
        guard let selection = store.selection else { return [] }
        if let commit = store.commit(withID: selection) {
            return [NSItemProvider(object: commit.id as NSString)]
        }
        if let item = store.items.first(where: { $0.id == selection }) {
            switch item {
            case .file(_, let file, _): return [NSItemProvider(object: file.path as NSString)]
            case .workingFile(let file, _): return [NSItemProvider(object: file.path as NSString)]
            default: break
            }
        }
        return []
    }

    private func hoverChanged(commit: Commit, color: Int, inside: Bool, location: CGPoint?) {
        let controller = HoverCardController.shared
        guard inside, hoverCards, let location else {
            controller.hoverEnded(key: commit.id)
            return
        }
        let mouse = NSEvent.mouseLocation
        let rowTop = mouse.y + location.y
        let store = self.store
        controller.hoverBegan(key: commit.id, rowTop: rowTop, mouseX: mouse.x, window: store.window) {
            AnyView(CommitCard(commit: commit, color: LanePalette.color(color), store: store).id(commit.id))
        }
    }

    // MARK: Menús contextuales

    @ViewBuilder
    private func commitMenu(_ commit: Commit) -> some View {
        Button("Copiar hash") { Clipboard.copy(commit.id) }
        Button("Copiar hash corto") { Clipboard.copy(commit.shortHash) }
        Button("Copiar mensaje") { Clipboard.copy(commit.message) }
        Divider()
        Button(store.expanded.contains(commit.id) ? "Ocultar archivos" : "Ver archivos") {
            withAnimation(.snappy(duration: 0.2)) { store.toggleExpanded(commit.id) }
        }
    }

    @ViewBuilder
    private func fileMenu(path: String) -> some View {
        Button("Copiar ruta") { Clipboard.copy(path) }
        Button("Mostrar en Finder") {
            let url = store.repository.root.appendingPathComponent(path)
            if FileManager.default.fileExists(atPath: url.path) {
                NSWorkspace.shared.activateFileViewerSelecting([url])
            } else {
                NSWorkspace.shared.activateFileViewerSelecting([url.deletingLastPathComponent()])
            }
        }
    }
}
