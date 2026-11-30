import AppKit
import SwiftUI
import SimpleGitCore

/// La ventana con un repo abierto: grafo, barra de herramientas y barra de estado.
struct RepoView: View {
    @Bindable var store: RepoStore
    let openRepository: (URL) -> Void

    @AppStorage(Prefs.alwaysOnTop) private var alwaysOnTop = false
    @AppStorage(Prefs.order) private var order = LogOrder.topological.rawValue
    @AppStorage(Prefs.pageSize) private var pageSize = 400
    @AppStorage(Prefs.autoFetch) private var autoFetch = 0
    @AppStorage(Prefs.recentRepos) private var recentRaw = ""
    @FocusState private var searchFocused: Bool

    var body: some View {
        GraphListView(store: store)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                VStack(spacing: 0) {
                    if let message = store.errorMessage {
                        ErrorBanner(message: message) { store.errorMessage = nil }
                    }
                    StatusBar(store: store)
                }
                .animation(.snappy(duration: 0.2), value: store.errorMessage)
            }
            .navigationTitle(store.repository.name)
            .toolbar { toolbar }
            .searchable(text: $store.searchText, placement: .toolbar, prompt: "Buscar commits")
            .searchFocused($searchFocused)
            .onChange(of: store.searchFocusRequest) { searchFocused = true }
            .onChange(of: order) { store.settingsChanged() }
            .onChange(of: pageSize) { store.settingsChanged() }
            .onChange(of: autoFetch) { store.configureAutoFetch() }
            .focusedSceneValue(\.repoStore, store)
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .navigation) {
            Menu {
                let recents = RecentRepos.decode(recentRaw).filter { $0 != store.repository.root.path }
                if !recents.isEmpty {
                    Section("Recientes") {
                        ForEach(recents, id: \.self) { path in
                            Button {
                                openRepository(URL(fileURLWithPath: path, isDirectory: true))
                            } label: {
                                Text((path as NSString).lastPathComponent)
                                Text((path as NSString).deletingLastPathComponent)
                            }
                        }
                    }
                }
                Button("Abrir repositorio…") {
                    if let url = chooseRepositoryFolder() { openRepository(url) }
                }
                Divider()
                Button("Mostrar en Finder") {
                    NSWorkspace.shared.activateFileViewerSelecting([store.repository.root])
                }
                Button("Copiar ruta") { Clipboard.copy(store.repository.root.path) }
            } label: {
                Text(store.repository.name)
                    .fontWeight(.semibold)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(maxWidth: 170)
            }
            .menuIndicator(.visible)
            .help(store.repository.root.path)
        }

        ToolbarItemGroup(placement: .primaryAction) {
            BranchFilterMenu(store: store)

            Toggle(isOn: $alwaysOnTop) {
                Label("Siempre encima", systemImage: alwaysOnTop ? "pin.fill" : "pin")
            }
            .help(alwaysOnTop ? "Dejar de mantener la ventana encima" : "Mantener la ventana encima de las demás")
        }
    }
}

// MARK: - Filtro de ramas

struct BranchFilterMenu: View {
    @Bindable var store: RepoStore

    var body: some View {
        Menu {
            Picker("Mostrar", selection: $store.filter) {
                Text("Auto: rama actual, su remoto y la base").tag(BranchFilter.auto)
                Text("Todas las ramas").tag(BranchFilter.all)
            }
            .pickerStyle(.inline)

            let locals = store.branches.filter { $0.ref.kind == .localBranch }
                .sorted { $0.date > $1.date }
            let remotes = store.branches.filter { $0.ref.kind == .remoteBranch }
                .sorted { $0.date > $1.date }
            if !locals.isEmpty {
                Picker("Ramas locales", selection: $store.filter) {
                    ForEach(locals) { branch in
                        Label(branch.ref.name, systemImage: branch.ref.isCurrent ? "target" : "arrow.triangle.branch")
                            .tag(BranchFilter.ref(branch.ref.fullName))
                    }
                }
                .pickerStyle(.inline)
            }
            if !remotes.isEmpty {
                Menu("Ramas remotas") {
                    Picker("Ramas remotas", selection: $store.filter) {
                        ForEach(remotes) { branch in
                            Label(branch.ref.name, systemImage: "cloud")
                                .tag(BranchFilter.ref(branch.ref.fullName))
                        }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                }
            }
        } label: {
            Label(store.filter.title, systemImage: "arrow.triangle.branch")
                .labelStyle(.titleAndIcon)
        }
        .menuIndicator(.visible)
        .help("Qué ramas mostrar")
    }
}

// MARK: - Barra de estado

struct StatusBar: View {
    let store: RepoStore

