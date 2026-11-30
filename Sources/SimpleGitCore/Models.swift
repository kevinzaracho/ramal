import Foundation

// MARK: - Refs

/// Una rama, rama remota o tag que apunta a un commit.
public struct GitRef: Hashable, Sendable, Identifiable {
    public enum Kind: Int, Sendable, Comparable {
        case detachedHead = 0, localBranch, remoteBranch, tag
        public static func < (lhs: Kind, rhs: Kind) -> Bool { lhs.rawValue < rhs.rawValue }
    }

    /// `refs/heads/dev`, `refs/remotes/origin/dev`, `refs/tags/v1`, o `HEAD`.
    public let fullName: String
    public let kind: Kind
    /// Es la rama en la que está parado el repo (`HEAD -> refs/heads/dev`).
    public let isCurrent: Bool

    public init(fullName: String, kind: Kind, isCurrent: Bool = false) {
        self.fullName = fullName
        self.kind = kind
        self.isCurrent = isCurrent
    }

    public var id: String { fullName }

    /// `dev`, `origin/dev`, `v1`.
    public var name: String {
        for prefix in ["refs/heads/", "refs/remotes/", "refs/tags/"] where fullName.hasPrefix(prefix) {
            return String(fullName.dropFirst(prefix.count))
        }
        return fullName
    }

    /// Para una rama remota, el nombre del remoto (`origin`).
    public var remoteName: String? {
        guard kind == .remoteBranch else { return nil }
        return name.split(separator: "/", maxSplits: 1).first.map(String.init)
    }

    /// Parsea el `%D` de `git log --decorate=full`.
    /// Ejemplo: `HEAD -> refs/heads/dev, refs/remotes/origin/dev, tag: refs/tags/v1`.
    public static func parseDecorations(_ text: String) -> [GitRef] {
        var refs: [GitRef] = []
        for rawPart in text.components(separatedBy: ", ") {
            var part = rawPart.trimmingCharacters(in: .whitespaces)
            guard !part.isEmpty else { continue }
            var isCurrent = false
            if part.hasPrefix("HEAD -> ") {
                part = String(part.dropFirst("HEAD -> ".count))
                isCurrent = true
            } else if part == "HEAD" {
                refs.append(GitRef(fullName: "HEAD", kind: .detachedHead, isCurrent: true))
                continue
            }
            if part.hasPrefix("tag: ") { part = String(part.dropFirst("tag: ".count)) }

            if part.hasPrefix("refs/heads/") {
                refs.append(GitRef(fullName: part, kind: .localBranch, isCurrent: isCurrent))
            } else if part.hasPrefix("refs/remotes/") {
                // origin/HEAD es un alias del default del remoto: ruido.
                if part.hasSuffix("/HEAD") { continue }
                refs.append(GitRef(fullName: part, kind: .remoteBranch))
            } else if part.hasPrefix("refs/tags/") {
                refs.append(GitRef(fullName: part, kind: .tag))
            }
            // refs/stash, refs/notes, etc.: no se muestran.
        }
        return refs.sorted { lhs, rhs in
            if lhs.isCurrent != rhs.isCurrent { return lhs.isCurrent }
            if lhs.kind != rhs.kind { return lhs.kind < rhs.kind }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
    }
}

// MARK: - Commits

public struct Commit: Identifiable, Hashable, Sendable {
    public let id: String
    public let parents: [String]
    public let authorName: String
    public let authorEmail: String
    public let date: Date
    public let subject: String
    public let body: String
    public let refs: [GitRef]

    public init(id: String, parents: [String], authorName: String, authorEmail: String,
                date: Date, subject: String, body: String, refs: [GitRef]) {
        self.id = id
        self.parents = parents
        self.authorName = authorName
        self.authorEmail = authorEmail
        self.date = date
        self.subject = subject
        self.body = body
        self.refs = refs
    }

    public var shortHash: String { String(id.prefix(7)) }
    public var isMerge: Bool { parents.count > 1 }

