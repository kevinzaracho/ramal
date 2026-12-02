import SwiftUI
import SimpleGitCore

/// Fondo de una fila: selección y hover, con esquinas redondeadas como en una barra lateral.
struct RowHighlight: View {
    let isSelected: Bool
    let isHovered: Bool
    let isFocused: Bool

    var body: some View {
        RoundedRectangle(cornerRadius: 6, style: .continuous)
            .fill(fill)
            .padding(.horizontal, 6)
            .padding(.vertical, 0.5)
    }

    private var fill: Color {
        if isSelected {
            return isFocused ? Color.accentColor.opacity(0.26) : Color.primary.opacity(0.10)
        }
        return isHovered ? Color.primary.opacity(0.055) : .clear
    }
}

// MARK: - Badges de ramas y tags

struct RefBadge: View {
    let ref: GitRef
    let color: Color
    var compact = false

    var body: some View {
        HStack(spacing: 3) {
            Image(systemName: icon)
                .font(.system(size: 9, weight: .bold))
            if !compact {
                Text(ref.name)
                    .font(.system(size: 11, weight: .medium))
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
        }
        .padding(.horizontal, compact ? 5 : 7)
        .frame(height: 18)
        .frame(maxWidth: 170)
        .foregroundStyle(ref.isCurrent ? AnyShapeStyle(.white) : AnyShapeStyle(color))
        .background {
            Capsule(style: .continuous)
                .fill(ref.isCurrent ? AnyShapeStyle(color.gradient) : AnyShapeStyle(color.opacity(0.15)))
        }
        .overlay {
            Capsule(style: .continuous)
                .strokeBorder(color.opacity(ref.isCurrent ? 0 : 0.35), lineWidth: 0.6)
        }
        .fixedSize()
        .help(help)
    }

    private var icon: String {
        switch ref.kind {
        case .detachedHead: "smallcircle.filled.circle"
        case .localBranch: ref.isCurrent ? "target" : "arrow.triangle.branch"
        case .remoteBranch: "cloud"
        case .tag: "tag"
        }
    }

    private var help: String {
        switch ref.kind {
        case .detachedHead: "HEAD desacoplado"
        case .localBranch: ref.isCurrent ? "Rama actual: \(ref.name)" : "Rama local: \(ref.name)"
        case .remoteBranch: "Rama remota: \(ref.name)"
        case .tag: "Tag: \(ref.name)"
        }
    }
}

/// Hasta dos badges y un "+N" con el resto.
struct RefBadgeStrip: View {
    let refs: [GitRef]
    let color: Color

    var body: some View {
        HStack(spacing: 4) {
            ForEach(refs.prefix(2)) { ref in
                RefBadge(ref: ref, color: ref.isCurrent ? .accentColor : color)
            }
            if refs.count > 2 {
                Text("+\(refs.count - 2)")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(color)
                    .padding(.horizontal, 5)
                    .frame(height: 18)
                    .background(Capsule().fill(color.opacity(0.15)))
                    .help(refs.dropFirst(2).map(\.name).joined(separator: "\n"))
            }
        }
        .fixedSize()
    }
}

// MARK: - Fila de commit

struct CommitRowView: View {
    let commit: Commit
    let graph: GraphCellContent
    let color: Int
    let isHead: Bool
    let isSelected: Bool
    let isFocused: Bool
    let density: RowDensity
    let showDate: Bool
    let showAuthor: Bool
    let onHoverChange: (Bool, CGPoint?) -> Void

    @State private var isHovered = false

    var body: some View {
        HStack(spacing: 6) {
            GraphCell(content: graph)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) {
                    Text(commit.subject.isEmpty ? "(sin mensaje)" : commit.subject)
                        .font(.system(size: 13, weight: isHead ? .semibold : .regular))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if !commit.refs.isEmpty {
                        RefBadgeStrip(refs: commit.refs, color: LanePalette.color(color))
                            .layoutPriority(1)
                    }
                    if showDate && density == .compact {
                        // Se redibuja cada minuto, así «3 min» no queda congelado.
                        TimelineView(.everyMinute) { context in
                            Text(DateText.short(commit.date, now: context.date))
                        }
                            .font(.system(size: 11))
                            .monospacedDigit()
                            .foregroundStyle(.tertiary)
                            .fixedSize()
                    }
                    if showAuthor && density == .compact {
                        AuthorAvatar(name: commit.authorName, email: commit.authorEmail, size: 18)
                            .help(commit.authorName)
                    }
                }
                if density == .comfortable {
                    HStack(spacing: 4) {
                        if showAuthor {
                            AuthorAvatar(name: commit.authorName, email: commit.authorEmail, size: 15)
                        }
                        Text(commit.authorName)
                        Text("·")
                        TimelineView(.everyMinute) { context in
                            Text(DateText.relative(commit.date, now: context.date))
                        }
                        Spacer(minLength: 0)
                        Text(commit.shortHash)
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundStyle(.tertiary)
                    }
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                }
            }
            .padding(.trailing, 12)
        }
        .frame(height: density.commitHeight)
        .contentShape(Rectangle())
        .background(RowHighlight(isSelected: isSelected, isHovered: isHovered, isFocused: isFocused))
        .onContinuousHover { phase in
            switch phase {
            case .active(let location):
                if !isHovered {
                    isHovered = true
                    onHoverChange(true, location)
                }
            case .ended:
                isHovered = false
                onHoverChange(false, nil)
            }
        }
    }
}

