import AppKit
import Darwin
import XCTest
@testable import LocalLLMBar
@testable import LocalLLMBarCore

final class ReviewRegressionTests: XCTestCase {
    private func process(
        _ argv: [String],
        pid: pid_t = 10,
        parent: pid_t = 1,
        environment: [String: String] = [:],
        exact: Bool = true
    ) throws -> DetectedProcess {
        let row = ProcessRow(pid: pid, parentPID: parent, uptime: "00:01", rss: 1024,
                             command: argv.joined(separator: " "))
        let identity = ProcessIdentity(pid: pid, seconds: 100, microseconds: 42, uid: geteuid(), zombie: false)
        let arguments = exact ? ProcessArguments(executable: "/bin/" + argv[0], argv: argv,
                                                 environment: environment, environmentComplete: true) : nil
        return try XCTUnwrap(DetectedProcess(row: row, arguments: arguments, identity: identity))
    }

    func testKernelArgumentsAuthorizeActionsButPSFallbackDoesNot() throws {
        let argv = ["llama-server"]
        let fallback = try process(argv, exact: false).model(bytes: 0, isRSS: true)
        let exact = try process(argv).model(bytes: 0, isRSS: true)
        XCTAssertEqual(fallback.identity, exact.identity)
        XCTAssertFalse(fallback.canStop)
        XCTAssertFalse(fallback.canRestart)
        XCTAssertEqual([fallback, exact].filter(\.canStop).count, 1)
        XCTAssertTrue(exact.canRestart)
    }

    func testEngineSubcommandsAndEnvironmentPort() throws {
        let mlx = try process(["python3", "-m", "mlx_lm", "server"])
        XCTAssertEqual(mlx.command.role, .server)
        XCTAssertEqual(mlx.model(bytes: 0, isRSS: true).endpoint?.absoluteString, "http://127.0.0.1:8080/v1")
        for args in [["daemon", "status"], ["daemon", "down"], ["ps"], ["ls"], ["server", "status"]] {
            XCTAssertNil(LLMCommand(["lms"] + args))
        }
        XCTAssertEqual(LLMCommand(["lms", "daemon", "up"])?.role, .server)
        XCTAssertEqual(LLMCommand(["lms", "server", "start"])?.role, .server)
        XCTAssertEqual(LLMCommand(["llmster"])?.role, .server)
        let environment = ["LLAMA_ARG_PORT": "9001"]
        XCTAssertEqual(LLMCommand(["llama-server"], environment: environment)?.port, 9001)
        XCTAssertEqual(LLMCommand(["llama-server", "-p", "9002"], environment: environment)?.port, 9002)
        XCTAssertEqual(LLMCommand(["llama-server", "--port=9003"], environment: environment)?.port, 9003)
    }

    func testOllamaAssociationAndVisibility() throws {
        let serve = ["ollama", "serve"]
        for host in ["", "127.0.0.1", "localhost", "0.0.0.0", "::", "::1", "[::]:11434", "http://localhost:11434"] {
            let command = try XCTUnwrap(LLMCommand(serve, environment: ["OLLAMA_HOST": host]))
            XCTAssertTrue(command.matchesOllamaListing, host)
        }
        let matching = try process(serve, pid: 10)
        let otherPort = try process(serve, pid: 20, environment: ["OLLAMA_HOST": "localhost:11435"])
        let otherHost = try process(serve, pid: 30, environment: ["OLLAMA_HOST": "192.168.1.12:11434"])
        let matchingRunner = try process(["ollama", "runner"], pid: 11, parent: 10)
        let otherRunner = try process(["ollama", "runner"], pid: 21, parent: 20)
        let fallback = try process(serve, pid: 40, exact: false)
        let candidates = [otherPort, otherHost, matching, matchingRunner, otherRunner, fallback]
        let selected = try XCTUnwrap(DetectedProcess.serverForOllamaListing(in: candidates, isListening: { _ in true }))
        XCTAssertEqual(selected.row.pid, matching.row.pid)
        XCTAssertEqual(candidates.filter { !$0.isRepresented(by: selected) }.map(\.row.pid), [20, 30, 21, 40])
        XCTAssertNil(DetectedProcess.serverForOllamaListing(in: candidates, isListening: { _ in false }))
        XCTAssertEqual(LLMCommand(serve + ["--host", "::1", "--port=11435"])?.port, 11435)
        XCTAssertFalse(try XCTUnwrap(LLMCommand(serve + ["--host=192.168.1.12"])).matchesOllamaListing)
    }

