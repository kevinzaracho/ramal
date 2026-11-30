import Foundation

public enum LogOrder: String, Sendable, CaseIterable {
    /// Agrupa por rama (como VS Code).
    case topological
    /// Más nuevo primero, respetando que un hijo vaya antes que su padre.
    case date

    var flag: String { self == .topological ? "--topo-order" : "--date-order" }
}

/// Una rama local o remota, para el filtro de ramas.
public struct BranchInfo: Identifiable, Hashable, Sendable {
    public let ref: GitRef
    public let oid: String
    public let upstream: String?
    public let date: Date
    public var id: String { ref.fullName }
}

/// Un repositorio git en disco. Todas las lecturas usan formatos "porcelain" y no toman locks.
public struct GitRepository: Sendable, Hashable {
    public let root: URL
    public let gitDir: URL
    public let commonDir: URL

    public var name: String { root.lastPathComponent }

    /// El árbol vacío de git, para comparar el primer commit de un repo.
    public static let emptyTree = "4b825dc642cb6eb9a060e54bf8d69288fbee4904"

    /// Abre el repo que contiene `url` (puede ser una subcarpeta).
    public static func open(at url: URL) async throws -> GitRepository {
        let output = try await GitRunner.string(
            ["rev-parse", "--path-format=absolute", "--show-toplevel", "--absolute-git-dir", "--git-common-dir"],
            in: url)
        let lines = output.split(separator: "\n").map(String.init)
        guard lines.count >= 3 else {
            throw GitError(arguments: ["rev-parse"], exitCode: 1, stderr: "No es un repositorio git.")
        }
        return GitRepository(
            root: URL(fileURLWithPath: lines[0], isDirectory: true),
            gitDir: URL(fileURLWithPath: lines[1], isDirectory: true),
            commonDir: URL(fileURLWithPath: lines[2], isDirectory: true).standardizedFileURL)
    }

    // MARK: Lectura

    @concurrent
    public func status() async throws -> RepoStatus {
        let data = try await GitRunner.run(
            ["status", "--porcelain=v2", "--branch", "-z", "--ignore-submodules=dirty"], in: root)
        return RepoStatus.parse(data)
    }

    @concurrent
    public func log(revisions: [String], limit: Int, order: LogOrder) async throws -> [Commit] {
        guard !revisions.isEmpty else { return [] }
        let data = try await GitRunner.run(
            ["log", order.flag, "--decorate=full", "--no-show-signature",
             "--format=\(Commit.logFormat)", "-n", String(limit)] + revisions + ["--"],
            in: root)
        return Commit.parseLog(data)
    }

    /// Ramas locales y remotas (sin los alias `origin/HEAD`).
    @concurrent
    public func branches() async throws -> [BranchInfo] {
        let output = try await GitRunner.string(
            ["for-each-ref", "--format=%(refname)%1f%(objectname)%1f%(upstream)%1f%(HEAD)%1f%(committerdate:unix)",
             "refs/heads", "refs/remotes"],
            in: root)
        return output.split(separator: "\n").compactMap { line in
            let f = line.split(separator: "\u{1f}", omittingEmptySubsequences: false).map(String.init)
            guard f.count >= 5 else { return nil }
            let name = f[0]
            if name.hasPrefix("refs/remotes/"), name.hasSuffix("/HEAD") { return nil }
            let kind: GitRef.Kind = name.hasPrefix("refs/heads/") ? .localBranch : .remoteBranch
            return BranchInfo(
                ref: GitRef(fullName: name, kind: kind, isCurrent: f[3] == "*"),
                oid: f[1],
                upstream: f[2].isEmpty ? nil : f[2],
                date: Date(timeIntervalSince1970: TimeInterval(f[4]) ?? 0))
        }
    }

