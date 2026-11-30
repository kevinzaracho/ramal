import AppKit
import SwiftUI
import SimpleGitCore

/// Qué diff mostrar en una ventana. Es `Codable` para que SwiftUI pueda restaurar la ventana.
struct DiffTarget: Codable, Hashable {
    var repoPath: String
    /// `nil` para cambios sin confirmar.
    var commit: String?
    var parent: String?
    var path: String
    var oldPath: String?
    var status: String
    var untracked: Bool
    var subtitle: String

    var fileName: String { (path as NSString).lastPathComponent }
}

struct DiffView: View {
    let target: DiffTarget

    @State private var diff: FileDiff?
    @State private var error: String?
    @AppStorage("diffWrapLines") private var wrapLines = true

    private var fileStatus: FileStatus { FileStatus(rawValue: target.status) ?? .modified }

    var body: some View {
        content
            .frame(minWidth: 480, minHeight: 320)
            .background(Color(nsColor: .textBackgroundColor))
            .navigationTitle(target.fileName)
            .navigationSubtitle(target.subtitle)
            .toolbar {
                ToolbarItem(placement: .status) {
                    if let diff {
                        LineCountsView(additions: diff.additions, deletions: diff.deletions)
                    }
                }
                ToolbarItemGroup(placement: .primaryAction) {
                    Toggle(isOn: $wrapLines) {
                        Label("Ajustar líneas", systemImage: "text.word.spacing")
                    }
                    .help("Ajustar las líneas largas al ancho de la ventana")
                    Button {
                        Clipboard.copy(target.path)
                    } label: {
                        Label("Copiar ruta", systemImage: "doc.on.clipboard")
                    }
                    .help("Copiar la ruta del archivo")
                    Button {
                        let url = URL(fileURLWithPath: target.repoPath).appendingPathComponent(target.path)
                        NSWorkspace.shared.activateFileViewerSelecting([url])
                    } label: {
                        Label("Mostrar en Finder", systemImage: "folder")
                    }
                    .help("Mostrar en Finder")
                    .disabled(!FileManager.default.fileExists(
                        atPath: URL(fileURLWithPath: target.repoPath).appendingPathComponent(target.path).path))
                }
            }
            .task(id: target) { await load() }
    }

    @ViewBuilder
    private var content: some View {
        if let error {
            ContentUnavailableView("No se pudo mostrar el diff", systemImage: "exclamationmark.triangle",
                                   description: Text(error))
        } else if let diff {
            if diff.isBinary {
                ContentUnavailableView("Archivo binario", systemImage: "doc.zipper",
                                       description: Text("No se puede mostrar el diff de «\(target.fileName)»."))
            } else if diff.lines.isEmpty {
                ContentUnavailableView("Sin diferencias de texto", systemImage: "equal.circle",
                                       description: Text(emptyDescription))
            } else {
                DiffLinesView(diff: diff, wrapLines: wrapLines, header: header)
            }
        } else {
            ProgressView()
                .controlSize(.small)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var emptyDescription: String {
        switch fileStatus {
        case .renamed: "El archivo solo se renombró."
        case .added: "Es un archivo vacío."
        default: "Puede que solo hayan cambiado los permisos."
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            Image(nsImage: FileIcons.icon(for: target.path))
                .resizable()
                .frame(width: 18, height: 18)
            VStack(alignment: .leading, spacing: 1) {
                if let oldPath = target.oldPath, oldPath != target.path {
                    Text("\(oldPath) → \(target.path)")
                } else {
                    Text(target.path)
                }
            }
            .font(.system(size: 12, weight: .medium))
            .lineLimit(1)
            .truncationMode(.head)
            Spacer()
            Text(fileStatus.label)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(fileStatus.color)
                .padding(.horizontal, 7)
                .padding(.vertical, 2)
                .background(Capsule().fill(fileStatus.color.opacity(0.14)))
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
    }

    private func load() async {
        diff = nil
        error = nil
        let root = URL(fileURLWithPath: target.repoPath, isDirectory: true)
        do {
            let repository = try await GitRepository.open(at: root)
            if let commit = target.commit {
                diff = try await repository.diff(commit: commit, firstParent: target.parent,
                                                 path: target.path, oldPath: target.oldPath)
            } else {
                diff = try await repository.workingDiff(path: target.path, oldPath: target.oldPath,
                                                        untracked: target.untracked,
                                                        hasHead: target.parent != nil)
            }
        } catch {
            self.error = error.localizedDescription
        }
    }
}

private struct DiffLinesView<Header: View>: View {
    let diff: FileDiff
    let wrapLines: Bool
    let header: Header

    private var gutterWidth: CGFloat {
        let maxNumber = diff.lines.reduce(0) { max($0, $1.oldNumber ?? 0, $1.newNumber ?? 0) }
        return CGFloat(String(maxNumber).count) * 7.5 + 12
    }

    var body: some View {
        ScrollView(wrapLines ? .vertical : [.vertical, .horizontal]) {
            LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                Section {
                    ForEach(diff.lines) { line in
                        DiffLineRow(line: line, gutterWidth: gutterWidth, wrap: wrapLines)
                    }
                    if diff.truncated {
                        Text("El diff es muy largo: se muestran las primeras \(diff.lines.count) líneas.")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .padding(12)
                    }
                } header: {
                    header
                        .background(.bar)
                        .overlay(alignment: .bottom) { Divider() }
                }
            }
            .padding(.bottom, 12)
        }
    }
}

private struct DiffLineRow: View {
    let line: DiffLine
    let gutterWidth: CGFloat
    let wrap: Bool

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            if line.kind == .hunk {
                Text(line.text)
                    .foregroundStyle(.secondary)
                    .padding(.leading, gutterWidth * 2 + 6)
                    .padding(.vertical, 3)
                    .lineLimit(1)
                Spacer(minLength: 0)
            } else {
                Text(line.oldNumber.map(String.init) ?? "")
                    .frame(width: gutterWidth, alignment: .trailing)
                    .foregroundStyle(.tertiary)
                Text(line.newNumber.map(String.init) ?? "")
                    .frame(width: gutterWidth, alignment: .trailing)
                    .foregroundStyle(.tertiary)
                Text(marker)
                    .frame(width: 22)
                    .foregroundStyle(markerColor)
                Group {
                    if wrap {
                        Text(displayText)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .fixedSize(horizontal: false, vertical: true)
                    } else {
                        Text(displayText)
                            .fixedSize()
                    }
                }
                .foregroundStyle(line.kind == .note ? AnyShapeStyle(.secondary) : AnyShapeStyle(.primary))
                .italic(line.kind == .note)
                .padding(.trailing, 12)
            }
        }
        .font(.system(size: 12, design: .monospaced))
        .padding(.vertical, 0.5)
        .frame(maxWidth: wrap ? .infinity : nil, alignment: .leading)
        .background(background)
        .textSelection(.enabled)
    }

    private var displayText: String {
        line.text.replacingOccurrences(of: "\t", with: "    ")
    }

    private var marker: String {
        switch line.kind {
        case .addition: "+"
        case .deletion: "−"
        default: ""
        }
    }

    private var markerColor: Color {
        switch line.kind {
        case .addition: DiffColors.added
        case .deletion: DiffColors.deleted
        default: .secondary
        }
    }

    private var background: Color {
        switch line.kind {
        case .addition: DiffColors.added.opacity(0.14)
        case .deletion: DiffColors.deleted.opacity(0.14)
        case .hunk: Color.accentColor.opacity(0.08)
        default: .clear
        }
    }
}
