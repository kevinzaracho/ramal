import AppKit
import SwiftUI
import UniformTypeIdentifiers
import SimpleGitCore

// MARK: - Preferencias

enum Prefs {
    static let order = "graphOrder"
    static let density = "rowDensity"
    static let showDates = "showDates"
    static let showAuthors = "showAuthors"
    static let pageSize = "pageSize"
    static let autoFetch = "autoFetchMinutes"
    static let alwaysOnTop = "alwaysOnTop"
    static let allSpaces = "visibleOnAllSpaces"
    static let hoverCards = "hoverCards"
    static let translucent = "translucentWindow"
    static let recentRepos = "recentRepositories"
    static let lastRepo = "lastRepository"
}

enum RowDensity: String, CaseIterable, Identifiable {
    case compact, comfortable
    var id: String { rawValue }
    var commitHeight: CGFloat { self == .compact ? 26 : 42 }
    var fileHeight: CGFloat { 24 }
    var title: String { self == .compact ? "Compacta" : "Cómoda" }
}

// MARK: - Colores de los carriles

enum LanePalette {
    /// (modo claro, modo oscuro)
    private static let specs: [(UInt32, UInt32)] = [
        (0xD6336C, 0xF0609E), // rosa
        (0x0E9F9A, 0x3DD2CC), // turquesa
        (0xD9790B, 0xF7A541), // naranja
        (0x7B5CE0, 0xA48BFA), // violeta
        (0x2F7BD9, 0x5AA9FF), // azul
        (0x23A35A, 0x5BD68A), // verde
        (0xE0483A, 0xFF7A6B), // coral
        (0xB08A00, 0xE8CB4A), // amarillo
        (0x1594BF, 0x67D4F5), // celeste
        (0x6E9E1A, 0xB2DE5A), // lima
    ]

    static let colors: [Color] = specs.map { Color(nsColor: dynamicColor(light: $0.0, dark: $0.1)) }
    static var count: Int { specs.count }

    static func color(_ index: Int) -> Color {
        colors[wrap(index)]
    }

    /// La versión intensa del color (la de modo claro) en los dos modos: para rellenos con
    /// texto blanco encima, que con los tonos claros del modo oscuro no se leería.
    static func deep(_ index: Int) -> Color {
        deepColors[wrap(index)]
    }

    private static let deepColors: [Color] = specs.map { Color(nsColor: NSColor(hex: $0.0)) }

    private static func wrap(_ index: Int) -> Int {
        ((index % specs.count) + specs.count) % specs.count
    }

    nonisolated static func dynamicColor(light: UInt32, dark: UInt32) -> NSColor {
        NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            return NSColor(hex: isDark ? dark : light)
        }
    }
}

/// Cada autor con su color (siempre el mismo, sale del mail) y sus iniciales.
enum AuthorStyle {
    static func colorIndex(name: String, email: String) -> Int {
        let key = (email.isEmpty ? name : email).lowercased()
        let hash = key.unicodeScalars.reduce(5381) { ($0 &* 33) &+ Int($1.value) }
        return Int(hash.magnitude % UInt(LanePalette.count))
    }

    static func initials(_ name: String, max: Int = 2) -> String {
        let letters = name.split(separator: " ").prefix(max).compactMap(\.first).map(String.init).joined()
        return letters.isEmpty ? "?" : letters.uppercased()
    }
}

extension NSColor {
    nonisolated convenience init(hex: UInt32) {
        self.init(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
                  green: CGFloat((hex >> 8) & 0xFF) / 255,
                  blue: CGFloat(hex & 0xFF) / 255,
                  alpha: 1)
    }
}

extension FileStatus {
    var color: Color {
        switch self {
        case .added, .untracked: Color(nsColor: LanePalette.dynamicColor(light: 0x23A35A, dark: 0x5BD68A))
        case .modified, .typeChanged: Color(nsColor: LanePalette.dynamicColor(light: 0xC27C0E, dark: 0xE2C08D))
        case .deleted, .conflicted: Color(nsColor: LanePalette.dynamicColor(light: 0xD4373A, dark: 0xFF7B72))
        case .renamed, .copied: Color(nsColor: LanePalette.dynamicColor(light: 0x2F7BD9, dark: 0x73B7FF))
        }
    }
}