    /// Mensaje completo (asunto + cuerpo).
    public var message: String {
        body.isEmpty ? subject : subject + "\n\n" + body
    }

    /// Campos separados por U+001F y commits terminados en NUL.
    public static let logFormat = "%H%x1f%P%x1f%an%x1f%ae%x1f%at%x1f%D%x1f%s%x1f%b%x00"

    public static func parseLog(_ data: Data) -> [Commit] {
        let text = String(decoding: data, as: UTF8.self)
        var commits: [Commit] = []
        commits.reserveCapacity(512)
        for record in text.split(separator: "\u{0}", omittingEmptySubsequences: true) {
            let trimmed = record.drop { $0 == "\n" }
            guard !trimmed.isEmpty else { continue }
            let fields = trimmed.split(separator: "\u{1f}", maxSplits: 7, omittingEmptySubsequences: false)
            guard fields.count >= 7 else { continue }
            let body = fields.count > 7
                ? fields[7].trimmingCharacters(in: .whitespacesAndNewlines)
                : ""
            commits.append(Commit(
                id: String(fields[0]),
                parents: fields[1].split(separator: " ").map(String.init),
                authorName: String(fields[2]),
                authorEmail: String(fields[3]),
                date: Date(timeIntervalSince1970: TimeInterval(fields[4]) ?? 0),
                subject: String(fields[6]),
                body: body,
                refs: GitRef.parseDecorations(String(fields[5]))
            ))
        }
        return commits
    }
}

// MARK: - Archivos cambiados

public enum FileStatus: String, Sendable, Hashable {
    case added = "A"
    case modified = "M"
    case deleted = "D"
    case renamed = "R"
    case copied = "C"
    case typeChanged = "T"
    case untracked = "U"
    case conflicted = "!"

    init(letter: Character) {
        switch letter {
        case "A": self = .added
        case "D": self = .deleted
        case "R": self = .renamed
        case "C": self = .copied
        case "T": self = .typeChanged
        case "U": self = .conflicted
        default: self = .modified
        }
    }

    public var label: String {
        switch self {
        case .added: "Agregado"
        case .modified: "Modificado"
        case .deleted: "Borrado"
        case .renamed: "Renombrado"
        case .copied: "Copiado"
        case .typeChanged: "Cambió de tipo"
        case .untracked: "Sin seguimiento"
        case .conflicted: "En conflicto"
        }
    }
}

/// Un archivo tocado por un commit.
public struct ChangedFile: Identifiable, Hashable, Sendable {
    public let path: String
    public let oldPath: String?
    public let status: FileStatus
    /// `nil` en archivos binarios.
    public var additions: Int?
    public var deletions: Int?

    public var id: String { path }
    public var fileName: String { (path as NSString).lastPathComponent }
    public var directory: String { (path as NSString).deletingLastPathComponent }
}

public struct CommitChanges: Sendable, Hashable {
    public let files: [ChangedFile]
    public var additions: Int { files.reduce(0) { $0 + ($1.additions ?? 0) } }
    public var deletions: Int { files.reduce(0) { $0 + ($1.deletions ?? 0) } }

    public init(files: [ChangedFile]) { self.files = files }

    /// Junta `--name-status -z` y `--numstat -z` de la misma comparación.
    public static func parse(nameStatus: Data, numstat: Data) -> CommitChanges {
        let counts = parseNumstat(numstat)

        // name-status: "M\0path\0" o "R087\0viejo\0nuevo\0"
        var files: [ChangedFile] = []
        let tokens = String(decoding: nameStatus, as: UTF8.self)
            .split(separator: "\u{0}", omittingEmptySubsequences: false).map(String.init)
        var j = 0
        while j < tokens.count {
            let code = tokens[j].trimmingCharacters(in: .whitespacesAndNewlines)
            j += 1
            guard let letter = code.first else { continue }
            let status = FileStatus(letter: letter)
            var oldPath: String?
            var path: String
            if (status == .renamed || status == .copied), j + 1 < tokens.count {
                oldPath = tokens[j]
                path = tokens[j + 1]
                j += 2
            } else {
                guard j < tokens.count else { break }
                path = tokens[j]
                j += 1
            }
            let count = counts[path]
            files.append(ChangedFile(path: path, oldPath: oldPath, status: status,
                                     additions: count?.additions, deletions: count?.deletions))
        }
        return CommitChanges(files: files)
    }

