import AppKit
import SwiftUI

@main
struct SimpleGitApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        WindowGroup("SimpleGit", id: "main") {
            ContentView()
        }
        .defaultSize(width: 420, height: 940)
        .defaultPosition(.trailing)
        .windowToolbarStyle(.unifiedCompact(showsTitle: false))
        .commands { AppCommands() }

        WindowGroup("Diff", id: "diff", for: DiffTarget.self) { $target in
            if let target {
                DiffView(target: target)
            }
        }
        .defaultSize(width: 820, height: 680)
        .windowToolbarStyle(.unified(showsTitle: true))

        Settings {
            SettingsView()
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSWindow.allowsAutomaticWindowTabbing = false
    }

    func applicationWillResignActive(_ notification: Notification) {
        HoverCardController.shared.hideNow()
    }
}

struct AppCommands: Commands {
    @FocusedValue(\.repoStore) private var store
    @FocusedValue(\.openRepository) private var openRepository
    @AppStorage(Prefs.alwaysOnTop) private var alwaysOnTop = false
    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        CommandGroup(after: .newItem) {
            Button("Abrir repositorio…") {
                guard let url = chooseRepositoryFolder() else { return }
                if let openRepository {
                    openRepository(url)
                } else {
                    RecentRepos.pendingForNewWindow = url.path
                    openWindow(id: "main")
                }
            }
            .keyboardShortcut("o")
        }

        CommandMenu("Repositorio") {
            Button("Actualizar") { store?.refreshNow() }
                .keyboardShortcut("r")
                .disabled(store == nil)
            Divider()
            Button("Fetch") { store?.run(.fetch) }
                .keyboardShortcut("f", modifiers: [.command, .option])
                .disabled(store == nil || store?.operation != nil)
            Button("Pull") { store?.run(.pull) }
                .keyboardShortcut("l", modifiers: [.command, .option])
                .disabled(store == nil || store?.operation != nil)
            Button("Push") { store?.run(.push) }
                .keyboardShortcut("p", modifiers: [.command, .option])
                .disabled(store == nil || store?.operation != nil)
            Divider()
            Button("Buscar commits") { store?.searchFocusRequest += 1 }
                .keyboardShortcut("f")
                .disabled(store == nil)
            Button("Ir al commit actual") { store?.revealHead() }
                .keyboardShortcut("h", modifiers: [.command, .option])
                .disabled(store == nil)
            Button("Copiar hash del commit") {
                if let commit = store?.selectedCommit { Clipboard.copy(commit.id) }
            }
            .keyboardShortcut("c", modifiers: [.command, .shift])
            .disabled(store?.selectedCommit == nil)
            Divider()
            Button("Mostrar en Finder") {
                if let root = store?.repository.root {
                    NSWorkspace.shared.activateFileViewerSelecting([root])
                }
            }
            .disabled(store == nil)
        }

        CommandGroup(after: .windowArrangement) {
            Toggle("Siempre encima", isOn: $alwaysOnTop)
                .keyboardShortcut("t", modifiers: [.command, .option])
        }
    }
}
