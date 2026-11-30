import AppKit
import SwiftUI
import SimpleGitCore

/// La tarjeta que aparece al dejar el mouse sobre un commit (como el tooltip del grafo de VS Code).
/// Vive en un panel propio que no roba el foco, así la lista sigue respondiendo al teclado.
final class HoverCardController {
    static let shared = HoverCardController()

    private final class CardPanel: NSPanel {
        override var canBecomeKey: Bool { true }
        override var canBecomeMain: Bool { false }
    }

    private let panel: CardPanel
    private let hosting: NSHostingView<AnyView>
    private var showTask: Task<Void, Never>?
    private var hideTask: Task<Void, Never>?
    private var pendingKey: String?
    private(set) var visibleKey: String?
    private var cardHovered = false
    private var lastHiddenAt = Date.distantPast

    private init() {
        panel = CardPanel(contentRect: NSRect(x: 0, y: 0, width: 380, height: 200),
                          styleMask: [.borderless, .nonactivatingPanel],
                          backing: .buffered, defer: true)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .popUpMenu
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        panel.animationBehavior = .utilityWindow
        hosting = NSHostingView(rootView: AnyView(EmptyView()))
        hosting.sizingOptions = []
        panel.contentView = hosting
    }

    /// El mouse entró a una fila.
    /// - Parameters:
    ///   - rowTop: borde superior de la fila, en coordenadas de pantalla.
    func hoverBegan(key: String, rowTop: CGFloat, mouseX: CGFloat, window: NSWindow?,
                    content: @escaping () -> AnyView) {
        hideTask?.cancel()
        if visibleKey == key, panel.isVisible { return }
        showTask?.cancel()
        pendingKey = key
        // Si ya había una tarjeta abierta (o se cerró recién), la próxima aparece casi sin espera.
        let warm = panel.isVisible || Date().timeIntervalSince(lastHiddenAt) < 0.6
        let delay: Duration = warm ? .milliseconds(60) : .milliseconds(650)
        showTask = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard let self, !Task.isCancelled, self.pendingKey == key else { return }
            self.show(key: key, content: content(), rowTop: rowTop, mouseX: mouseX, window: window)
        }
    }

    /// El mouse salió de una fila.
    func hoverEnded(key: String) {
        if pendingKey == key {
            showTask?.cancel()
            pendingKey = nil
        }
        scheduleHide()
    }

    func cardHoverChanged(_ inside: Bool) {
        cardHovered = inside
        if inside {
            hideTask?.cancel()
        } else {
            scheduleHide()
        }
    }

    func hideNow() {
        showTask?.cancel()
        hideTask?.cancel()
        pendingKey = nil
        guard panel.isVisible else { return }
        panel.orderOut(nil)
        visibleKey = nil
        cardHovered = false
        lastHiddenAt = Date()
    }

    private func scheduleHide() {
        hideTask?.cancel()
        hideTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(220))
            guard let self, !Task.isCancelled, !self.cardHovered else { return }
            if self.pendingKey == nil { self.hideNow() }
        }
    }

    private func show(key: String, content: AnyView, rowTop: CGFloat, mouseX: CGFloat, window: NSWindow?) {
        hosting.rootView = content
        hosting.layoutSubtreeIfNeeded()
        let size = hosting.fittingSize
        let screen = window?.screen ?? NSScreen.main
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let margin: CGFloat = 6

        var x: CGFloat
        if let frame = window?.frame, frame.width <= 640 {
            // Ventana angosta al costado: la tarjeta va afuera, del lado que haya lugar.
            x = frame.maxX + margin
            if x + size.width > visible.maxX - margin { x = frame.minX - margin - size.width }
            if x < visible.minX + margin { x = mouseX + 18 }
        } else {
            x = mouseX + 18
            if x + size.width > visible.maxX - margin { x = mouseX - 18 - size.width }
        }
        x = min(max(x, visible.minX + margin), visible.maxX - size.width - margin)

        var y = rowTop + 8 - size.height
        y = min(max(y, visible.minY + margin), visible.maxY - size.height - margin)

        panel.setFrame(NSRect(x: x, y: y, width: size.width, height: size.height), display: true)
        panel.invalidateShadow()
        panel.orderFront(nil)
        visibleKey = key
        pendingKey = nil
    }
}

// MARK: - Contenido de la tarjeta