    var body: some View {
        HStack(spacing: 8) {
            Button {
                store.revealHead()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: store.status.branch == nil ? "smallcircle.filled.circle" : "arrow.triangle.branch")
                    Text(store.status.branch ?? "HEAD desacoplado")
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            .buttonStyle(.plain)
            .help("Ir al commit actual")

            syncButton

            Spacer(minLength: 6)

            if let operation = store.operation {
                ProgressView().controlSize(.mini)
                Text(operation.progressTitle)
                    .lineLimit(1)
            } else if store.lastLoad != nil {
                Text(commitCountText)
                    .lineLimit(1)
                    .foregroundStyle(.tertiary)
            }

            Button {
                store.run(.fetch)
            } label: {
                Image(systemName: "arrow.down.circle")
                    .font(.system(size: 12))
            }
            .buttonStyle(.plain)
            .disabled(store.operation != nil)
            .help("Fetch: traer las novedades del remoto (⌥⌘F)")
        }
        .font(.system(size: 11))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 12)
        .frame(height: 28)
        .background(.bar)
        .overlay(alignment: .top) { Divider() }
    }

    private var commitCountText: String {
        let count = store.commits.count
        return count == 1 ? "1 commit" : "\(count)\(store.hasMore ? "+" : "") commits"
    }

    @ViewBuilder
    private var syncButton: some View {
        let status = store.status
        if status.branch != nil {
            if status.upstream != nil {
                Button {
                    store.sync()
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "arrow.down")
                        Text("\(status.behind)")
                        Image(systemName: "arrow.up")
                        Text("\(status.ahead)")
                    }
                    .monospacedDigit()
                    .foregroundStyle(status.ahead + status.behind > 0 ? Color.accentColor : Color.secondary)
                }
                .buttonStyle(.plain)
                .disabled(store.operation != nil)
                .help(syncHelp(status))
            } else {
                Button {
                    store.run(.push)
                } label: {
                    Label("Publicar rama", systemImage: "icloud.and.arrow.up")
                }
                .buttonStyle(.plain)
                .disabled(store.operation != nil)
                .help("Hacer push de la rama y crearla en el remoto")
            }
        }
    }

    private func syncHelp(_ status: RepoStatus) -> String {
        var parts: [String] = []
        if status.behind > 0 { parts.append("\(status.behind) para traer (pull)") }
        if status.ahead > 0 { parts.append("\(status.ahead) para subir (push)") }
        let summary = parts.isEmpty ? "Al día con \(status.upstream ?? "el remoto")" : parts.joined(separator: ", ")
        let action = status.behind > 0 ? "Clic: pull" : (status.ahead > 0 ? "Clic: push" : "Clic: fetch")
        return "\(summary). \(action)"
    }
}

struct ErrorBanner: View {
    let message: String
    let dismiss: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.yellow)
            Text(message)
                .font(.system(size: 11.5))
                .textSelection(.enabled)
                .lineLimit(8)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button(action: dismiss) {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .semibold))
            }
            .buttonStyle(.borderless)
            .help("Cerrar")
        }
        .padding(10)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color.yellow.opacity(0.35), lineWidth: 0.5)
        }
        .padding(.horizontal, 8)
        .padding(.bottom, 6)
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }
}

// MARK: - Foco para los menús

struct RepoStoreKey: FocusedValueKey {
    typealias Value = RepoStore
}

struct OpenRepositoryKey: FocusedValueKey {
    typealias Value = (URL) -> Void
}

extension FocusedValues {
    var repoStore: RepoStore? {
        get { self[RepoStoreKey.self] }
        set { self[RepoStoreKey.self] = newValue }
    }

    var openRepository: ((URL) -> Void)? {
        get { self[OpenRepositoryKey.self] }
        set { self[OpenRepositoryKey.self] = newValue }
    }
}
