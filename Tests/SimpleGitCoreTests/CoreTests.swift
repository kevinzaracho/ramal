import Foundation
import Testing
@testable import SimpleGitCore

private func commit(_ id: String, _ parents: [String] = []) -> Commit {
    Commit(id: id, parents: parents, authorName: "A", authorEmail: "a@a", date: .now,
           subject: id, body: "", refs: [])
}

@Suite("Grafo")
struct GraphLayoutTests {
    @Test("Historia lineal: todo en la columna 0")
    func linear() {
        let rows = GraphLayout.compute([commit("c", ["b"]), commit("b", ["a"]), commit("a")], colorCount: 8)
        #expect(rows.map(\.column) == [0, 0, 0])
        #expect(rows.map(\.width) == [1, 1, 1])
        #expect(rows[0].input.isEmpty)
        #expect(rows[2].output.isEmpty)
        #expect(!rows[2].hasParentLine)
        #expect(Set(rows.map(\.color)).count == 1)
    }

    @Test("Rama que se separa y vuelve con un merge")
    func branchAndMerge() {
        // m es merge de (b1, f1); f1 sale de a; b1 sale de a.
        let commits = [
            commit("m", ["b1", "f1"]),
            commit("b1", ["a"]),
            commit("f1", ["a"]),
            commit("a"),
        ]
        let rows = GraphLayout.compute(commits, colorCount: 8)
        #expect(rows[0].column == 0)
        #expect(rows[0].mergeLanes == [1])
        #expect(rows[0].output.map(\.target) == ["b1", "f1"])
        // b1 sigue en la columna 0, f1 en la 1.
        #expect(rows[1].column == 0)
        #expect(rows[2].column == 1)
        // En "a" se juntan los dos carriles.
        #expect(rows[3].input.map(\.target) == ["a", "a"])
        #expect(rows[3].inputDestinations == [nil, nil])
        #expect(rows[3].column == 0)
        // El carril de la rama tiene otro color.
        #expect(rows[0].output[0].color != rows[0].output[1].color)
    }

    @Test("Punta de rama nueva va a una columna libre a la derecha")
    func newTip() {
        let commits = [
            commit("x", ["a"]),
            commit("y", ["a"]),
            commit("a"),
        ]
        let rows = GraphLayout.compute(commits, colorCount: 8)
        #expect(rows[0].column == 0)
        #expect(rows[1].column == 1)
        #expect(rows[1].input.map(\.target) == ["a"])
        #expect(rows[1].output.map(\.target) == ["a", "a"])
        #expect(rows[2].column == 0)
        #expect(rows[2].output.isEmpty)
    }

    @Test("Los carriles se corren a la izquierda cuando se libera uno")
    func compaction() {
        // Tres puntas: p (padre a), q (padre a), r (padre z). Al llegar a "a" se libera la columna 1
        // y el carril de r (columna 2) pasa a la 1.
        let commits = [
            commit("p", ["a"]),
            commit("q", ["a"]),
            commit("r", ["z"]),
            commit("a", ["z"]),
            commit("z"),
        ]
        let rows = GraphLayout.compute(commits, colorCount: 8)
        let rowA = rows[3]
        #expect(rowA.input.map(\.target) == ["a", "a", "z"])
        #expect(rowA.inputDestinations == [nil, nil, 1])
        #expect(rowA.output.map(\.target) == ["z", "z"])
    }

    @Test("Las líneas que salen de un commit marcado van punteadas")
    func dashed() {
        let rows = GraphLayout.compute([commit("WIP", ["h"]), commit("h")], colorCount: 4,
                                       dashedFrom: ["WIP"])
        #expect(rows[0].output.first?.dashed == true)
        #expect(rows[1].input.first?.dashed == true)
    }
}

