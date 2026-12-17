import Darwin
import Foundation

struct ProcessRow: Sendable {
    let pid: pid_t
    let parentPID: pid_t
    let uptime: String
    let rss: UInt64
    let command: String

    static func parse(_ output: String) -> [Self] {
        output.split(whereSeparator: \.isNewline).compactMap { line in
            let fields = line.split(maxSplits: 4, whereSeparator: \.isWhitespace)
            guard fields.count == 5, let pid = pid_t(fields[0]), pid > 1,
                  let parent = pid_t(fields[1]), let kib = UInt64(fields[3]),
                  kib <= UInt64.max / 1024 else { return nil }
            return Self(pid: pid, parentPID: parent, uptime: String(fields[2]),
                        rss: kib * 1024, command: String(fields[4]))
        }
    }
}

struct ProcessIdentity: Equatable, Sendable {
    let pid: pid_t
    let seconds: UInt64
    let microseconds: UInt64
    let uid: uid_t
    let zombie: Bool

    static func read(_ pid: pid_t) -> Self? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout.size(ofValue: info))
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { return nil }
        return Self(pid: pid, seconds: info.pbi_start_tvsec, microseconds: info.pbi_start_tvusec,
                    uid: info.pbi_uid, zombie: info.pbi_status == UInt32(SZOMB))
    }

    enum State: Equatable {
        case verified, exited, unverified
    }

    func state(current: Self?, probeError: Int32?) -> State {
        if probeError == ESRCH { return .exited }
        guard let current else { return .unverified }
        guard current.seconds == seconds, current.microseconds == microseconds else { return .exited }
        return probeError == nil && current == self && !current.zombie ? .verified : .unverified
    }

    func verify() -> State {
        let probeError = kill(pid, 0) == -1 ? errno : nil
        return state(current: Self.read(pid), probeError: probeError)
    }

    func listensLocally(on port: Int) -> Bool {
        let required = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0)
        guard required > 0 else { return false }
        let stride = MemoryLayout<proc_fdinfo>.stride
        var descriptors = [proc_fdinfo](repeating: proc_fdinfo(), count: Int(required) / stride + 16)
        let length = descriptors.withUnsafeMutableBytes { buffer in
            proc_pidinfo(pid, PROC_PIDLISTFDS, 0, buffer.baseAddress, Int32(buffer.count))
        }
        guard length > 0 else { return false }
        let infoSize = Int32(MemoryLayout<socket_fdinfo>.size)
        let listening = descriptors.prefix(Int(length) / stride).contains { descriptor in
            guard descriptor.proc_fdtype == PROX_FDTYPE_SOCKET else { return false }
            var info = socket_fdinfo()
            guard proc_pidfdinfo(pid, descriptor.proc_fd, PROC_PIDFDSOCKETINFO, &info, infoSize) == infoSize,
                  info.psi.soi_kind == SOCKINFO_TCP else { return false }
            let tcp = info.psi.soi_proto.pri_tcp
            let internet = tcp.tcpsi_ini
            guard tcp.tcpsi_state == TSI_S_LISTEN,
                  Int(UInt16(bigEndian: UInt16(truncatingIfNeeded: internet.insi_lport))) == port else { return false }
            switch info.psi.soi_family {
            case AF_INET:
                let address = internet.insi_laddr.ina_46.i46a_addr4.s_addr
                return address == INADDR_ANY || address == UInt32(INADDR_LOOPBACK).bigEndian
            case AF_INET6:
                let address = internet.insi_laddr.ina_6
                return withUnsafeBytes(of: address) { bytes in
                    bytes.elementsEqual(withUnsafeBytes(of: in6addr_any, Array.init))
                        || bytes.elementsEqual(withUnsafeBytes(of: in6addr_loopback, Array.init))
                }
            default:
                return false
            }
        }
        return listening && Self.read(pid) == self
    }
}

struct ProcessArguments {
    let executable: String
    let argv: [String]
    let environment: [String: String]
    let environmentComplete: Bool

    static func read(_ pid: pid_t) -> Self? {
        var maximum: Int32 = 0
        var maximumSize = MemoryLayout.size(ofValue: maximum)
        guard sysctlbyname("kern.argmax", &maximum, &maximumSize, nil, 0) == 0, maximum > 0 else { return nil }
        var bytes = [UInt8](repeating: 0, count: Int(maximum))
        var length = bytes.count
        var name: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        guard sysctl(&name, UInt32(name.count), &bytes, &length, nil, 0) == 0 else { return nil }
        return decode(Array(bytes.prefix(length)))
    }