enum DiffColors {
    static let added = Color(nsColor: LanePalette.dynamicColor(light: 0x1A7F37, dark: 0x56D364))
    static let deleted = Color(nsColor: LanePalette.dynamicColor(light: 0xCF222E, dark: 0xFF7B72))
}

// MARK: - Fechas

enum DateText {
    private static let relativeFormatter: RelativeDateTimeFormatter = {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .full
        return formatter
    }()

    private static let absoluteFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .long
        formatter.timeStyle = .short
        return formatter
    }()

    /// "hace 3 minutos"
    static func relative(_ date: Date, now: Date = .now) -> String {
        if now.timeIntervalSince(date) < 45 { return "recién" }
        return relativeFormatter.localizedString(for: date, relativeTo: now)
    }

    /// "30 de noviembre de 2026, 9:19"
    static func absolute(_ date: Date) -> String { absoluteFormatter.string(from: date) }

    /// Versión corta para la columna de la derecha: "3 min", "2 h", "5 d", "3 sem", "4 m", "2 a".
    static func short(_ date: Date, now: Date = .now) -> String {
        let seconds = max(0, now.timeIntervalSince(date))
        let minutes = Int(seconds / 60)
        let hours = minutes / 60
        let days = hours / 24
        switch seconds {
        case ..<60: return "ahora"
        case ..<3600: return "\(minutes) min"
        case ..<86_400: return "\(hours) h"
        case ..<(86_400 * 7): return "\(days) d"
        case ..<(86_400 * 30): return "\(days / 7) sem"
        case ..<(86_400 * 365): return "\(days / 30) m"
        default: return "\(days / 365) a"
        }
    }
}

// MARK: - Íconos de archivos

enum FileIcons {
    private static var cache: [String: NSImage] = [:]

    /// El ícono del sistema para el tipo de archivo (el mismo que muestra el Finder).
    static func icon(for path: String) -> NSImage {
        let ext = (path as NSString).pathExtension.lowercased()
        if let cached = cache[ext] { return cached }
        let type = UTType(filenameExtension: ext) ?? .plainText
        let image = NSWorkspace.shared.icon(for: type)
        cache[ext] = image
        return image
    }
}

// MARK: - Repos recientes

enum RecentRepos {
    static func decode(_ raw: String) -> [String] {
        raw.split(separator: "\n").map(String.init)
    }

    static var all: [String] {
        decode(UserDefaults.standard.string(forKey: Prefs.recentRepos) ?? "")
    }

    static func add(_ path: String) {
        var list = all.filter { $0 != path }
        list.insert(path, at: 0)
        UserDefaults.standard.set(list.prefix(12).joined(separator: "\n"), forKey: Prefs.recentRepos)
        UserDefaults.standard.set(path, forKey: Prefs.lastRepo)
    }

    static func remove(_ path: String) {
        let list = all.filter { $0 != path }
        UserDefaults.standard.set(list.joined(separator: "\n"), forKey: Prefs.recentRepos)
    }

    /// La primera ventana que se abre retoma el último repo (por si macOS no restauró ventanas).
    private static var initialRepoTaken = false
    static func takeInitialRepo() -> String? {
        guard !initialRepoTaken else { return nil }
        initialRepoTaken = true
        // Sin chequear si existe: en el Escritorio, mirar la carpeta antes de que macOS
        // dé permiso falla, y así ni llegaría a preguntar. Si no existe, git avisa.
        guard let path = UserDefaults.standard.string(forKey: Prefs.lastRepo), !path.isEmpty else { return nil }
        return path
    }

    /// Repo elegido con ⌘O cuando no había ninguna ventana abierta.
    static var pendingForNewWindow: String?
}

@MainActor
func chooseRepositoryFolder() -> URL? {
    let panel = NSOpenPanel()
    panel.canChooseDirectories = true
    panel.canChooseFiles = false
    panel.allowsMultipleSelection = false
    panel.prompt = "Abrir"
    panel.message = "Elegí la carpeta de un repositorio git"
    return panel.runModal() == .OK ? panel.url : nil
}

// MARK: - Portapapeles

enum Clipboard {
    static func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}