// MARK: - Cambios sin confirmar

struct WorkingRowView: View {
    let row: GraphRow?
    let count: Int
    let counts: (Int, Int)?
    let branch: String?
    let isExpanded: Bool
    let isSelected: Bool
    let isFocused: Bool
    let density: RowDensity

    @State private var isHovered = false

    var body: some View {
        HStack(spacing: 6) {
            if let row {
                GraphCell(content: .node(row, .working))
            } else {
                GraphCell(content: .dot(color: 0, .working))
            }
            HStack(spacing: 6) {
                Text("Cambios sin confirmar")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Text("\(count)")
                    .font(.system(size: 10.5, weight: .semibold))
                    .monospacedDigit()
                    .padding(.horizontal, 6)
                    .frame(height: 16)
                    .background(Capsule().fill(Color.primary.opacity(0.1)))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 4)
                if let counts, isExpanded {
                    LineCountsView(additions: counts.0, deletions: counts.1)
                }
                Image(systemName: "chevron.right")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.tertiary)
                    .rotationEffect(.degrees(isExpanded ? 90 : 0))
            }
            .padding(.trailing, 12)
        }
        .frame(height: density.commitHeight)
        .contentShape(Rectangle())
        .background(RowHighlight(isSelected: isSelected, isHovered: isHovered, isFocused: isFocused))
        .onHover { isHovered = $0 }
        .help(branch.map { "Cambios en \($0) que todavía no tienen commit" } ?? "Cambios sin commit")
    }
}

// MARK: - Archivo

struct FileRowView: View {
    let path: String
    let oldPath: String?
    let status: FileStatus
    let additions: Int?
    let deletions: Int?
    let lanes: [GraphLane]
    let isSelected: Bool
    let isFocused: Bool
    let height: CGFloat

    @State private var isHovered = false

    private var fileName: String { (path as NSString).lastPathComponent }
    private var directory: String { (path as NSString).deletingLastPathComponent }

    var body: some View {
        HStack(spacing: 6) {
            GraphCell(content: .passThrough(lanes))
            HStack(spacing: 5) {
                Image(nsImage: FileIcons.icon(for: path))
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 16, height: 16)
                Text(fileName)
                    .font(.system(size: 12.5))
                    .strikethrough(status == .deleted, color: .secondary)
                    .lineLimit(1)
                    .layoutPriority(1)
                Text(directory)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                    .truncationMode(.head)
                Spacer(minLength: 4)
                if additions != nil || deletions != nil {
                    LineCountsView(additions: additions ?? 0, deletions: deletions ?? 0)
                        .opacity(isHovered || isSelected ? 1 : 0.75)
                }
                Text(status.rawValue)
                    .font(.system(size: 11, weight: .bold, design: .rounded))
                    .foregroundStyle(status.color)
                    .frame(width: 12)
                    .help(status.label)
            }
            .padding(.leading, 10)
            .padding(.trailing, 12)
        }
        .frame(height: height)
        .contentShape(Rectangle())
        .background(RowHighlight(isSelected: isSelected, isHovered: isHovered, isFocused: isFocused))
        .onHover { isHovered = $0 }
        .help(oldPath.map { "\($0) → \(path)" } ?? path)
    }
}

struct LineCountsView: View {
    let additions: Int
    let deletions: Int

    var body: some View {
        HStack(spacing: 4) {
            if additions > 0 { Text("+\(additions)").foregroundStyle(DiffColors.added) }
            if deletions > 0 { Text("−\(deletions)").foregroundStyle(DiffColors.deleted) }
        }
        .font(.system(size: 10.5, weight: .medium, design: .monospaced))
        .fixedSize()
    }
}

struct NoteRowView: View {
    let text: String
    let lanes: [GraphLane]
    let height: CGFloat
    var showsSpinner = false

    var body: some View {
        HStack(spacing: 6) {
            GraphCell(content: .passThrough(lanes))
            HStack(spacing: 6) {
                if showsSpinner { ProgressView().controlSize(.mini) }
                Text(text)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .padding(.leading, 10)
            Spacer()
        }
        .frame(height: height)
    }
}