    static func decode(_ bytes: [UInt8]) -> Self? {
        let headerSize = MemoryLayout<Int32>.size
        guard bytes.count > headerSize else { return nil }
        let count = bytes.withUnsafeBytes { Int($0.loadUnaligned(as: Int32.self)) }
        guard count > 0, count < bytes.count - headerSize else { return nil }

        var cursor = headerSize
        func nextField() -> ArraySlice<UInt8>? {
            guard cursor < bytes.count, let end = bytes[cursor...].firstIndex(of: 0) else { return nil }
            let field = bytes[cursor..<end]
            cursor = end + 1
            return field
        }
        guard let path = nextField(), let executable = String(bytes: path, encoding: .utf8),
              executable.hasPrefix("/") else { return nil }
        while cursor < bytes.count, bytes[cursor] == 0 { cursor += 1 }
        var argv: [String] = []
        for _ in 0..<count {
            guard let field = nextField(), let arg = String(bytes: field, encoding: .utf8) else { return nil }
            argv.append(arg)
        }
        var environment: [String: String] = [:]
        var environmentComplete = true
        while cursor < bytes.count, bytes[cursor] != 0 {
            guard let field = nextField() else {
                environmentComplete = false
                break
            }
            guard let entry = String(bytes: field, encoding: .utf8) else {
                environmentComplete = false
                continue
            }
            if let equals = entry.firstIndex(of: "="), equals != entry.startIndex {
                environment[String(entry[..<equals])] = String(entry[entry.index(after: equals)...])
            }
        }
        return Self(executable: executable, argv: argv, environment: environment,
                    environmentComplete: environmentComplete)
    }
}

struct RelaunchCommand {
    let executable: URL
    let arguments: [String]
    let directory: URL
    let environment: [String: String]

    static func read(_ pid: pid_t) -> Self? {
        guard let command = ProcessArguments.read(pid), command.environmentComplete,
              let original = command.argv.first else { return nil }
        var pathInfo = proc_vnodepathinfo()
        let size = Int32(MemoryLayout.size(ofValue: pathInfo))
        guard proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &pathInfo, size) == size else { return nil }
        let path = withUnsafeBytes(of: pathInfo.pvi_cdir.vip_path) { buffer in
            String(bytes: buffer.prefix(while: { $0 != 0 }), encoding: .utf8)
        }
        guard let path, path.hasPrefix("/") else { return nil }
        let directory = URL(fileURLWithPath: path, isDirectory: true)
        let resolved = URL(fileURLWithPath: command.executable)
        // Preserve the original interpreter path when it selects a virtual environment.
        let candidates = original.contains("/")
            ? [URL(fileURLWithPath: original, relativeTo: directory).absoluteURL]
            : (command.environment["PATH"] ?? "").components(separatedBy: ":").map {
                let base = $0.isEmpty ? directory : URL(fileURLWithPath: $0, isDirectory: true, relativeTo: directory)
                return base.appendingPathComponent(original).absoluteURL
            }
        let executable = candidates.first {
            $0.resolvingSymlinksInPath().path == resolved.resolvingSymlinksInPath().path
        } ?? resolved
        guard FileManager.default.isExecutableFile(atPath: executable.path) else { return nil }
        return Self(executable: executable, arguments: Array(command.argv.dropFirst()),
                    directory: directory, environment: command.environment)
    }

    func launch() async throws {
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        process.currentDirectoryURL = directory
        process.environment = environment
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        try await Task.sleep(for: .milliseconds(250))
        guard process.isRunning else {
            throw LLMError.actionFailed("The restarted process exited during startup (status \(process.terminationStatus)).")
        }
    }
}

enum SystemCommand {
    static func output(_ path: String, _ arguments: [String]) throws -> String {
        let process = Process()
        let pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        try process.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            throw LLMError.actionFailed("\(URL(fileURLWithPath: path).lastPathComponent) exited with status \(process.terminationStatus).")
        }
        return String(decoding: data, as: UTF8.self)
    }
}
