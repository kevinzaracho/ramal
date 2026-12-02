import Foundation

/// Un carril del grafo: una línea vertical que "espera" a un commit más abajo.
public struct GraphLane: Hashable, Sendable {
    /// Hash del commit al que llega esta línea.
    public let target: String
    /// Índice en la paleta de colores.
    public let color: Int
    /// Línea punteada (sale de los cambios sin confirmar).
    public let dashed: Bool

    public init(target: String, color: Int, dashed: Bool = false) {
        self.target = target
        self.color = color
        self.dashed = dashed
    }
}

/// Todo lo necesario para dibujar una fila del grafo.
///
/// Cada fila tiene carriles que entran por arriba (`input`) y que salen por abajo (`output`).
/// El nodo está en `column`. Los carriles que llegan al commit se juntan en el nodo, el primer
/// padre sigue en la misma columna y los demás padres (merges) abren carriles nuevos a la derecha.
/// Los carriles que no tocan al commit siguen derecho o se corren a la izquierda si se liberó
/// lugar. Es el mismo esquema de "swimlanes" que usa el grafo de VS Code.
public struct GraphRow: Hashable, Sendable {
    public let column: Int
    public let color: Int
    public let input: [GraphLane]
    public let output: [GraphLane]
    /// Para cada carril de `input`: índice de `output` al que sigue, o `nil` si termina en el nodo.
    public let inputDestinations: [Int?]
    /// Índices de `output` de los padres que no son el primero (líneas de merge).
    public let mergeLanes: [Int]
    /// Hay una línea que baja desde el nodo (el commit tiene padres).
    public let hasParentLine: Bool

    /// Cantidad de columnas que ocupa la fila.
    public var width: Int { max(input.count, output.count, column + 1) }
}

public enum GraphLayout {
    /// Calcula las filas del grafo para commits en orden topológico (hijos antes que padres).
    /// - Parameters:
    ///   - colorCount: cuántos colores tiene la paleta.
    ///   - dashedFrom: commits cuyas líneas hacia sus padres van punteadas.
    public static func compute(
        _ commits: [Commit],
        colorCount: Int,
        dashedFrom: Set<String> = []
    ) -> [GraphRow] {
        var rows: [GraphRow] = []
        rows.reserveCapacity(commits.count)
        var lanes: [GraphLane] = []
        var palette = ColorPicker(count: max(colorCount, 1))

        for commit in commits {
            let input = lanes
            let inputIndex = input.firstIndex { $0.target == commit.id }
            let dashed = dashedFrom.contains(commit.id)

            var output: [GraphLane] = []
            output.reserveCapacity(input.count + commit.parents.count)
            var destinations: [Int?] = []
            destinations.reserveCapacity(input.count)
            var firstParentPlaced = false

            for lane in input {
                if lane.target == commit.id {
                    // El primer carril que llega al commit sigue con el primer padre;
                    // los demás terminan en el nodo.
                    if !firstParentPlaced, let parent = commit.parents.first {
                        output.append(GraphLane(target: parent, color: lane.color, dashed: dashed))
                        firstParentPlaced = true
                    }
                    destinations.append(nil)
                } else {
                    destinations.append(output.count)
                    output.append(lane)
                }
            }

            let column = inputIndex ?? input.count
            let nodeColor: Int
            if let inputIndex {
                nodeColor = input[inputIndex].color
            } else {
                nodeColor = palette.next(avoiding: output)
            }

            var mergeLanes: [Int] = []
            for (index, parent) in commit.parents.enumerated() {
                if index == 0 {
                    if firstParentPlaced { continue }
                    // Punta de rama: su primer padre abre carril en la columna del nodo.
                    output.append(GraphLane(target: parent, color: nodeColor, dashed: dashed))
                    firstParentPlaced = true
                    continue
                }
                let color = palette.next(avoiding: output)
                mergeLanes.append(output.count)
                output.append(GraphLane(target: parent, color: color, dashed: dashed))
            }
            rows.append(GraphRow(
                column: column,
                color: nodeColor,
                input: input,
                output: output,
                inputDestinations: destinations,
                mergeLanes: mergeLanes,
                hasParentLine: !commit.parents.isEmpty
            ))
            lanes = output
        }
        return rows
    }
}

/// Reparte colores rotando y evitando los que ya están en uso en la fila.
private struct ColorPicker {
    let count: Int
    var cursor = 0

    init(count: Int) { self.count = count }

    mutating func next(avoiding lanes: [GraphLane]) -> Int {
        let used = Set(lanes.map(\.color))
        for offset in 0..<count {
            let candidate = (cursor + offset) % count
            if !used.contains(candidate) {
                cursor = (candidate + 1) % count
                return candidate
            }
        }
        let fallback = cursor
        cursor = (cursor + 1) % count
        return fallback
    }
}