@Suite("Parsing")
struct ParsingTests {
    @Test func decorations() {
        let refs = GitRef.parseDecorations(
            "HEAD -> refs/heads/dev, refs/remotes/origin/dev, refs/remotes/origin/HEAD, tag: refs/tags/v1.2")
        #expect(refs.map(\.name) == ["dev", "origin/dev", "v1.2"])
        #expect(refs[0].isCurrent)
        #expect(refs[1].kind == .remoteBranch)
        #expect(refs[1].remoteName == "origin")
        #expect(refs[2].kind == .tag)
        #expect(GitRef.parseDecorations("HEAD").first?.kind == .detachedHead)
        #expect(GitRef.parseDecorations("").isEmpty)
    }

    @Test func log() {
        let raw = "aaa\u{1f}bbb ccc\u{1f}Kevin\u{1f}k@x\u{1f}1700000000\u{1f}HEAD -> refs/heads/dev\u{1f}fix: algo\u{1f}cuerpo\nlargo\n\u{0}\n"
            + "bbb\u{1f}\u{1f}Ana\u{1f}a@x\u{1f}1600000000\u{1f}\u{1f}init\u{1f}\u{0}\n"
        let commits = Commit.parseLog(Data(raw.utf8))
        #expect(commits.count == 2)
        #expect(commits[0].parents == ["bbb", "ccc"])
        #expect(commits[0].isMerge)
        #expect(commits[0].body == "cuerpo\nlargo")
        #expect(commits[0].refs.first?.name == "dev")
        #expect(commits[1].parents.isEmpty)
        #expect(commits[1].body.isEmpty)
        #expect(commits[1].date == Date(timeIntervalSince1970: 1_600_000_000))
    }

    @Test func status() {
        let raw = [
            "# branch.oid 43c4508f",
            "# branch.head dev",
            "# branch.upstream origin/dev",
            "# branch.ab +2 -1",
            "1 .M N... 100644 100644 100644 aaa aaa src/a.ts",
            "1 A. N... 000000 100644 100644 000 bbb src/nuevo.ts",
            "2 R. N... 100644 100644 100644 ccc ccc R100 src/despues.ts",
            "src/antes.ts",
            "? notas.txt",
        ].joined(separator: "\u{0}") + "\u{0}"
        let status = RepoStatus.parse(Data(raw.utf8))
        #expect(status.branch == "dev")
        #expect(status.upstream == "origin/dev")
        #expect(status.ahead == 2)
        #expect(status.behind == 1)
        #expect(status.files.map(\.path) == ["src/a.ts", "src/nuevo.ts", "src/despues.ts", "notas.txt"])
        #expect(status.files.map(\.status) == [.modified, .added, .renamed, .untracked])
        #expect(status.files[2].oldPath == "src/antes.ts")
    }

    @Test func detachedAndInitial() {
        let raw = "# branch.oid (initial)\u{0}# branch.head (detached)\u{0}"
        let status = RepoStatus.parse(Data(raw.utf8))
        #expect(status.branch == nil)
        #expect(status.headOid == nil)
    }

    @Test func changes() {
        let nameStatus = "M\u{0}src/a.ts\u{0}R087\u{0}src/viejo.ts\u{0}src/nuevo.ts\u{0}A\u{0}img.png\u{0}"
        let numstat = "10\t2\tsrc/a.ts\u{0}3\t1\t\u{0}src/viejo.ts\u{0}src/nuevo.ts\u{0}-\t-\timg.png\u{0}"
        let changes = CommitChanges.parse(nameStatus: Data(nameStatus.utf8), numstat: Data(numstat.utf8))
        #expect(changes.files.count == 3)
        #expect(changes.files[1].status == .renamed)
        #expect(changes.files[1].oldPath == "src/viejo.ts")
        #expect(changes.files[1].additions == 3)
        #expect(changes.files[2].additions == nil)
        #expect(changes.additions == 13)
        #expect(changes.deletions == 3)
    }

