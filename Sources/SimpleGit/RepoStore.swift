import AppKit
import Observation
import SwiftUI
import SimpleGitCore

/// Qué ramas se muestran en el grafo.
enum BranchFilter: Hashable {
    /// La rama actual, su upstream y la rama base del remoto (como "Auto" en VS Code).
    case auto
    /// Todas las ramas locales, remotas y tags.
    case all
    /// Solo una rama.
    case ref(String)

    init(storage: String?) {
        switch storage {
        case "all": self = .all
        case let value? where value.hasPrefix("ref:"): self = .ref(String(value.dropFirst(4)))
        default: self = .auto
        }
    }

    var storage: String {
        switch self {
        case .auto: "auto"
        case .all: "all"
        case .ref(let name): "ref:" + name
        }
    }

    var title: String {
        switch self {
        case .auto: "Auto"
        case .all: "Todas"
        case .ref(let name): GitRef(fullName: name, kind: .localBranch).name
        }
    }
}

enum GitOperation: String, Identifiable {
    case fetch, pull, push
    var id: String { rawValue }

    var title: String {
        switch self {
        case .fetch: "Fetch"
        case .pull: "Pull"
        case .push: "Push"
        }
    }

    var progressTitle: String {
        switch self {
        case .fetch: "Trayendo cambios…"
        case .pull: "Haciendo pull…"
        case .push: "Haciendo push…"
        }
    }
}

/// Una fila de la lista.
enum GraphItem: Identifiable {
    case working(row: GraphRow?, count: Int)
    case workingFile(WorkingFile, lanes: [GraphLane])
    case commit(Commit, row: GraphRow?, color: Int)
    case file(Commit, ChangedFile, lanes: [GraphLane])
    case note(id: String, text: String, lanes: [GraphLane])
    case loadMore

    var id: String {
        switch self {
        case .working: RepoStore.workingID
        case .workingFile(let file, _): "w:" + file.path
        case .commit(let commit, _, _): commit.id
        case .file(let commit, let file, _): "f:" + commit.id + ":" + file.path
        case .note(let id, _, _): id
        case .loadMore: "load-more"
        }
    }
}

@Observable
final class RepoStore {
    static let workingID = "__working_tree__"

    let repository: GitRepository

    // Datos
    private(set) var commits: [Commit] = []
    private(set) var graphRows: [String: GraphRow] = [:]
    private(set) var workingRow: GraphRow?
    private(set) var status = RepoStatus()
    private(set) var branches: [BranchInfo] = []
    private(set) var baseRef: String?
    private(set) var changes: [String: CommitChanges] = [:]
    private(set) var workingCounts: [String: LineCounts] = [:]
    private(set) var hasMore = false
    private(set) var isLoading = false
    private(set) var lastLoad: Date?
    private(set) var operation: GitOperation?
    var errorMessage: String?

    // Estado de la vista
    var filter: BranchFilter {
        didSet {
            guard filter != oldValue else { return }
            UserDefaults.standard.set(filter.storage, forKey: filterKey)
            limit = pageSize
            Task { await reload() }
        }
    }
    var searchText = ""
    var selection: String?
    var expanded: Set<String> = []
    /// La lista hace scroll hasta este id cuando cambia.
    var scrollRequest: ScrollRequest?
    /// Sube cada vez que se pide ir al buscador (⌘F).
    var searchFocusRequest = 0
    weak var window: NSWindow?

    struct ScrollRequest: Equatable {
        let id: String
        let token = UUID()
    }

    private var limit: Int
    private var loadingChanges: Set<String> = []
    private var watcher: RepoWatcher?
    private var pendingRefresh: RepoWatcher.Change?
    private var refreshTask: Task<Void, Never>?
    private var reloadRunning = false
    private var reloadAgain = false
    private var autoFetchTask: Task<Void, Never>?
    private var fallbackTask: Task<Void, Never>?
    private var activationObserver: NSObjectProtocol?

