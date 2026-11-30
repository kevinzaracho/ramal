import CoreServices
import Foundation
import SimpleGitCore

/// Mira con FSEvents la carpeta del repo y la de `.git`, y avisa qué cambió.
final class RepoWatcher {
    typealias Change = RepoChangeClassifier.Change

    private let classifier: RepoChangeClassifier
    private let onChange: (Change) -> Void
    nonisolated(unsafe) private var stream: FSEventStreamRef?

    init(root: URL, gitDirs: [URL], onChange: @escaping (Change) -> Void) {
        classifier = RepoChangeClassifier(gitDirectories: gitDirs.map(\.path))
        self.onChange = onChange

        // Rutas reales: FSEvents avisa con esas, y así no se mira dos veces la misma carpeta.
        let rootPath = RepoChangeClassifier.realPath(root.path)
        var paths = [rootPath]
        for dir in classifier.gitDirectories
        where !dir.lowercased().hasPrefix(rootPath.lowercased() + "/") && !paths.contains(dir) {
            paths.append(dir)
        }

        var context = FSEventStreamContext(
            version: 0,
            info: Unmanaged.passUnretained(self).toOpaque(),
            retain: nil, release: nil, copyDescription: nil)

        let callback: FSEventStreamCallback = { _, info, _, eventPaths, _, _ in
            guard let info else { return }
            let watcher = Unmanaged<RepoWatcher>.fromOpaque(info).takeUnretainedValue()
            let cfPaths = Unmanaged<CFArray>.fromOpaque(eventPaths).takeUnretainedValue()
            let changed = (cfPaths as? [String]) ?? []
            MainActor.assumeIsolated {
                if let change = watcher.classifier.classify(changed) { watcher.onChange(change) }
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