    /// La rama "base" del repo: la que apunta `origin/HEAD` (por ejemplo `refs/remotes/origin/master`).
    @concurrent
    public func baseRef(remote: String?, among branches: [BranchInfo]) async -> String? {
        let names = Set(branches.map(\.ref.fullName))
        let remote = remote ?? "origin"
        if let target = try? await GitRunner.string(
            ["symbolic-ref", "-q", "refs/remotes/\(remote)/HEAD"], in: root)
            .trimmingCharacters(in: .whitespacesAndNewlines),
           names.contains(target) {
            return target
        }
        for candidate in ["refs/remotes/\(remote)/main", "refs/remotes/\(remote)/master",
                          "refs/heads/main", "refs/heads/master"] where names.contains(candidate) {
            return candidate
        }
        return nil
    }

    /// Archivos que cambió un commit (contra su primer padre, como VS Code).
    @concurrent
    public func changes(commit: String, firstParent: String?) async throws -> CommitChanges {
        let base = firstParent ?? Self.emptyTree
        async let nameStatus = GitRunner.run(
            ["diff", "--no-ext-diff", "-M", "--name-status", "-z", base, commit], in: root)
        async let numstat = GitRunner.run(
            ["diff", "--no-ext-diff", "-M", "--numstat", "-z", base, commit], in: root)
        return CommitChanges.parse(nameStatus: try await nameStatus, numstat: try await numstat)
    }

    /// Cuántas líneas cambiaron en los archivos sin confirmar (contra HEAD).
    @concurrent
    public func workingNumstat(hasHead: Bool) async throws -> [String: LineCounts] {
        let base = hasHead ? "HEAD" : Self.emptyTree
        let data = try await GitRunner.run(["diff", "--no-ext-diff", "-M", "--numstat", "-z", base], in: root)
        return CommitChanges.parseNumstat(data)
    }

    /// Diff de un archivo dentro de un commit.
    @concurrent
    public func diff(commit: String, firstParent: String?, path: String, oldPath: String?) async throws -> FileDiff {
        let base = firstParent ?? Self.emptyTree
        var args = ["diff", "--no-ext-diff", "-M", base, commit, "--"]
        if let oldPath, oldPath != path { args.append(oldPath) }
        args.append(path)
        return FileDiff.parse(try await GitRunner.run(args, in: root))
    }

    /// Diff de un archivo sin confirmar (staged + unstaged, contra HEAD).
    @concurrent
    public func workingDiff(path: String, oldPath: String?, untracked: Bool, hasHead: Bool) async throws -> FileDiff {
        if untracked {
            let data = try await GitRunner.run(
                ["diff", "--no-ext-diff", "--no-index", "--", "/dev/null", path],
                in: root, acceptedExitCodes: [0, 1])
            return FileDiff.parse(data)
        }
        var args = ["diff", "--no-ext-diff", "-M", hasHead ? "HEAD" : Self.emptyTree, "--"]
        if let oldPath, oldPath != path { args.append(oldPath) }
        args.append(path)
        return FileDiff.parse(try await GitRunner.run(args, in: root))
    }

    // MARK: Red

    private func networkEnvironment() async -> [String: String] {
        guard let path = await GitRunner.loginShellPath() else { return [:] }
        return ["PATH": path]
    }

    @concurrent
    public func fetch() async throws {
        _ = try await GitRunner.run(["fetch", "--all"], in: root,
                                    environment: await networkEnvironment(), timeout: 180)
    }

    @concurrent
    public func pull() async throws {
        _ = try await GitRunner.run(["pull"], in: root,
                                    environment: await networkEnvironment(), timeout: 900)
    }

    /// Push de la rama actual. Si no tiene upstream, la publica en `remote`.
    @concurrent
    public func push(publishTo remote: String?) async throws {
        var args = ["push"]
        if let remote { args += ["-u", remote, "HEAD"] }
        _ = try await GitRunner.run(args, in: root,
                                    environment: await networkEnvironment(), timeout: 1800)
    }

    @concurrent
    public func remotes() async throws -> [String] {
        try await GitRunner.string(["remote"], in: root)
            .split(separator: "\n").map(String.init)
    }
}