    @Test func diff() {
        let raw = """
        diff --git a/x.ts b/x.ts
        index 1..2 100644
        --- a/x.ts
        +++ b/x.ts
        @@ -10,3 +10,4 @@ function algo() {
         uno
        -dos
        +dos!
        +tres
         cuatro
        \\ No newline at end of file

        """
        let diff = FileDiff.parse(Data(raw.utf8))
        #expect(diff.additions == 2)
        #expect(diff.deletions == 1)
        #expect(diff.lines.first?.kind == .hunk)
        #expect(diff.lines[1].oldNumber == 10 && diff.lines[1].newNumber == 10)
        #expect(diff.lines[2].kind == .deletion && diff.lines[2].oldNumber == 11)
        #expect(diff.lines[3].kind == .addition && diff.lines[3].newNumber == 11)
        #expect(diff.lines[5].oldNumber == 12 && diff.lines[5].newNumber == 13)
        #expect(diff.lines.last?.kind == .note)
        #expect(!diff.isBinary)
        #expect(FileDiff.parse(Data("diff --git a/i b/i\nBinary files a/i and b/i differ\n".utf8)).isBinary)
    }
}

@Suite("Cambios en disco")
struct RepoChangeClassifierTests {
    /// Un repo de mentira en una carpeta temporal, más un symlink que apunta a ella.
    private func makeRepo() throws -> (real: String, viaLink: String) {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("simplegit-tests-\(UUID().uuidString)")
        let repo = base.appendingPathComponent("Repo")
        try FileManager.default.createDirectory(at: repo.appendingPathComponent(".git/refs/heads"),
                                                withIntermediateDirectories: true)
        let link = base.appendingPathComponent("enlace")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: repo)
        return (RepoChangeClassifier.realPath(repo.path), link.path)
    }

    @Test("Git dice una ruta con symlink y FSEvents la real (/tmp → /private/tmp)")
    func symlinkedRepository() throws {
        let (real, viaLink) = try makeRepo()
        let classifier = RepoChangeClassifier(gitDirectories: [viaLink + "/.git"])
        #expect(classifier.classify([real + "/.git/refs/heads/dev"]) == .repository)
        #expect(classifier.classify([real + "/.git/COMMIT_EDITMSG"]) == .repository)
        #expect(classifier.classify([real + "/src/app.ts"]) == .workingTree)
    }

    @Test("La carpeta temporal del sistema también pasa por un symlink (/var → /private/var)")
    func privatePrefix() throws {
        let (real, _) = try makeRepo()
        #expect(real.hasPrefix("/private/"))
        let withoutPrivate = String(real.dropFirst("/private".count))
        let classifier = RepoChangeClassifier(gitDirectories: [withoutPrivate + "/.git"])
        #expect(classifier.classify([real + "/.git/HEAD"]) == .repository)
    }

    @Test("Mayúsculas distintas a las del disco")
    func caseInsensitive() throws {
        let (real, _) = try makeRepo()
        let classifier = RepoChangeClassifier(gitDirectories: [real.replacingOccurrences(of: "/Repo", with: "/repo") + "/.git"])
        #expect(classifier.classify([real + "/.git/refs/heads/dev"]) == .repository)
    }

    @Test("Lo que no cambia nada visible no recarga")
    func noise() throws {
        let (real, _) = try makeRepo()
        let classifier = RepoChangeClassifier(gitDirectories: [real + "/.git"])
        let git = real + "/.git/"
        #expect(classifier.classify([git + "objects/d1/abc", git + "index.lock", git + "logs/HEAD",
                                     git + "worktrees/otro/index"]) == nil)
        #expect(classifier.classify([real + "/node_modules/x/index.js", real + "/sub/.git/HEAD"]) == nil)
        // Un commit real: entre el ruido viene la rama.
        #expect(classifier.classify([git + "objects/d1/abc", git + "index.lock", git + "refs/heads/dev"]) == .repository)
    }
}
