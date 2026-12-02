import Foundation

/// Error de un comando git: guarda el stderr para mostrarlo tal cual.
public struct GitError: LocalizedError, Sendable {
    public let arguments: [String]
    public let exitCode: Int32
    public let stderr: String

    public var errorDescription: String? {
        let message = stderr
            .split(separator: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !$0.hasPrefix("hint:") }
            .joined(separator: "\n")
        if let friendly = Self.explain(message) {
            return friendly
        }
        if message.isEmpty {
            return "git \(arguments.first ?? "") terminó con código \(exitCode)"
        }
        return message
    }

    /// Los errores más comunes de pull/push, dichos en criollo.
    static func explain(_ message: String) -> String? {
        let lower = message.lowercased()
        if lower.contains("divergent branches") || lower.contains("not possible to fast-forward") {
            return "Tu rama y la del remoto tienen commits distintos. Para traer los cambios hay que elegir merge o rebase: hacelo desde la terminal (git pull --rebase o git pull --no-rebase) o configurá pull.rebase."
        }
        if lower.contains("would be overwritten by merge") || lower.contains("would be overwritten by checkout") {
            return "El pull pisaría cambios tuyos sin confirmar. Hacé commit o stash de esos archivos y volvé a intentar.\n\n" + message
        }
        if lower.contains("[rejected]") || lower.contains("non-fast-forward") || lower.contains("fetch first") {
            return "El remoto tiene commits que vos no tenés, así que rechazó el push. Hacé pull primero y después push."
        }
        if lower.contains("permission denied (publickey)") || lower.contains("could not read from remote repository") {
            return "No se pudo entrar al remoto: revisá que tu clave SSH esté cargada (ssh-add) o que tengas acceso al repo.\n\n" + message
        }
        if lower.contains("could not resolve host") || lower.contains("network is unreachable") || lower.contains("operation timed out") {
            return "No hay conexión con el remoto. Revisá la red o la VPN.\n\n" + message
        }
        if lower.contains("there is no tracking information") {
            return "La rama no tiene una rama remota asociada (upstream). Publicala con push primero."
        }
        if lower.contains("you have unstaged changes") || lower.contains("cannot pull with rebase") {
            return "Para hacer pull con rebase no puede haber cambios sin confirmar. Hacé commit o stash y volvé a intentar."
        }
        return nil
    }
}

/// Corre el binario de git fuera del hilo principal.
public enum GitRunner {
    /// El git de Homebrew si está, si no el de las Command Line Tools.
    public static let gitURL: URL = {
        for path in ["/opt/homebrew/bin/git", "/usr/local/bin/git", "/usr/bin/git"]
        where FileManager.default.isExecutableFile(atPath: path) {
            return URL(fileURLWithPath: path)
        }
        return URL(fileURLWithPath: "/usr/bin/git")
    }()

    /// Las apps abiertas desde el Finder no heredan el PATH de la terminal.
    /// Para leer alcanza con esto; los hooks de pull/push usan `loginShellPath()`.
    static let baseEnvironment: [String: String] = {
        var env = ProcessInfo.processInfo.environment
        let current = (env["PATH"] ?? "").split(separator: ":").map(String.init)
        let extra = ["/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin", "/usr/sbin", "/sbin"]
        env["PATH"] = (current + extra.filter { !current.contains($0) }).joined(separator: ":")
        // Nunca pedir nada por terminal: no hay terminal.
        env["GIT_TERMINAL_PROMPT"] = "0"
        env["GCM_INTERACTIVE"] = "never"
        env["GIT_MERGE_AUTOEDIT"] = "no"
        env["GIT_PAGER"] = "cat"
        // Como VS Code: leer sin tomar el lock del index, así no pisamos a otra herramienta.
        env["GIT_OPTIONAL_LOCKS"] = "0"
        return env
    }()

