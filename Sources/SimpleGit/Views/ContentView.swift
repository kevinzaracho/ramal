import AppKit
import SwiftUI
import SimpleGitCore

/// Raíz de cada ventana: abre el repo guardado o muestra la bienvenida.
struct ContentView: View {
    @SceneStorage("repoPath") private var repoPath = ""
    @State private var store: RepoStore?
    @State private var loadError: String?
    @State private var isOpening = false
    @State private var loadingPath: String?
    @State private var window: NSWindow?
    @AppStorage(Prefs.translucent) private var translucent = true
    @AppStorage(Prefs.alwaysOnTop) private var alwaysOnTop = false
    @AppStorage(Prefs.allSpaces) private var allSpaces = false

    var body: some View {
        ZStack {
            if let store {
                RepoView(store: store, openRepository: open)
            } else if !isOpening {
                WelcomeView(error: loadError, open: open)
            }
            if isOpening {
                // Al cambiar de repo, el anterior queda abajo y el aviso aparece solo si tarda.
                OpeningView(path: repoPath, coversRepo: store != nil) {
                    loadingPath = nil
                    isOpening = false
                    repoPath = store?.repository.root.path ?? ""
                }
            }
        }
        .frame(minWidth: 300, minHeight: 360)
        .background {
            if translucent {
                VisualEffectBackground(material: .sidebar).ignoresSafeArea()
            } else {
                Color(nsColor: .windowBackgroundColor).ignoresSafeArea()
            }
        }
        .background(WindowReader { newWindow in
            guard window !== newWindow else { return }
            window = newWindow
            // La primera ventana recuerda dónde la dejaste, aunque macOS no restaure ventanas al abrir.
            if newWindow.frameAutosaveName.isEmpty {
                newWindow.setFrameAutosaveName("SimpleGitMainWindow")
            }
            store?.window = newWindow
            WindowPrefs.apply(to: newWindow, alwaysOnTop: alwaysOnTop, allSpaces: allSpaces)
        })
        .onChange(of: alwaysOnTop) { WindowPrefs.apply(to: window, alwaysOnTop: alwaysOnTop, allSpaces: allSpaces) }
        .onChange(of: allSpaces) { WindowPrefs.apply(to: window, alwaysOnTop: alwaysOnTop, allSpaces: allSpaces) }
        .focusedSceneValue(\.openRepository, open)
        .dropDestination(for: URL.self) { urls, _ in
            guard let url = urls.first else { return false }
            open(url)
            return true
        }
        .onAppear {
            if let pending = RecentRepos.pendingForNewWindow {
                RecentRepos.pendingForNewWindow = nil
                repoPath = pending
            } else if repoPath.isEmpty, let last = RecentRepos.takeInitialRepo() {
                repoPath = last
            }
        }
        .task(id: repoPath) { await load() }
        .onDisappear {
            store?.stop()
            HoverCardController.shared.hideNow()
        }
    }

    private func open(_ url: URL) {
        loadError = nil
        repoPath = url.standardizedFileURL.path
    }

    private func load() async {
        let path = repoPath
        guard !path.isEmpty else {
            store?.stop()
            store = nil
            return
        }
        if let store, store.repository.root.path == path { return }
        // SwiftUI a veces arranca la tarea dos veces seguidas para la misma ventana.
        guard loadingPath != path else { return }
        loadingPath = path
        isOpening = true
        defer {
            if loadingPath == path {
                loadingPath = nil
                isOpening = false
            }
        }
        do {
            let repository = try await GitRepository.open(at: URL(fileURLWithPath: path, isDirectory: true))
            // Mientras esperaba, el usuario canceló o eligió otro repo.
            guard repoPath == path || repoPath == repository.root.path else { return }
            store?.stop()
            let newStore = RepoStore(repository: repository)
            newStore.window = window
            store = newStore
            newStore.start()
            RecentRepos.add(repository.root.path)
            if repository.root.path != path { repoPath = repository.root.path }
        } catch {
            guard repoPath == path else { return }
            store?.stop()
            store = nil
            loadError = "No se pudo abrir «\((path as NSString).lastPathComponent)»: \(error.localizedDescription)"
            repoPath = ""
        }
    }
}

// MARK: - Abriendo

/// Mientras se abre un repo. Si tarda, casi siempre es macOS esperando que se autorice
/// el acceso a la carpeta (Escritorio, Documentos, discos externos…).
private struct OpeningView: View {
    let path: String
    /// Hay otro repo abierto abajo: tapa la ventana, pero recién si la apertura tarda.
    let coversRepo: Bool
    let cancel: () -> Void
    @State private var shown = false
    @State private var slow = false

    var body: some View {
        VStack(spacing: 14) {
            ProgressView()
                .controlSize(.small)
            if slow {
                VStack(spacing: 6) {
                    Text("Abriendo «\((path as NSString).lastPathComponent)»…")
                        .font(.system(size: 13, weight: .medium))
                    Text("Si macOS pregunta si SimpleGit puede acceder a la carpeta, tocá «Permitir».")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .padding(.horizontal, 24)
                Button("Cancelar", action: cancel)
                    .controlSize(.small)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            if coversRepo { Rectangle().fill(.regularMaterial).ignoresSafeArea() }
        }
        .opacity(shown || !coversRepo ? 1 : 0)
        .task {
            try? await Task.sleep(for: .seconds(0.3))
            withAnimation(.easeOut(duration: 0.2)) { shown = true }
            try? await Task.sleep(for: .seconds(1.2))
            withAnimation { slow = true }
        }
    }
}

// MARK: - Bienvenida

struct WelcomeView: View {
    let error: String?
    let open: (URL) -> Void

    @AppStorage(Prefs.recentRepos) private var recentRaw = ""

    var body: some View {
        VStack(spacing: 18) {
            Spacer(minLength: 20)
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 84, height: 84)
            VStack(spacing: 4) {
                Text("SimpleGit")
                    .font(.system(size: 20, weight: .semibold))
                Text("Abrí un repositorio para ver su historia")
                    .font(.system(size: 12.5))
                    .foregroundStyle(.secondary)
            }
            Button {
                if let url = chooseRepositoryFolder() { open(url) }
            } label: {
                Label("Abrir repositorio…", systemImage: "folder")
                    .padding(.horizontal, 6)
            }
            .controlSize(.large)
            .buttonStyle(.borderedProminent)
            .keyboardShortcut("o")

            if let error {
                Text(error)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.red)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 24)
            }

            let recents = RecentRepos.decode(recentRaw)
            if !recents.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Recientes")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 10)
                        .padding(.bottom, 4)
                    ForEach(recents.prefix(8), id: \.self) { path in
                        RecentRow(path: path) { open(URL(fileURLWithPath: path, isDirectory: true)) }
                    }
                }
                .frame(maxWidth: 320)
                .padding(.top, 8)
            }
            Spacer(minLength: 20)
            Text("También podés arrastrar una carpeta a esta ventana.")
                .font(.system(size: 11))
                .foregroundStyle(.tertiary)
                .padding(.bottom, 16)
        }
        .padding(.horizontal, 20)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct RecentRow: View {
    let path: String
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: "folder.fill")
                    .foregroundStyle(Color.accentColor)
                VStack(alignment: .leading, spacing: 0) {
                    Text((path as NSString).lastPathComponent)
                        .font(.system(size: 12.5, weight: .medium))
                    Text((path as NSString).abbreviatingWithTildeInPath)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .truncationMode(.head)
                }
                .lineLimit(1)
                Spacer()
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(hovered ? Color.primary.opacity(0.07) : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
    }
}
