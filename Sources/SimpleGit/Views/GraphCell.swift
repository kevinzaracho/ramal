import SwiftUI
import SimpleGitCore

/// Qué dibujar en la columna del grafo de una fila.
enum GraphCellContent {
    enum Node { case normal, merge, head, working }
    /// Una fila de commit con su nodo.
    case node(GraphRow, Node)
    /// Una fila intermedia (archivos de un commit abierto): solo las líneas que pasan.
    case passThrough([GraphLane])
    /// Resultados de búsqueda: un punto suelto, sin líneas.
    case dot(color: Int, Node)

    var laneCount: Int {
        switch self {
        case .node(let row, _): row.width
        case .passThrough(let lanes): lanes.count
        case .dot: 1
        }
    }
}

enum GraphMetrics {
    static let laneWidth: CGFloat = 13
    static let leading: CGFloat = 10
    static let maxLanes = 16
    static let lineWidth: CGFloat = 1.6
    static let nodeRadius: CGFloat = 4

    static func width(lanes: Int) -> CGFloat {
        leading + laneWidth * CGFloat(min(max(lanes, 1), maxLanes))
    }
}

struct GraphCell: View {
    let content: GraphCellContent

    var body: some View {
        Canvas(opaque: false, rendersAsynchronously: false) { context, size in
            draw(in: &context, size: size)
        }
        .frame(width: GraphMetrics.width(lanes: content.laneCount))
        .accessibilityHidden(true)
    }

    private func x(_ lane: Int) -> CGFloat {
        GraphMetrics.leading + GraphMetrics.laneWidth * (CGFloat(lane) + 0.5)
    }

    private func style(dashed: Bool) -> StrokeStyle {
        StrokeStyle(lineWidth: GraphMetrics.lineWidth, lineCap: .round, lineJoin: .round,
                    dash: dashed ? [2.6, 3.2] : [])
    }

    private func stroke(_ path: Path, color: Int, dashed: Bool, in context: inout GraphicsContext) {
        let shading: GraphicsContext.Shading = .color(LanePalette.color(color))
        context.stroke(path, with: shading, style: style(dashed: dashed))
    }

    private func draw(in context: inout GraphicsContext, size: CGSize) {
        let height = size.height
        let mid = height / 2

        switch content {
        case .passThrough(let lanes):
            for (index, lane) in lanes.enumerated() where index < GraphMetrics.maxLanes {
                var path = Path()
                path.move(to: CGPoint(x: x(index), y: 0))
                path.addLine(to: CGPoint(x: x(index), y: height))
                stroke(path, color: lane.color, dashed: lane.dashed, in: &context)
            }

        case .dot(let color, let node):
            drawNode(node, at: CGPoint(x: x(0), y: mid), color: color, in: &context)

        case .node(let row, let node):
            let column = row.column
            let nodeX = x(column)
            // Radio de las curvas: redondea las esquinas sin pasarse de la mitad de la fila.
            let bigRadius = min(GraphMetrics.laneWidth, mid)
            let smallRadius = min(GraphMetrics.laneWidth / 2, mid / 2)

            // 1. Carriles que entran por arriba.
            for (index, lane) in row.input.enumerated() {
                let fromX = x(index)
                if let destination = row.inputDestinations[index] {
                    var path = Path()
                    path.move(to: CGPoint(x: fromX, y: 0))
                    if destination == index {
                        path.addLine(to: CGPoint(x: fromX, y: height))
                    } else {
                        // Se corre a la izquierda: baja, dobla, cruza y vuelve a bajar.
                        let toX = x(destination)
                        path.addArc(tangent1End: CGPoint(x: fromX, y: mid),
                                    tangent2End: CGPoint(x: toX, y: mid), radius: smallRadius)
                        path.addArc(tangent1End: CGPoint(x: toX, y: mid),
                                    tangent2End: CGPoint(x: toX, y: height), radius: smallRadius)
                        path.addLine(to: CGPoint(x: toX, y: height))
                    }
                    stroke(path, color: lane.color, dashed: lane.dashed, in: &context)
                } else {
                    // Termina en el nodo.
                    var path = Path()
                    path.move(to: CGPoint(x: fromX, y: 0))
                    if index == column {
                        path.addLine(to: CGPoint(x: nodeX, y: mid))
                    } else {
                        path.addArc(tangent1End: CGPoint(x: fromX, y: mid),
                                    tangent2End: CGPoint(x: nodeX, y: mid), radius: bigRadius)
                        path.addLine(to: CGPoint(x: nodeX, y: mid))
                    }
                    stroke(path, color: lane.color, dashed: lane.dashed, in: &context)
                }
            }

            // 2. Línea al primer padre.
            if row.hasParentLine, column < row.output.count {
                let lane = row.output[column]
                var path = Path()
                path.move(to: CGPoint(x: nodeX, y: mid))
                path.addLine(to: CGPoint(x: nodeX, y: height))
                stroke(path, color: lane.color, dashed: lane.dashed, in: &context)
            }

            // 3. Líneas a los otros padres (merge).
            for laneIndex in row.mergeLanes where laneIndex < row.output.count {
                let lane = row.output[laneIndex]
                let toX = x(laneIndex)
                var path = Path()
                path.move(to: CGPoint(x: nodeX, y: mid))
                path.addArc(tangent1End: CGPoint(x: toX, y: mid),
                            tangent2End: CGPoint(x: toX, y: height), radius: bigRadius)
                path.addLine(to: CGPoint(x: toX, y: height))
                stroke(path, color: lane.color, dashed: lane.dashed, in: &context)
            }

            // 4. El nodo, encima de todo.
            drawNode(node, at: CGPoint(x: nodeX, y: mid), color: row.color, in: &context)
        }
    }

    private func drawNode(_ node: GraphCellContent.Node, at center: CGPoint, color: Int,
                          in context: inout GraphicsContext) {
        let tint = LanePalette.color(color)
        func circle(_ radius: CGFloat) -> Path {
            Path(ellipseIn: CGRect(x: center.x - radius, y: center.y - radius,
                                   width: radius * 2, height: radius * 2))
        }
        func clear(_ radius: CGFloat) {
            var copy = context
            copy.blendMode = .clear
            copy.fill(circle(radius), with: .color(.black))
        }

        switch node {
        case .normal:
            context.fill(circle(GraphMetrics.nodeRadius), with: .color(tint))
        case .merge:
            clear(5.2)
            context.stroke(circle(4.4), with: .color(tint), lineWidth: 1.6)
            context.fill(circle(1.9), with: .color(tint))
        case .head:
            // El commit actual: anillo grueso con el centro vacío, como en VS Code.
            clear(6.6)
            context.stroke(circle(5.2), with: .color(tint), lineWidth: 2.6)
            context.fill(circle(1.6), with: .color(tint))
        case .working:
            clear(5.4)
            context.stroke(circle(4.4), with: .color(tint),
                           style: StrokeStyle(lineWidth: 1.5, dash: [2.2, 1.8]))
        }
    }
}