    /// Corre `git <arguments>` en `directory` y devuelve el stdout.
    /// - Parameters:
    ///   - acceptedExitCodes: códigos que no son error (`git diff --no-index` sale con 1 si hay diferencias).
    ///   - timeout: mata el proceso si tarda más (para operaciones de red).
    public static func run(
        _ arguments: [String],
        in directory: URL,
        environment: [String: String] = [:],
        timeout: TimeInterval? = nil,
        acceptedExitCodes: Set<Int32> = [0]
    ) async throws -> Data {
        var env = baseEnvironment
        env.merge(environment) { _, new in new }
        let finalEnv = env
        let args = ["-c", "core.quotepath=off", "-c", "color.ui=never"] + arguments

        return try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let process = Process()
                process.executableURL = gitURL
                process.arguments = args
                process.currentDirectoryURL = directory
                process.environment = finalEnv
                let out = Pipe()
                let err = Pipe()
                process.standardOutput = out
                process.standardError = err
                process.standardInput = FileHandle.nullDevice

                do {
                    try process.run()
                } catch {
                    continuation.resume(throwing: error)
                    return
                }

                var timeoutItem: DispatchWorkItem?
                if let timeout {
                    let item = DispatchWorkItem { if process.isRunning { process.terminate() } }
                    timeoutItem = item
                    DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: item)
                }

                // stdout y stderr en paralelo para que ninguno llene su buffer y trabe al otro.
                let errBox = DataBox()
                let group = DispatchGroup()
                group.enter()
                DispatchQueue.global(qos: .userInitiated).async {
                    errBox.data = err.fileHandleForReading.readDataToEndOfFile()
                    group.leave()
                }
                let outData = out.fileHandleForReading.readDataToEndOfFile()
                group.wait()
                process.waitUntilExit()
                timeoutItem?.cancel()

                let status = process.terminationStatus
                if process.terminationReason == .uncaughtSignal, timeout != nil {
                    continuation.resume(throwing: GitError(
                        arguments: arguments, exitCode: status,
                        stderr: "git \(arguments.first ?? "") tardó demasiado y se canceló."))
                } else if acceptedExitCodes.contains(status) {
                    continuation.resume(returning: outData)
                } else {
                    continuation.resume(throwing: GitError(
                        arguments: arguments, exitCode: status,
                        stderr: String(decoding: errBox.data, as: UTF8.self)))
                }
            }
        }
    }

    /// Igual que `run` pero devuelve texto.
    public static func string(
        _ arguments: [String],
        in directory: URL,
        acceptedExitCodes: Set<Int32> = [0]
    ) async throws -> String {
        let data = try await run(arguments, in: directory, acceptedExitCodes: acceptedExitCodes)
        return String(decoding: data, as: UTF8.self)
    }

    /// El PATH de la shell de login (node, npm, etc.), para que los hooks de husky
    /// encuentren sus herramientas en un pull o un push. Se calcula una vez.
    public static func loginShellPath() async -> String? {
        await LoginShell.shared.path()
    }
}

private final class DataBox: @unchecked Sendable {
    var data = Data()
}

private actor LoginShell {
    static let shared = LoginShell()
    private var cached: String??

    func path() async -> String? {
        if let cached { return cached }
        let result = await Self.resolve()
        cached = .some(result)
        return result
    }

    private static func resolve() async -> String? {
        await withCheckedContinuation { continuation in
            DispatchQueue.global().async {
                let shell = ProcessInfo.processInfo.environment["SHELL"] ?? "/bin/zsh"
                let process = Process()
                process.executableURL = URL(fileURLWithPath: shell)
                process.arguments = ["-ilc", "printf '__PATH__%s__END__' \"$PATH\""]
                let out = Pipe()
                process.standardOutput = out
                process.standardError = FileHandle.nullDevice
                process.standardInput = FileHandle.nullDevice
                do { try process.run() } catch {
                    continuation.resume(returning: nil)
                    return
                }
                let killer = DispatchWorkItem { if process.isRunning { process.terminate() } }
                DispatchQueue.global().asyncAfter(deadline: .now() + 5, execute: killer)
                let data = out.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()
                killer.cancel()
                let text = String(decoding: data, as: UTF8.self)
                guard let start = text.range(of: "__PATH__"),
                      let end = text.range(of: "__END__", range: start.upperBound..<text.endIndex)
                else {
                    continuation.resume(returning: nil)
                    return
                }
                let path = String(text[start.upperBound..<end.lowerBound])
                continuation.resume(returning: path.isEmpty ? nil : path)
            }
        }
    }
}
