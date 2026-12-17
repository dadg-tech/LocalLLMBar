import Darwin
import Foundation

public enum LLMEngine: String, Sendable {
    case ollama = "Ollama"
    case mlx = "MLX"
    case llama = "llama.cpp"
    case lmStudio = "LM Studio"
}

struct LLMCommand: Sendable {
    enum Role { case worker, server, ollamaRunner, ollamaServer }
    let engine: LLMEngine
    let tool: String
    let role: Role
    let model: String?
    let port: Int?
    let host: String?

    var matchesOllamaListing: Bool {
        role == .ollamaServer && port == 11434
            && ["127.0.0.1", "localhost", "0.0.0.0", "::", "::1"].contains(host ?? "")
    }

    init?(_ argv: [String], environment: [String: String] = [:]) {
        guard let first = argv.first else { return nil }
        var tool = Self.basename(first)
        var arguments = Array(argv.dropFirst())
        if tool.range(of: #"^python(w|[0-9.]+)?$"#, options: .regularExpression) != nil {
            while let flag = arguments.first, ["-u", "-B", "-I", "-s", "-S", "-E", "-O"].contains(flag) {
                arguments.removeFirst()
            }
            if arguments.first == "-m" { arguments.removeFirst() }
            guard let entry = arguments.first else { return nil }
            tool = Self.basename(entry)
            arguments.removeFirst()
            guard Self.isMLX(tool) else { return nil }
        }
        self.tool = tool

        let options: [String]
        let defaultPort: Int?
        switch tool {
        case "ollama":
            switch arguments.first {
            case "serve": role = .ollamaServer
            case "runner": role = .ollamaRunner
            default: return nil
            }
            engine = .ollama
            options = ["--model"]
            defaultPort = role == .ollamaServer ? 11434 : nil
        case "ollama_llama_server", "ollama-runner":
            engine = .ollama
            role = .ollamaRunner
            options = ["--model"]
            defaultPort = nil
        case "llama-server", "llama-cli", "llama-mtmd-cli":
            engine = .llama
            role = tool == "llama-server" ? .server : .worker
            options = ["--alias", "--model", "-m", "--hf-repo", "-hf"]
            defaultPort = role == .server ? 8080 : nil
        case "llmster":
            engine = .lmStudio
            role = .server
            options = ["--alias", "--model", "-m", "--hf-repo"]
            defaultPort = nil
        case "lms" where arguments.starts(with: ["daemon", "up"]) || arguments.starts(with: ["server", "start"]):
            engine = .lmStudio
            role = .server
            options = ["--model"]
            defaultPort = nil
        case _ where Self.isMLX(tool):
            engine = .mlx
            let serverSubcommand = ["mlx_lm", "mlx-lm"].contains(tool) && arguments.first == "server"
            role = serverSubcommand || tool.range(of: #"(^|[._-])server$"#, options: .regularExpression) != nil
                ? .server : .worker
            options = ["--model", "-m"]
            defaultPort = role == .server ? 8080 : nil
        default:
            return nil
        }
        let model = options.lazy.compactMap { Self.option([$0], in: arguments) }.first
        self.model = model.map { $0.lowercased().hasSuffix(".gguf") ? Self.basename($0) : $0 }
        let portFlags = engine == .mlx || tool == "llama-server" ? ["--port", "-p"] : ["--port"]
        let portOption = Self.option(portFlags, in: arguments)
        if role == .ollamaServer {
            let address = (Self.option(["--host"], in: arguments) ?? environment["OLLAMA_HOST"] ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let components = Self.ollamaAddress(address)
            host = components?.host?.trimmingCharacters(in: CharacterSet(charactersIn: "[]")).lowercased()
            if let portOption {
                port = Self.validPort(portOption)
            } else if let components {
                port = components.port.map { Self.validPort(String($0)) }
                    ?? (address.hasPrefix("http://") ? 80 : address.hasPrefix("https://") ? 443 : defaultPort)
            } else {
                port = nil
            }
        } else {
            host = nil
            let configuredPort = portOption ?? (tool == "llama-server" ? environment["LLAMA_ARG_PORT"] : nil)
            port = configuredPort.map(Self.validPort) ?? defaultPort
        }
    }

    private static func validPort(_ value: String) -> Int? {
        Int(value).flatMap { (1...65535).contains($0) ? $0 : nil }
    }

    private static func ollamaAddress(_ address: String) -> URLComponents? {
        if address.contains("://") { return URLComponents(string: address) }
        if address.isEmpty || address.hasPrefix(":") && address.filter({ $0 == ":" }).count == 1 {
            return URLComponents(string: "http://127.0.0.1" + address)
        }
        var ipv6 = in6_addr()
        let authority = inet_pton(AF_INET6, address, &ipv6) == 1 ? "[\(address)]" : address
        return URLComponents(string: "http://" + authority)
    }

    private static func basename(_ path: String) -> String {
        (path as NSString).lastPathComponent
    }

    private static func isMLX(_ name: String) -> Bool {
        if name == "mlx.server" { return true }
        return ["mlx_lm", "mlx_vlm", "mlx_whisper", "mlx-lm", "mlx-vlm", "mlx-whisper"].contains { family in
            name == family || name.hasPrefix(family + ".") || name.hasPrefix(family + "-")
        }
    }

    private static func option(_ names: [String], in argv: [String]) -> String? {
        var result: String?
        for (index, arg) in argv.enumerated() {
            if arg == "--" { break }
            let pieces = arg.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            guard let key = pieces.first, names.contains(String(key)) else { continue }
            if pieces.count == 2 {
                if !pieces[1].isEmpty { result = String(pieces[1]) }
            } else if index + 1 < argv.count, !argv[index + 1].hasPrefix("-"), !argv[index + 1].isEmpty {
                result = argv[index + 1]
            }
        }
        return result
    }

    // ps flattens arguments into display text and cannot authorize process actions.
    static func displayArguments(_ command: String) -> [String] {
        var args: [String] = []
        var word = ""
        var quote: Character?
        for character in command {
            if let active = quote {
                if character == active { quote = nil } else { word.append(character) }
            } else if character.isWhitespace {
                if !word.isEmpty {
                    args.append(word)
                    word = ""
                }
            } else if (character == "'" || character == "\"") && word.isEmpty {
                quote = character
            } else {
                word.append(character)
            }
        }
        if !word.isEmpty { args.append(word) }
        return args
    }
}

struct DetectedProcess {
    let row: ProcessRow
    let command: LLMCommand
    let identity: ProcessIdentity?
    let hasExactArguments: Bool
    let environmentComplete: Bool

    init?(row: ProcessRow, arguments: ProcessArguments?, identity: ProcessIdentity?) {
        let argv = arguments?.argv ?? LLMCommand.displayArguments(row.command)
        guard let command = LLMCommand(argv, environment: arguments?.environment ?? [:]) else { return nil }
        self.row = row
        self.command = command
        self.identity = identity
        hasExactArguments = arguments != nil
        environmentComplete = arguments?.environmentComplete == true
    }

    var canStop: Bool { hasExactArguments && identity?.uid == geteuid() }
    var canRestart: Bool { canStop && environmentComplete && command.role != .ollamaRunner }

    static func serverForOllamaListing(
        in processes: [Self], isListening: (Self) -> Bool = { $0.identity?.listensLocally(on: 11434) == true }
    ) -> Self? {
        let matches = processes.filter { $0.environmentComplete && $0.command.matchesOllamaListing && isListening($0) }
        return matches.count == 1 ? matches.first : nil
    }

    func isRepresented(by server: Self) -> Bool {
        row.pid == server.row.pid || (hasExactArguments && command.role == .ollamaRunner && row.parentPID == server.row.pid)
    }

    func model(bytes: UInt64, isRSS: Bool, probedName: String? = nil) -> LocalModel {
        let name = command.model ?? probedName
        return LocalModel(
            engine: command.engine, name: name ?? command.tool, modelName: name, bytes: bytes,
            memorySource: isRSS ? "Resident set (RSS)" : "Physical footprint",
            pid: row.pid, port: command.port, uptime: row.uptime, parameters: nil, quantization: nil,
            expiresAt: nil, canRestart: canRestart, identity: identity, ollamaModel: nil,
            canSignal: canStop, host: command.host
        )
    }
}

public struct LocalModel: Sendable {
    public let engine: LLMEngine
    public let name: String
    public let modelName: String?
    public let bytes: UInt64
    public let memorySource: String
    public let pid: pid_t?
    public let port: Int?
    public let uptime: String?
    public let parameters: String?
    public let quantization: String?
    public let expiresAt: Date?
    public let canRestart: Bool

    let identity: ProcessIdentity?
    let ollamaModel: String?
    let canSignal: Bool
    let host: String?

    public var canStop: Bool { ollamaModel != nil || canSignal }
    public var actionTitle: String { ollamaModel != nil ? "Unload" : "Stop" }
    public var endpoint: URL? {
        guard let port else { return nil }
        let address = switch host {
        case nil, "0.0.0.0": "127.0.0.1"
        case "::": "[::1]"
        case let address? where address.contains(":"): "[\(address)]"
        case let address?: address
        }
        return URL(string: "http://\(address):\(port)" + (engine == .ollama ? "" : "/v1"))
    }
}

public struct LLMSnapshot: Sendable {
    public let memory: SystemMemory
    public let models: [LocalModel]
    public let processError: String?

    public var modelBytes: UInt64 {
        models.reduce(0) { sum, model in sum + min(model.bytes, UInt64.max - sum) }
    }
}

struct OllamaListing: Decodable {
    struct Model: Decodable {
        struct Details: Decodable {
            let parameterSize: String?
            let quantizationLevel: String?
        }

        let name: String?
        let model: String?
        let size: UInt64?
        let sizeVram: UInt64?
        let expiresAt: String?
        let details: Details?
        var ram: UInt64 { sizeVram.flatMap { $0 > 0 ? $0 : nil } ?? size ?? 0 }

        var expiration: Date? {
            guard let expiresAt else { return nil }
            let parser = ISO8601DateFormatter()
            parser.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            if let date = parser.date(from: expiresAt) { return date }
            parser.formatOptions = [.withInternetDateTime]
            return parser.date(from: expiresAt)
        }
    }

    let models: [Model]

    static func decode(_ data: Data) throws -> Self {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return try decoder.decode(Self.self, from: data)
    }
}

private struct OpenAIModels: Decodable {
    struct Model: Decodable { let id: String }
    let data: [Model]
}

private final class LoopbackOnly: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

enum LLMError: LocalizedError {
    case http(Int)
    case actionFailed(String)

    var errorDescription: String? {
        switch self {
        case .http(let status): "The local server returned HTTP \(status)."
        case .actionFailed(let message): message
        }
    }
}

public actor LLMDetector {
    private let listingSession = makeSession(timeout: 1.5)
    private let probeSession = makeSession(timeout: 0.8)
    private let actionSession = makeSession(timeout: 60)

    public init() {}

    private static func makeSession(timeout: TimeInterval) -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = timeout
        config.timeoutIntervalForResource = timeout
        config.connectionProxyDictionary = ["HTTPEnable": false, "HTTPSEnable": false, "SOCKSEnable": false]
        return URLSession(configuration: config, delegate: LoopbackOnly(), delegateQueue: nil)
    }

    public func snapshot() async -> LLMSnapshot {
        async let listing = ollamaModels()
        let memory = MemoryMonitor.read()
        var processError: String?
        var rows: [ProcessRow] = []
        do {
            rows = ProcessRow.parse(try SystemCommand.output("/bin/ps", ["-ww", "-axo", "pid=,ppid=,etime=,rss=,command="]))
        } catch {
            processError = error.localizedDescription
        }
        var processes: [DetectedProcess] = []
        for row in rows where row.pid != getpid() {
            // Venv and launcher paths can contain spaces in the flattened ps display.
            guard ["mlx", "llama-", "ollama", "llmster", "lms"].contains(where: row.command.contains)
            else { continue }
            let identity = ProcessIdentity.read(row.pid)
            guard identity?.zombie != true else { continue }
            let arguments = ProcessArguments.read(row.pid)
            guard let process = DetectedProcess(row: row, arguments: arguments, identity: identity),
                  identity == ProcessIdentity.read(row.pid) else { continue }
            processes.append(process)
        }

        let ollama = await listing
        let server = ollama.flatMap { _ in DetectedProcess.serverForOllamaListing(in: processes) }
        var models = (ollama ?? []).compactMap { model -> LocalModel? in
            guard let name = [model.name, model.model].compactMap({ $0 }).first(where: { !$0.isEmpty }) else { return nil }
            return LocalModel(
                engine: .ollama, name: name, modelName: name, bytes: model.ram,
                memorySource: (model.sizeVram ?? 0) > 0 ? "Ollama size_vram" : "Ollama size",
                pid: server?.row.pid, port: 11434, uptime: server?.row.uptime,
                parameters: model.details?.parameterSize, quantization: model.details?.quantizationLevel,
                expiresAt: model.expiration, canRestart: true, identity: server?.identity, ollamaModel: name,
                canSignal: server?.canRestart == true, host: nil
            )
        }
        let visible = processes.filter { process in
            guard !models.isEmpty, let server else { return true }
            return !process.isRepresented(by: server)
        }
        let probes = Set(visible.compactMap { process in
            let command = process.command
            return command.engine == .mlx && command.role == .server && command.model == nil ? command.port : nil
        })
        let names = await withTaskGroup(of: (Int, String?).self) { group in
            for port in probes {
                group.addTask { (port, await self.probeModel(port)) }
            }
            var names: [Int: String] = [:]
            for await (port, name) in group { names[port] = name }
            return names
        }
        for process in visible {
            let footprint = MemoryMonitor.footprint(pid: process.row.pid, fallbackRSS: process.row.rss)
            let name = process.command.engine == .mlx ? process.command.port.flatMap { names[$0] } : nil
            models.append(process.model(bytes: footprint.bytes, isRSS: footprint.isRSS, probedName: name))
        }
        models.sort { ($0.engine.rawValue, $0.name, $0.pid ?? 0) < ($1.engine.rawValue, $1.name, $1.pid ?? 0) }
        return LLMSnapshot(memory: memory, models: models, processError: processError)
    }

    private func ollamaModels() async -> [OllamaListing.Model]? {
        guard let data = try? await request(port: 11434, path: "/api/ps", session: listingSession) else { return nil }
        return try? OllamaListing.decode(data).models
    }

    private func probeModel(_ port: Int) async -> String? {
        guard let data = try? await request(port: port, path: "/v1/models", session: probeSession) else { return nil }
        return try? JSONDecoder().decode(OpenAIModels.self, from: data).data.first?.id
    }

    private func request(port: Int, path: String, session: URLSession, body: Data? = nil) async throws -> Data {
        guard let url = URL(string: "http://127.0.0.1:\(port)\(path)") else { throw URLError(.badURL) }
        var request = URLRequest(url: url, timeoutInterval: session.configuration.timeoutIntervalForRequest)
        if let body {
            request.httpMethod = "POST"
            request.httpBody = body
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let (data, response) = try await session.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else { throw LLMError.http(status) }
        return data
    }

    public func stop(_ model: LocalModel) async throws {
        guard model.canStop else { return }
        if let name = model.ollamaModel {
            try await ollamaAction(name, keepAlive: 0)
        } else if let identity = model.identity {
            try await terminate(identity)
        }
    }

    public func restart(_ model: LocalModel) async throws {
        guard model.canRestart else { return }
        if let name = model.ollamaModel {
            try await ollamaAction(name, keepAlive: 0)
            if model.canSignal, let identity = model.identity {
                try await restartOllama(identity)
                for _ in 0..<20 {
                    if await ollamaModels() != nil { break }
                    try await Task.sleep(for: .milliseconds(200))
                }
            }
            try await ollamaAction(name, keepAlive: 300)
        } else if let identity = model.identity {
            if model.engine == .ollama {
                try await restartOllama(identity)
            } else {
                try await relaunch(identity)
            }
        }
    }

    private func ollamaAction(_ name: String, keepAlive: Int) async throws {
        struct Body: Encodable {
            let model: String
            let keep_alive: Int
            let stream = false
        }
        let body = try JSONEncoder().encode(Body(model: name, keep_alive: keepAlive))
        do {
            _ = try await request(port: 11434, path: "/api/generate", session: actionSession, body: body)
        } catch LLMError.http(let status) where [400, 404, 405, 422].contains(status) {
            _ = try await request(port: 11434, path: "/api/embed", session: actionSession, body: body)
        }
    }

    private func restartOllama(_ identity: ProcessIdentity) async throws {
        guard identity.verify() == .verified else {
            throw LLMError.actionFailed("The original Ollama process could not be verified.")
        }
        let jobs = try SystemCommand.output("/bin/launchctl", ["list"])
        let job = jobs.split(whereSeparator: \.isNewline)
            .map { $0.split(whereSeparator: \.isWhitespace) }
            .first { $0.count >= 3 && pid_t($0[0]) == identity.pid }
        guard identity.verify() == .verified else {
            throw LLMError.actionFailed("The original Ollama process could not be verified.")
        }
        if job?[2] == "homebrew.mxcl.ollama" {
            let paths = ["/opt/homebrew/bin/brew", "/usr/local/bin/brew"]
            guard let brew = paths.first(where: FileManager.default.isExecutableFile(atPath:)) else {
                throw LLMError.actionFailed("Homebrew was unavailable for the managed Ollama service.")
            }
            _ = try SystemCommand.output(brew, ["services", "restart", "ollama"])
        } else if job == nil {
            try await relaunch(identity)
        }
    }

    private func relaunch(_ identity: ProcessIdentity) async throws {
        guard identity.verify() == .verified,
              let command = RelaunchCommand.read(identity.pid) else {
            throw LLMError.actionFailed("The original command or working directory is unavailable.")
        }
        guard try await terminate(identity) else {
            throw LLMError.actionFailed("The original process has already exited.")
        }
        try await command.launch()
    }

    @discardableResult
    private func terminate(_ identity: ProcessIdentity) async throws -> Bool {
        let pid = identity.pid
        return try await Self.terminatePID(pid, verify: identity.verify, signal: { signal in
            kill(pid, signal) == -1 ? errno : nil
        }, wait: {
            try await Task.sleep(for: .milliseconds(100))
        })
    }

    static func terminatePID(
        _ pid: pid_t,
        verify: () -> ProcessIdentity.State,
        signal: (Int32) -> Int32?,
        wait: () async throws -> Void
    ) async throws -> Bool {
        func send(_ value: Int32) throws -> Bool {
            switch verify() {
            case .exited:
                return false
            case .unverified:
                throw LLMError.actionFailed("Could not verify the original process at PID \(pid).")
            case .verified:
                break
            }
            guard let error = signal(value) else { return true }
            if error == ESRCH { return false }
            throw LLMError.actionFailed("Could not stop PID \(pid): \(String(cString: strerror(error))).")
        }

        guard try send(SIGTERM) else { return false }
        for _ in 0..<15 {
            if verify() == .exited { return true }
            try await wait()
        }
        guard try send(SIGKILL) else { return true }
        for _ in 0..<10 {
            if verify() == .exited { return true }
            try await wait()
        }
        throw LLMError.actionFailed("PID \(pid) did not exit.")
    }
}
