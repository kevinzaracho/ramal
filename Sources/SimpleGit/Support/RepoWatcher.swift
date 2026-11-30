import CoreServices
import Foundation

/// Mira con FSEvents la carpeta del repo y la de `.git`, y avisa qué cambió.
final class RepoWatcher {
    enum Change {
        /// Cambió algo en `.git` (HEAD, ramas, index, fetch): hay que recargar todo.
        case repository
        /// Cambió un archivo del working tree: alcanza con `git status`.
        case workingTree
    }

    private let gitPaths: [String]
    private let onChange: (Change) -> Void
    nonisolated(unsafe) private var stream: FSEventStreamRef?

    init(root: URL, gitDirs: [URL], onChange: @escaping (Change) -> Void) {
        self.gitPaths = gitDirs.map { $0.standardizedFileURL.path + "/" }
        self.onChange = onChange

        var paths = [root.standardizedFileURL.path]
        for dir in gitDirs where !dir.standardizedFileURL.path.hasPrefix(root.standardizedFileURL.path + "/") {
            paths.append(dir.standardizedFileURL.path)
        }

        var context = FSEventStreamContext(
            version: 0,
            info: Unmanaged.passUnretained(self).toOpaque(),
            retain: nil, release: nil, copyDescription: nil)

        let callback: FSEventStreamCallback = { _, info, count, eventPaths, _, _ in
            guard let info else { return }
            let watcher = Unmanaged<RepoWatcher>.fromOpaque(info).takeUnretainedValue()
            let cfPaths = Unmanaged<CFArray>.fromOpaque(eventPaths).takeUnretainedValue()
            let changed = (cfPaths as? [String]) ?? []
            MainActor.assumeIsolated {
                watcher.handle(changed)
            }
        }

        let flags = FSEventStreamCreateFlags(
            kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagNoDefer)
        stream = FSEventStreamCreate(
            nil, callback, &context, paths as CFArray,
            FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.25, flags)
        if let stream {
            FSEventStreamSetDispatchQueue(stream, DispatchQueue.main)
            FSEventStreamStart(stream)
        }
    }

    private func handle(_ paths: [String]) {
        var repository = false
        var workingTree = false
        for path in paths {
            if let gitPath = gitPaths.first(where: { path.hasPrefix($0) || path + "/" == $0 }) {
                let relative = path.dropFirst(min(gitPath.count, path.count))
                // Objetos y locks cambian todo el tiempo y no dicen nada por sí solos.
                if relative.hasPrefix("objects/") || relative.hasSuffix(".lock") || relative.hasPrefix("logs/") {
                    continue
                }
                repository = true
            } else if path.contains("/node_modules/") || path.contains("/.git/") {
                continue
            } else {
                workingTree = true
            }
        }
        if repository { onChange(.repository) } else if workingTree { onChange(.workingTree) }
    }

    func stop() {
        guard let stream else { return }
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
        self.stream = nil
    }

    deinit {
        if let stream {
            FSEventStreamStop(stream)
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
        }
    }
}
