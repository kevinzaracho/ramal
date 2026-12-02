import Foundation

/// Decide qué hay que recargar según las rutas que avisa FSEvents.
///
/// FSEvents reporta rutas reales: sin symlinks (`/tmp` → `/private/tmp`) y con las mayúsculas
/// que tiene el disco. Las carpetas del repo se pasan por `realpath` y se comparan sin
/// distinguir mayúsculas, así coinciden aunque git o el usuario las hayan escrito distinto.
public struct RepoChangeClassifier: Sendable {
    public enum Change: Sendable, Equatable {
        /// Cambió algo en `.git` (HEAD, ramas, index, fetch): hay que recargar todo.
        case repository
        /// Cambió un archivo del working tree: alcanza con `git status`.
        case workingTree
    }

    /// Carpetas `.git` (la propia y la común si es un worktree), sin symlinks y con "/" al final.
    public let gitDirectories: [String]
    private let gitPrefixes: [String]

    public init(gitDirectories: [String]) {
        var unique: [String] = []
        for dir in gitDirectories.map(Self.realPath) where !unique.contains(dir) {
            unique.append(dir)
        }
        self.gitDirectories = unique
        // La más larga primero: en un worktree, `.git/worktrees/x/` gana a `.git/`.
        gitPrefixes = unique.map { $0.lowercased() + "/" }.sorted { $0.count > $1.count }
    }

    public func classify(_ paths: [String]) -> Change? {
        var workingTree = false
        for original in paths {
            let path = original.lowercased()
            if let prefix = gitPrefixes.first(where: { path.hasPrefix($0) || path + "/" == $0 }) {
                if !Self.isNoise(path.dropFirst(min(prefix.count, path.count))) { return .repository }
            } else if !(path.contains("/node_modules/") || path.contains("/.git/") || path.hasSuffix("/.git")) {
                workingTree = true
            }
        }
        return workingTree ? .workingTree : nil
    }

    /// Lo que git toca todo el tiempo sin que cambie nada que se vea en el grafo.
    static func isNoise(_ relative: Substring) -> Bool {
        relative.hasPrefix("objects/")
            || relative.hasPrefix("logs/")
            || relative.hasSuffix(".lock")
            // Los otros worktrees: sus commits igual tocan `refs/`, que sí se mira.
            || relative.hasPrefix("worktrees/")
            || relative.hasPrefix("fsmonitor--daemon")
    }

    /// La ruta real (sin symlinks, con las mayúsculas del disco) y sin "/" al final.
    public static func realPath(_ path: String) -> String {
        var result = path
        if let resolved = realpath(path, nil) {
            result = String(cString: resolved)
            free(resolved)
        }
        while result.count > 1, result.hasSuffix("/") { result.removeLast() }
        return result
    }
}
