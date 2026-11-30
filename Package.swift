// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "SimpleGit",
    platforms: [.macOS("26.0")],
    products: [
        .executable(name: "SimpleGit", targets: ["SimpleGit"]),
    ],
    targets: [
        // Git, parsing y layout del grafo: sin UI, testeable.
        .target(name: "SimpleGitCore"),
        // La app (SwiftUI + AppKit). Todo en el MainActor salvo lo que se marque.
        .executableTarget(
            name: "SimpleGit",
            dependencies: ["SimpleGitCore"],
            swiftSettings: [.defaultIsolation(MainActor.self)]
        ),
        .testTarget(name: "SimpleGitCoreTests", dependencies: ["SimpleGitCore"]),
    ]
)