    func testVerifiesListeningSocketOnTheRequestedPort() throws {
        let descriptor = socket(AF_INET, SOCK_STREAM, 0)
        guard descriptor >= 0 else {
            XCTFail("Could not create a loopback socket.")
            return
        }
        defer { close(descriptor) }

        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_addr.s_addr = UInt32(INADDR_LOOPBACK).bigEndian
        var length = socklen_t(address.sin_len)
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.bind(descriptor, $0, length) }
        }
        XCTAssertEqual(bound, 0)
        let result = withUnsafeMutablePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(descriptor, $0, &length) }
        }
        XCTAssertEqual(result, 0)
        let port = Int(UInt16(bigEndian: address.sin_port))
        XCTAssertGreaterThan(port, 0)
        let identity = try XCTUnwrap(ProcessIdentity.read(getpid()))
        XCTAssertFalse(identity.listensLocally(on: port))
        XCTAssertEqual(listen(descriptor, 1), 0)
        XCTAssertTrue(identity.listensLocally(on: port))
    }

    func testInvalidEnvironmentEntryPreservesFollowingVariables() throws {
        var count: Int32 = 1
        var bytes = withUnsafeBytes(of: &count) { Array($0) }
        bytes += Array("/bin/llama-server\0llama-server\0INVALID=".utf8) + [0xff, 0]
        bytes += Array("LLAMA_ARG_PORT=9001\0\0".utf8)
        let arguments = try XCTUnwrap(ProcessArguments.decode(bytes))
        XCTAssertEqual(arguments.environment, ["LLAMA_ARG_PORT": "9001"])
        let row = ProcessRow(pid: 10, parentPID: 1, uptime: "00:01", rss: 0, command: "llama-server")
        let detected = try XCTUnwrap(DetectedProcess(row: row, arguments: arguments,
                                                    identity: ProcessIdentity.read(getpid())))
        XCTAssertTrue(detected.canStop)
        XCTAssertFalse(detected.canRestart)
        XCTAssertEqual(detected.command.port, 9001)
    }

    func testExitDetectionRequiresDisappearanceOrDifferentStartTime() throws {
        let original = try XCTUnwrap(ProcessIdentity.read(getpid()))
        let reused = ProcessIdentity(pid: original.pid, seconds: original.seconds,
                                     microseconds: original.microseconds + 1, uid: original.uid, zombie: false)
        let differentOwner = ProcessIdentity(pid: original.pid, seconds: original.seconds,
                                             microseconds: original.microseconds, uid: original.uid ^ 1, zombie: false)
        XCTAssertEqual(original.state(current: nil, probeError: EPERM), .unverified)
        XCTAssertEqual(original.state(current: nil, probeError: EINTR), .unverified)
        XCTAssertEqual(original.state(current: nil, probeError: ESRCH), .exited)
        XCTAssertEqual(original.state(current: reused, probeError: nil), .exited)
        XCTAssertEqual(original.state(current: differentOwner, probeError: nil), .unverified)
        XCTAssertEqual(original.verify(), .verified)
    }

    func testTerminationReverifiesBeforeEachSignal() async throws {
        var signals: [Int32] = []
        let missing = try await LLMDetector.terminatePID(10, verify: { .exited }, signal: {
            signals.append($0)
            return nil
        }, wait: {})
        XCTAssertFalse(missing)
        XCTAssertTrue(signals.isEmpty)

        var checks = 0
        do {
            _ = try await LLMDetector.terminatePID(10, verify: {
                checks += 1
                return checks == 1 ? .verified : .unverified
            }, signal: {
                signals.append($0)
                return nil
            }, wait: {})
            XCTFail("An unverifiable PID must block escalation.")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("verify"))
        }
        XCTAssertEqual(signals, [SIGTERM])
        XCTAssertEqual(checks, 17)
    }

    func testRelaunchReportsImmediateExit() async throws {
        let command = RelaunchCommand(executable: URL(fileURLWithPath: "/usr/bin/false"), arguments: [],
                                      directory: URL(fileURLWithPath: "/tmp"), environment: [:])
        do {
            try await command.launch()
            XCTFail("An immediately exiting process must fail restart.")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("exited during startup"))
        }
    }

    @MainActor
    func testMenuKeepsItemsWhileTrackingAndRebuildsBeforeNextOpen() async {
        let delegate = AppDelegate()
        let menu = delegate.menu
        let sentinel = NSMenuItem(title: "Sentinel", action: nil, keyEquivalent: "")
        menu.addItem(sentinel)
        delegate.menuNeedsUpdate(menu)
        XCTAssertFalse(menu.items.contains(sentinel))
        menu.addItem(sentinel)
        delegate.menuWillOpen(menu)
        delegate.menuNeedsUpdate(menu)
        XCTAssertTrue(menu.items.contains(sentinel))
        delegate.menuDidClose(menu)
        delegate.menuNeedsUpdate(menu)
        XCTAssertFalse(menu.items.contains(sentinel))
    }
}
