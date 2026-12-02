// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Ramal",
    platforms: [.macOS("26.0")],
    products: [
        .executable(name: "Ramal", targets: ["Ramal"]),
    ],
    targets: [
        // Git, parsing y layout del grafo: sin UI, testeable.
        .target(name: "RamalCore"),
        // La app (SwiftUI + AppKit). Todo en el MainActor salvo lo que se marque.
        .executableTarget(
            name: "Ramal",
            dependencies: ["RamalCore"],
            swiftSettings: [.defaultIsolation(MainActor.self)]
        ),
        .testTarget(name: "RamalCoreTests", dependencies: ["RamalCore"]),
    ]
)
