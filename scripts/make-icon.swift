// Dibuja el ícono de la app (1024×1024) con la plantilla de íconos de macOS.
// Uso: swift scripts/make-icon.swift salida.png
import AppKit
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

let size: CGFloat = 1024
let output = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "icon.png"

let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
let ctx = CGContext(data: nil, width: Int(size), height: Int(size), bitsPerComponent: 8, bytesPerRow: 0,
                    space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!

func rgb(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
}

// Coordenadas con el origen arriba a la izquierda, como en un diseño.
ctx.translateBy(x: 0, y: size)
ctx.scaleBy(x: 1, y: -1)

// Plantilla de macOS: un "squircle" de 824 px centrado, con sombra suave.
let tile = CGRect(x: 100, y: 100, width: 824, height: 824)
let tilePath = CGPath(roundedRect: tile, cornerWidth: 186, cornerHeight: 186, transform: nil)

ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: 12), blur: 28, color: rgb(0x000000, 0.35))
ctx.addPath(tilePath)
ctx.setFillColor(rgb(0x1A1830))
ctx.fillPath()
ctx.restoreGState()

ctx.saveGState()
ctx.addPath(tilePath)
ctx.clip()

// Fondo: violeta profundo a azul noche.
let background = CGGradient(colorsSpace: colorSpace,
                            colors: [rgb(0x463384), rgb(0x24204A), rgb(0x121426)] as CFArray,
                            locations: [0, 0.55, 1])!
ctx.drawLinearGradient(background, start: CGPoint(x: 220, y: 100), end: CGPoint(x: 800, y: 924), options: [])

// Brillo arriba.
let shine = CGGradient(colorsSpace: colorSpace,
                       colors: [rgb(0xFFFFFF, 0.16), rgb(0xFFFFFF, 0)] as CFArray,
                       locations: [0, 1])!
ctx.drawLinearGradient(shine, start: CGPoint(x: 512, y: 100), end: CGPoint(x: 512, y: 470), options: [])

// Grafo: carril principal (rosa) y una rama (turquesa) que sale y vuelve.
let mainX: CGFloat = 404
let branchX: CGFloat = 640
let top: CGFloat = 292
let middle: CGFloat = 516
let bottom: CGFloat = 742
let radius: CGFloat = 92
let lineWidth: CGFloat = 46

let pink = rgb(0xF0609E)
let teal = rgb(0x3DD2CC)
let orange = rgb(0xF7A541)

// Halo del nodo de HEAD, debajo de todo.
let halo = CGGradient(colorsSpace: colorSpace,
                      colors: [rgb(0xF0609E, 0.45), rgb(0xF0609E, 0)] as CFArray,
                      locations: [0, 1])!
ctx.drawRadialGradient(halo, startCenter: CGPoint(x: mainX, y: top), startRadius: 40,
                       endCenter: CGPoint(x: mainX, y: top), endRadius: 150, options: [])

ctx.setLineCap(.round)
ctx.setLineJoin(.round)
ctx.setLineWidth(lineWidth)

// Rama turquesa: sale del nodo de abajo, sube y vuelve con un merge arriba.
let branch = CGMutablePath()
branch.move(to: CGPoint(x: mainX, y: bottom))
branch.addArc(tangent1End: CGPoint(x: branchX, y: bottom), tangent2End: CGPoint(x: branchX, y: middle), radius: radius)
branch.addArc(tangent1End: CGPoint(x: branchX, y: top), tangent2End: CGPoint(x: mainX, y: top), radius: radius)
branch.addLine(to: CGPoint(x: mainX, y: top))
ctx.addPath(branch)
ctx.setStrokeColor(teal)
ctx.strokePath()

// Carril naranja corto que entra por arriba a la derecha.
let side = CGMutablePath()
side.move(to: CGPoint(x: branchX + 150, y: 40))
side.addLine(to: CGPoint(x: branchX + 150, y: middle - radius))
side.addArc(tangent1End: CGPoint(x: branchX + 150, y: middle), tangent2End: CGPoint(x: branchX, y: middle), radius: radius * 0.8)
side.addLine(to: CGPoint(x: branchX, y: middle))
ctx.addPath(side)
ctx.setStrokeColor(orange)
ctx.strokePath()

// Carril principal.
ctx.setStrokeColor(pink)
ctx.move(to: CGPoint(x: mainX, y: 60))
ctx.addLine(to: CGPoint(x: mainX, y: 980))
ctx.strokePath()

func node(_ center: CGPoint, _ color: CGColor, radius: CGFloat, ring: CGFloat) {
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: 6), blur: 14, color: rgb(0x000000, 0.35))
    ctx.setFillColor(color)
    ctx.fillEllipse(in: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
    ctx.restoreGState()
    let inner = radius - ring
    ctx.setFillColor(rgb(0xFFFFFF))
    ctx.fillEllipse(in: CGRect(x: center.x - inner, y: center.y - inner, width: inner * 2, height: inner * 2))
}

node(CGPoint(x: mainX, y: middle), pink, radius: 50, ring: 18)
node(CGPoint(x: mainX, y: bottom), pink, radius: 50, ring: 18)
node(CGPoint(x: branchX, y: middle), teal, radius: 50, ring: 18)
// HEAD: el nodo de arriba, más grande (el halo se dibuja antes que las líneas).
node(CGPoint(x: mainX, y: top), pink, radius: 66, ring: 24)

ctx.restoreGState()

// Borde fino para que se despegue en fondos oscuros.
ctx.addPath(tilePath)
ctx.setStrokeColor(rgb(0xFFFFFF, 0.10))
ctx.setLineWidth(3)
ctx.strokePath()

let image = ctx.makeImage()!
let url = URL(fileURLWithPath: output)
let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
CGImageDestinationAddImage(destination, image, nil)
CGImageDestinationFinalize(destination)
print("Ícono: \(output)")