struct CommitCard: View {
    let commit: Commit
    let color: Color
    let store: RepoStore

    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 9) {
                AuthorAvatar(name: commit.authorName, email: commit.authorEmail)
                    .frame(width: 28, height: 28)
                VStack(alignment: .leading, spacing: 1) {
                    Text(commit.authorName)
                        .font(.system(size: 13, weight: .semibold))
                    Text("\(DateText.relative(commit.date)) · \(DateText.absolute(commit.date))")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                .lineLimit(1)
            }

            VStack(alignment: .leading, spacing: 6) {
                Text(commit.subject)
                    .font(.system(size: 13, weight: .semibold))
                    .fixedSize(horizontal: false, vertical: true)
                if !commit.body.isEmpty {
                    Text(commit.body)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .lineLimit(18)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Divider()

            statsLine

            if !commit.refs.isEmpty {
                FlowLayout(spacing: 5) {
                    ForEach(commit.refs) { ref in
                        RefBadge(ref: ref, color: ref.isCurrent ? .accentColor : color)
                    }
                }
            }

            Divider()

            HStack(spacing: 6) {
                Image(systemName: "number")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
                Text(commit.shortHash)
                    .font(.system(size: 12, design: .monospaced))
                Button {
                    Clipboard.copy(commit.id)
                    copied = true
                    Task {
                        try? await Task.sleep(for: .seconds(1.2))
                        copied = false
                    }
                } label: {
                    Image(systemName: copied ? "checkmark" : "doc.on.doc")
                        .font(.system(size: 11))
                        .frame(width: 18, height: 18)
                        .contentTransition(.symbolEffect(.replace))
                }
                .buttonStyle(.borderless)
                .help("Copiar el hash completo")
                Spacer()
                if commit.isMerge {
                    Label("Merge", systemImage: "arrow.triangle.merge")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(14)
        .frame(width: 400, alignment: .leading)
        .background(VisualEffectBackground(material: .popover, state: .active, cornerRadius: 12))
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5)
        }
        .onHover { HoverCardController.shared.cardHoverChanged($0) }
        .task(id: commit.id) { store.loadChanges(for: commit) }
    }

    @ViewBuilder
    private var statsLine: some View {
        HStack(spacing: 6) {
            if let changes = store.changes[commit.id] {
                Image(systemName: "doc.on.doc")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                Text(changes.files.count == 1 ? "1 archivo" : "\(changes.files.count) archivos")
                    .foregroundStyle(.secondary)
                if changes.additions > 0 || changes.deletions == 0 {
                    Text("+\(changes.additions)").foregroundStyle(DiffColors.added)
                }
                if changes.deletions > 0 {
                    Text("−\(changes.deletions)").foregroundStyle(DiffColors.deleted)
                }
                if commit.isMerge {
                    Text("(contra el primer padre)").foregroundStyle(.tertiary)
                }
            } else {
                ProgressView().controlSize(.mini)
                Text("Contando cambios…").foregroundStyle(.secondary)
            }
        }
        .font(.system(size: 12))
        .frame(height: 16)
    }
}

/// Iniciales sobre un color que sale del mail (siempre el mismo para la misma persona).
struct AuthorAvatar: View {
    let name: String
    let email: String

    var body: some View {
        let colorIndex = abs(email.lowercased().unicodeScalars.reduce(5381) { ($0 &* 33) &+ Int($1.value) })
        let tint = LanePalette.color(colorIndex)
        Circle()
            .fill(tint.gradient)
            .overlay {
                Text(initials)
                    .font(.system(size: 11, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
            }
    }

    private var initials: String {
        let parts = name.split(separator: " ").prefix(2)
        let letters = parts.compactMap(\.first).map(String.init).joined()
        return letters.isEmpty ? "?" : letters.uppercased()
    }
}

/// Acomoda las vistas en filas y salta de línea cuando no entran.
struct FlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var x: CGFloat = 0
        var y: CGFloat = 0
        var lineHeight: CGFloat = 0
        var width: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > 0, x + size.width > maxWidth {
                x = 0
                y += lineHeight + spacing
                lineHeight = 0
            }
            x += size.width + spacing
            lineHeight = max(lineHeight, size.height)
            width = max(width, x - spacing)
        }
        return CGSize(width: width, height: y + lineHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        var y = bounds.minY
        var lineHeight: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > bounds.minX, x + size.width > bounds.maxX {
                x = bounds.minX
                y += lineHeight + spacing
                lineHeight = 0
            }
            subview.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            lineHeight = max(lineHeight, size.height)
        }
    }
}