    private var filterKey: String { "filter:" + repository.root.path }
    private var pageSize: Int {
        let value = UserDefaults.standard.integer(forKey: Prefs.pageSize)
        return value > 0 ? value : 400
    }
    private var order: LogOrder {
        LogOrder(rawValue: UserDefaults.standard.string(forKey: Prefs.order) ?? "") ?? .topological
    }

    init(repository: GitRepository) {
        self.repository = repository
        self.filter = BranchFilter(storage: UserDefaults.standard.string(forKey: "filter:" + repository.root.path))
        let size = UserDefaults.standard.integer(forKey: Prefs.pageSize)
        self.limit = size > 0 ? size : 400
    }

    // MARK: Ciclo de vida

    func start() {
        guard watcher == nil else { return }
        watcher = RepoWatcher(root: repository.root, gitDirs: [repository.gitDir, repository.commonDir]) { [weak self] change in
            self?.scheduleRefresh(change)
        }
        activationObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.scheduleRefresh(.repository) }
        }
        // Por si FSEvents se pierde algo (discos de red, etc.).
        fallbackTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(90))
                guard !Task.isCancelled else { return }
                await self?.reload()
            }
        }
        configureAutoFetch()
        Task { await reload() }
    }

    func stop() {
        watcher?.stop()
        watcher = nil
        refreshTask?.cancel()
        autoFetchTask?.cancel()
        fallbackTask?.cancel()
        if let activationObserver { NotificationCenter.default.removeObserver(activationObserver) }
        activationObserver = nil
    }

    func configureAutoFetch() {
        autoFetchTask?.cancel()
        let minutes = UserDefaults.standard.integer(forKey: Prefs.autoFetch)
        guard minutes > 0 else { return }
        autoFetchTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(Double(minutes) * 60))
                guard !Task.isCancelled, let self else { return }
                if self.operation == nil {
                    try? await self.repository.fetch()
                    await self.reload()
                }
            }
        }
    }

    /// Cambió el orden o el tamaño de página en Ajustes.
    func settingsChanged() {
        limit = pageSize
        Task { await reload() }
    }

    // MARK: Carga

    func refreshNow() {
        Task { await reload() }
    }

    private func scheduleRefresh(_ change: RepoWatcher.Change) {
        if change == .repository || pendingRefresh == nil { pendingRefresh = change }
        // Se agrupan las ráfagas de eventos: no se reprograma si ya hay una recarga en espera.
        guard refreshTask == nil else { return }
        let delay: Duration = change == .repository ? .milliseconds(350) : .milliseconds(900)
        refreshTask = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard let self, !Task.isCancelled else { return }
            let kind = self.pendingRefresh
            self.pendingRefresh = nil
            self.refreshTask = nil
            if kind == .repository {
                await self.reload()
            } else {
                await self.refreshStatus()
            }
        }
    }

    func reload() async {
        if reloadRunning {
            reloadAgain = true
            return
        }
        reloadRunning = true
        isLoading = true
        defer {
            reloadRunning = false
            isLoading = false
        }
        repeat {
            reloadAgain = false
            await performReload()
        } while reloadAgain
    }

    private func performReload() async {
        do {
            async let statusResult = repository.status()
            async let branchesResult = repository.branches()
            let newStatus = try await statusResult
            let newBranches = (try? await branchesResult) ?? []
            let upstreamRemote = newStatus.upstream?.split(separator: "/").first.map(String.init)
            let newBase = await repository.baseRef(remote: upstreamRemote, among: newBranches)

            let revisions = revisions(for: filter, status: newStatus, branches: newBranches, base: newBase)
            let requested = limit
            let newCommits = try await repository.log(revisions: revisions, limit: requested, order: order)

            if branches != newBranches { branches = newBranches }
            if baseRef != newBase { baseRef = newBase }
            let statusChanged = status != newStatus
            if statusChanged { status = newStatus }
            hasMore = newCommits.count >= requested
            if commits != newCommits || statusChanged {
                commits = newCommits
                rebuildGraph()
            }
            if expanded.contains(Self.workingID) { await loadWorkingCounts() }
            lastLoad = .now
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func refreshStatus() async {
        guard let newStatus = try? await repository.status() else { return }
        if newStatus.headOid != status.headOid || newStatus.branch != status.branch
            || newStatus.upstream != status.upstream {
            await reload()
            return
        }
        guard newStatus != status else { return }
        let hadChanges = !status.files.isEmpty
        status = newStatus
        if hadChanges != !newStatus.files.isEmpty { rebuildGraph() }
        if expanded.contains(Self.workingID) { await loadWorkingCounts() }
    }

    private func revisions(for filter: BranchFilter, status: RepoStatus,
                           branches: [BranchInfo], base: String?) -> [String] {
        let names = Set(branches.map(\.ref.fullName))
        let hasHead = status.headOid != nil
        switch filter {
        case .all:
            return ["--branches", "--remotes", "--tags"] + (hasHead ? ["HEAD"] : [])
        case .ref(let name) where names.contains(name):
            return [name]
        case .auto, .ref:
            var result: [String] = hasHead ? ["HEAD"] : []
            if let upstream = status.upstream, names.contains("refs/remotes/" + upstream) {
                result.append("refs/remotes/" + upstream)
            }
            if let base, !result.contains(base) { result.append(base) }
            return result
        }
    }

    func loadMore() {
        guard hasMore, !reloadRunning else { return }
        limit += pageSize
        Task { await reload() }
    }

    // MARK: Grafo

    /// Hay cambios sin confirmar y el commit de HEAD está en la lista.
    private var showsWorkingRow: Bool {
        guard !status.files.isEmpty else { return false }
        guard let head = status.headOid else { return true }
        return commits.contains { $0.id == head }
    }

    private func rebuildGraph() {
        var input = commits
        if showsWorkingRow {
            let wip = Commit(id: Self.workingID, parents: status.headOid.map { [$0] } ?? [],
                             authorName: "", authorEmail: "", date: .now,
                             subject: "", body: "", refs: [])
            input.insert(wip, at: 0)
        }
        let rows = GraphLayout.compute(input, colorCount: LanePalette.count, dashedFrom: [Self.workingID])
        var byID: [String: GraphRow] = [:]
        byID.reserveCapacity(rows.count)
        for (commit, row) in zip(input, rows) { byID[commit.id] = row }
        workingRow = byID.removeValue(forKey: Self.workingID)
        graphRows = byID
    }

    var isSearching: Bool { !searchText.trimmingCharacters(in: .whitespaces).isEmpty }

    var items: [GraphItem] {
        var result: [GraphItem] = []
        let query = searchText.trimmingCharacters(in: .whitespaces)
        let searching = !query.isEmpty

        if !searching, showsWorkingRow {
            result.append(.working(row: workingRow, count: status.files.count))
            if expanded.contains(Self.workingID) {
                let lanes = workingRow?.output ?? []
                for file in status.files { result.append(.workingFile(file, lanes: lanes)) }
            }
        }

        let visible = searching ? commits.filter { matches($0, query) } : commits
        for commit in visible {
            let row = graphRows[commit.id]
            result.append(.commit(commit, row: searching ? nil : row, color: row?.color ?? 0))
            guard expanded.contains(commit.id) else { continue }
            let lanes = searching ? [] : (row?.output ?? [])
            if let changes = changes[commit.id] {
                if changes.files.isEmpty {
                    result.append(.note(id: "empty:" + commit.id, text: "Sin cambios de archivos", lanes: lanes))
                }
                for file in changes.files { result.append(.file(commit, file, lanes: lanes)) }
            } else {
                result.append(.note(id: "loading:" + commit.id, text: "Cargando archivos…", lanes: lanes))
            }
        }

        if searching, visible.isEmpty {
            result.append(.note(id: "no-results", text: "Ningún commit coincide con «\(query)»", lanes: []))
        }
        if hasMore { result.append(.loadMore) }
        return result
    }

    private func matches(_ commit: Commit, _ query: String) -> Bool {
        if commit.id.hasPrefix(query.lowercased()) { return true }
        let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]
        return commit.subject.range(of: query, options: options) != nil
            || commit.body.range(of: query, options: options) != nil
            || commit.authorName.range(of: query, options: options) != nil
            || commit.refs.contains { $0.name.range(of: query, options: options) != nil }
    }

    // MARK: Expandir / archivos

    func toggleExpanded(_ id: String) {
        if expanded.contains(id) {
            expanded.remove(id)
        } else {
            expanded.insert(id)
            if id == Self.workingID {
                Task { await loadWorkingCounts() }
            } else if let commit = commits.first(where: { $0.id == id }) {
                loadChanges(for: commit)
            }
        }
    }

    func loadChanges(for commit: Commit) {
        guard changes[commit.id] == nil, !loadingChanges.contains(commit.id) else { return }
        loadingChanges.insert(commit.id)
        Task {
            defer { loadingChanges.remove(commit.id) }
            do {
                changes[commit.id] = try await repository.changes(commit: commit.id,
                                                                   firstParent: commit.parents.first)
            } catch {
                changes[commit.id] = CommitChanges(files: [])
            }
        }
    }

    private func loadWorkingCounts() async {
        if let counts = try? await repository.workingNumstat(hasHead: status.headOid != nil),
           counts != workingCounts {
            workingCounts = counts
        }
    }

    // MARK: Selección y teclado

    func select(_ id: String?, scroll: Bool = false) {
        selection = id
        if scroll, let id { scrollRequest = ScrollRequest(id: id) }
    }

    func moveSelection(by offset: Int) {
        let ids = items.map(\.id).filter { $0 != "load-more" && !$0.hasPrefix("loading:") && !$0.hasPrefix("empty:") }
        guard !ids.isEmpty else { return }
        guard let current = selection, let index = ids.firstIndex(of: current) else {
            select(offset > 0 ? ids.first : ids.last, scroll: true)
            return
        }
        let next = min(max(index + offset, 0), ids.count - 1)
        select(ids[next], scroll: true)
    }

    /// Selecciona el commit en el que está parado el repo.
    func revealHead() {
        guard let head = status.headOid, graphRows[head] != nil || commits.contains(where: { $0.id == head }) else { return }
        searchText = ""
        select(head, scroll: true)
    }

    func commit(withID id: String) -> Commit? {
        commits.first { $0.id == id }
    }

    /// El commit seleccionado, o el de la fila de archivo seleccionada.
    var selectedCommit: Commit? {
        guard let selection else { return nil }
        if let commit = commit(withID: selection) { return commit }
        if selection.hasPrefix("f:") {
            let id = String(selection.dropFirst(2).prefix { $0 != ":" })
            return commit(withID: id)
        }
        return nil
    }

    // MARK: Operaciones de red

    func run(_ op: GitOperation) {
        guard operation == nil else { return }
        operation = op
        errorMessage = nil
        Task {
            defer { operation = nil }
            do {
                switch op {
                case .fetch:
                    try await repository.fetch()
                case .pull:
                    try await repository.pull()
                case .push:
                    var publishTo: String?
                    if status.branch != nil, status.upstream == nil {
                        let remotes = (try? await repository.remotes()) ?? []
                        publishTo = remotes.contains("origin") ? "origin" : remotes.first
                    }
                    try await repository.push(publishTo: publishTo)
                }
            } catch {
                errorMessage = error.localizedDescription
            }
            await reload()
        }
    }

    /// El botón de sincronizar: pull si hay algo para traer, si no push, si no fetch.
    func sync() {
        if status.behind > 0 {
            run(.pull)
        } else if status.ahead > 0 || (status.branch != nil && status.upstream == nil) {
            run(.push)
        } else {
            run(.fetch)
        }
    }
}
