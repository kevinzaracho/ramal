import SwiftUI
import SimpleGitCore

struct SettingsView: View {
    @AppStorage(Prefs.order) private var order = LogOrder.topological.rawValue
    @AppStorage(Prefs.density) private var density = RowDensity.compact.rawValue
    @AppStorage(Prefs.showDates) private var showDates = true
    @AppStorage(Prefs.showAuthors) private var showAuthors = true
    @AppStorage(Prefs.hoverCards) private var hoverCards = true
    @AppStorage(Prefs.pageSize) private var pageSize = 400
    @AppStorage(Prefs.alwaysOnTop) private var alwaysOnTop = false
    @AppStorage(Prefs.allSpaces) private var allSpaces = false
    @AppStorage(Prefs.translucent) private var translucent = true
    @AppStorage(Prefs.autoFetch) private var autoFetch = 0

    var body: some View {
        Form {
            Section("Grafo") {
                Picker("Orden", selection: $order) {
                    Text("Por rama (como VS Code)").tag(LogOrder.topological.rawValue)
                    Text("Por fecha").tag(LogOrder.date.rawValue)
                }
                Picker("Filas", selection: $density) {
                    ForEach(RowDensity.allCases) { Text($0.title).tag($0.rawValue) }
                }
                .pickerStyle(.segmented)
                Toggle("Mostrar quién hizo cada commit", isOn: $showAuthors)
                Toggle("Mostrar hace cuánto es cada commit", isOn: $showDates)
                    .disabled(density == RowDensity.comfortable.rawValue)
                Toggle("Tarjeta con el detalle al pasar el mouse", isOn: $hoverCards)
                Picker("Commits que se cargan de a", selection: $pageSize) {
                    ForEach([200, 400, 800, 1500], id: \.self) { Text("\($0)").tag($0) }
                }
            }

            Section("Ventana") {
                Toggle("Siempre encima de las demás ventanas", isOn: $alwaysOnTop)
                Toggle("Visible en todos los escritorios", isOn: $allSpaces)
                Toggle("Fondo translúcido", isOn: $translucent)
            }

            Section {
                Picker("Fetch automático", selection: $autoFetch) {
                    Text("Nunca").tag(0)
                    Text("Cada 5 minutos").tag(5)
                    Text("Cada 15 minutos").tag(15)
                    Text("Cada 30 minutos").tag(30)
                }
            } header: {
                Text("Remoto")
            } footer: {
                Text("El grafo se actualiza solo cuando cambia algo en el repo. El fetch automático además trae lo nuevo del remoto.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(width: 460)
        .fixedSize(horizontal: false, vertical: true)
    }
}