    /// Parsea `--numstat -z`: "12\t3\tpath\0" o, en renombres, "12\t3\t\0viejo\0nuevo\0".
    /// En binarios git pone "-" y queda `nil`.
    public static func parseNumstat(_ data: Data) -> [String: LineCounts] {
        var counts: [String: LineCounts] = [:]
        let tokens = String(decoding: data, as: UTF8.self)
            .split(separator: "\u{0}", omittingEmptySubsequences: false).map(String.init)
        var i = 0
        while i < tokens.count {
            let parts = tokens[i].split(separator: "\t", maxSplits: 2, omittingEmptySubsequences: false)
            i += 1
            guard parts.count == 3 else { continue }
            var path = String(parts[2])
            if path.isEmpty, i + 1 < tokens.count {
                path = tokens[i + 1]
                i += 2
            }
            counts[path] = LineCounts(additions: Int(parts[0]), deletions: Int(parts[1]))
        }
        return counts
    }
}

public struct LineCounts: Sendable, Hashable {
    public let additions: Int?
    public let deletions: Int?
}

// MARK: - Estado del working tree

public struct WorkingFile: Identifiable, Hashable, Sendable {
    public let path: String
    public let oldPath: String?
    /// Columna X de porcelain (index) e Y (working tree).
    public let indexCode: Character
    public let worktreeCode: Character

    public var id: String { path }
    public var fileName: String { (path as NSString).lastPathComponent }
    public var directory: String { (path as NSString).deletingLastPathComponent }
    public var isUntracked: Bool { indexCode == "?" }
    public var isStaged: Bool { indexCode != "." && indexCode != "?" }

    public var status: FileStatus {
        if indexCode == "?" { return .untracked }
        if indexCode == "u" { return .conflicted }
        // Se muestra lo más relevante de las dos columnas.
        for code in [indexCode, worktreeCode] where code != "." {
            return FileStatus(letter: code)
        }
        return .modified
    }
}

public struct RepoStatus: Sendable, Equatable {
    /// `nil` con HEAD desacoplado.
    public var branch: String?
    /// `nil` en un repo sin commits.
    public var headOid: String?
    public var upstream: String?
    public var ahead = 0
    public var behind = 0
    public var files: [WorkingFile] = []

    public init() {}

    /// Parsea `git status --porcelain=v2 --branch -z`.
    public static func parse(_ data: Data) -> RepoStatus {
        var status = RepoStatus()
        let tokens = String(decoding: data, as: UTF8.self)
            .split(separator: "\u{0}", omittingEmptySubsequences: true).map(String.init)
        var i = 0
        while i < tokens.count {
            let line = tokens[i]
            i += 1
            if line.hasPrefix("# ") {
                let parts = line.split(separator: " ", maxSplits: 2).map(String.init)
                guard parts.count == 3 else { continue }
                switch parts[1] {
                case "branch.oid": status.headOid = parts[2] == "(initial)" ? nil : parts[2]
                case "branch.head": status.branch = parts[2] == "(detached)" ? nil : parts[2]
                case "branch.upstream": status.upstream = parts[2]
                case "branch.ab":
                    for value in parts[2].split(separator: " ") {
                        if value.hasPrefix("+") { status.ahead = Int(value.dropFirst()) ?? 0 }
                        if value.hasPrefix("-") { status.behind = Int(value.dropFirst()) ?? 0 }
                    }
                default: break
                }
                continue
            }
            guard let type = line.first else { continue }
            switch type {
            case "1":
                let parts = line.split(separator: " ", maxSplits: 8, omittingEmptySubsequences: false)
                guard parts.count == 9 else { continue }
                let xy = Array(parts[1])
                status.files.append(WorkingFile(path: String(parts[8]), oldPath: nil,
                                                indexCode: xy[0], worktreeCode: xy[1]))
            case "2":
                let parts = line.split(separator: " ", maxSplits: 9, omittingEmptySubsequences: false)
                guard parts.count == 10 else { continue }
                let xy = Array(parts[1])
                let old = i < tokens.count ? tokens[i] : nil
                i += 1
                status.files.append(WorkingFile(path: String(parts[9]), oldPath: old,
                                                indexCode: xy[0], worktreeCode: xy[1]))
            case "u":
                let parts = line.split(separator: " ", maxSplits: 10, omittingEmptySubsequences: false)
                guard parts.count == 11 else { continue }
                status.files.append(WorkingFile(path: String(parts[10]), oldPath: nil,
                                                indexCode: "u", worktreeCode: "u"))
            case "?":
                status.files.append(WorkingFile(path: String(line.dropFirst(2)), oldPath: nil,
                                                indexCode: "?", worktreeCode: "?"))
            default:
                break
            }
        }
        return status
    }
}

// MARK: - Diff

public struct DiffLine: Identifiable, Sendable, Hashable {
    public enum Kind: Sendable, Hashable { case context, addition, deletion, hunk, note }
    public let id: Int
    public let kind: Kind
    public let text: String
    public let oldNumber: Int?
    public let newNumber: Int?
}

public struct FileDiff: Sendable {
    public let lines: [DiffLine]
    public let isBinary: Bool
    public let additions: Int
    public let deletions: Int
    public let truncated: Bool

    /// Parsea la salida de `git diff` de un solo archivo.
    public static func parse(_ data: Data, maxLines: Int = 30_000) -> FileDiff {
        let text = String(decoding: data, as: UTF8.self)
        var lines: [DiffLine] = []
        var isBinary = false
        var additions = 0
        var deletions = 0
        var inHunk = false
        var oldLine = 0
        var newLine = 0
        var truncated = false

        for raw in text.split(separator: "\n", omittingEmptySubsequences: false) {
            if lines.count >= maxLines { truncated = true; break }
            let line = String(raw)
            if line.hasPrefix("@@") {
                inHunk = true
                // @@ -12,7 +12,9 @@ contexto
                let scanner = line.dropFirst(3)
                let parts = scanner.split(separator: " ")
                if parts.count >= 2 {
                    oldLine = Int(parts[0].dropFirst().split(separator: ",").first ?? "") ?? 0
                    newLine = Int(parts[1].dropFirst().split(separator: ",").first ?? "") ?? 0
                }
                lines.append(DiffLine(id: lines.count, kind: .hunk, text: line, oldNumber: nil, newNumber: nil))
                continue
            }
            if !inHunk {
                if line.hasPrefix("Binary files") || line.hasPrefix("GIT binary patch") { isBinary = true }
                continue
            }
            guard let first = line.first else {
                // Línea vacía al final de la salida.
                continue
            }
            switch first {
            case "+":
                additions += 1
                lines.append(DiffLine(id: lines.count, kind: .addition, text: String(line.dropFirst()),
                                      oldNumber: nil, newNumber: newLine))
                newLine += 1
            case "-":
                deletions += 1
                lines.append(DiffLine(id: lines.count, kind: .deletion, text: String(line.dropFirst()),
                                      oldNumber: oldLine, newNumber: nil))
                oldLine += 1
            case " ":
                lines.append(DiffLine(id: lines.count, kind: .context, text: String(line.dropFirst()),
                                      oldNumber: oldLine, newNumber: newLine))
                oldLine += 1
                newLine += 1
            case "\\":
                lines.append(DiffLine(id: lines.count, kind: .note, text: String(line.dropFirst(2)),
                                      oldNumber: nil, newNumber: nil))
            default:
                // Empieza otro archivo (no debería pasar con un solo path).
                if line.hasPrefix("diff --git") { inHunk = false }
            }
        }
        return FileDiff(lines: lines, isBinary: isBinary, additions: additions,
                        deletions: deletions, truncated: truncated)
    }
}
