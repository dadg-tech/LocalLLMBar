import Foundation
import XCTest
@testable import LocalLLMBarCore

final class LocalLLMBarCoreTests: XCTestCase {
    func testParsesProcessTableAndClassifiesEngines() throws {
        let rows = ProcessRow.parse("""
            120  1  03:46  2048 /opt/homebrew/bin/ollama serve
            121  120 01:00  4000 /opt/homebrew/bin/ollama runner --model /tmp/blob
            123  1  02:00  5000 /venv/bin/python3 -u -m mlx_lm.server --model mlx-community/Qwen --port 8081
            124  1  01:02  8000 /usr/local/bin/llama-server -m "/Models/Chat Model.gguf"
            125  1  00:30  6000 /Applications/LMStudio.app/Contents/MacOS/llmster
            126  1  00:04  1000 /usr/bin/grep mlx_lm.server
            127  1  00:05  1000 /bin/zsh -c 'ollama serve'
            128  1  00:06  1000 /tmp/LocalLLMBar llama-server
            129  1  00:06  1000 /opt/homebrew/bin/ollama list
            130  1  00:00  1000 /venv/bin/python3 unrelated.py --model mlx_lm.server
            131  1  00:00  1000 /usr/bin/open /Applications/LocalLLMBar.app
            malformed row
            """)
        XCTAssertEqual(rows.count, 11)
        let first = try XCTUnwrap(rows.first)
        XCTAssertEqual(first.pid, 120)
        XCTAssertEqual(first.parentPID, 1)
        XCTAssertEqual(first.rss, 2_097_152)
        XCTAssertEqual(first.uptime, "03:46")
        let commands = rows.compactMap { LLMCommand(LLMCommand.displayArguments($0.command)) }
        XCTAssertEqual(commands.map(\.engine), [.ollama, .ollama, .mlx, .llama, .lmStudio])
        XCTAssertEqual(commands.map(\.role), [.ollamaServer, .ollamaRunner, .server, .server, .server])
        XCTAssertEqual(commands[2].port, 8081)
        XCTAssertEqual(commands[3].model, "Chat Model.gguf")
    }

    func testExtractsModelAndPort() throws {
        let fixtures: [([String], String?, Int?)] = [
            (["mlx_lm.server", "--model", "owner/model"], "owner/model", 8080),
            (["python", "-m", "mlx_vlm.server", "-m", "vlm", "-p", "9000"], "vlm", 9000),
            (["mlx_whisper", "--model=whisper"], "whisper", nil),
            (["mlx-whisper", "--model=whisper"], "whisper", nil),
            (["mlx.server", "--model=owner/model", "--port=9090"], "owner/model", 9090),
            (["llama-server", "--hf-repo", "owner/repo:Q4"], "owner/repo:Q4", 8080),
            (["llama-server", "-m", "/path/model.GGUF", "--port", "8001"], "model.GGUF", 8001),
            (["llama-server", "--model=/path/model.gguf", "--alias", "chat"], "chat", 8080),
            (["llama-cli", "-m", "local.gguf", "-p", "1234"], "local.gguf", nil),
            (["llama-mtmd-cli", "--model", "vision.gguf"], "vision.gguf", nil),
            (["llama-server", "--port", "65536"], nil, nil),
        ]
        for (arguments, model, port) in fixtures {
            let command = try XCTUnwrap(LLMCommand(arguments))
            XCTAssertEqual(command.model, model, arguments.joined(separator: " "))
            XCTAssertEqual(command.port, port, arguments.joined(separator: " "))
        }
    }

    func testDecodesOllamaListing() throws {
        let data = Data("""
            {
              "models": [
                {
                  "name": "qwen2.5:14b", "model": "qwen2.5:14b",
                  "size": 9000000000, "size_vram": 8000000000,
                  "expires_at": "2026-12-17T12:34:56.123456789+03:00",
                  "details": { "parameter_size": "14B", "quantization_level": "Q4_K_M" }
                },
                { "model": "cpu-model", "size": 2000000, "size_vram": 0 },
                { "name": "legacy", "size": 4000000, "expires_at": "2026-12-17T09:34:56Z" }
              ]
            }
            """.utf8)
        let listing = try OllamaListing.decode(data)
        XCTAssertEqual(listing.models.map(\.ram), [8_000_000_000, 2_000_000, 4_000_000])
        let model = try XCTUnwrap(listing.models.first)
        XCTAssertEqual(model.name, "qwen2.5:14b")
        XCTAssertEqual(model.details?.parameterSize, "14B")
        XCTAssertEqual(model.details?.quantizationLevel, "Q4_K_M")
        XCTAssertNotNil(model.expiration)
        XCTAssertNotNil(listing.models.last?.expiration)
        XCTAssertTrue(try OllamaListing.decode(Data(#"{"models":[]}"#.utf8)).models.isEmpty)
    }

    func testFormatsMemoryAndMapsPressure() {
        let rounded = 14.2.formatted(.number.precision(.fractionLength(1)))
        XCTAssertEqual(MemoryMonitor.format(14_249_999_999), "\(rounded) GB")
        let zero = 0.0.formatted(.number.precision(.fractionLength(1)))
        XCTAssertEqual(MemoryMonitor.format(0), "\(zero) GB")
        XCTAssertEqual(MemoryPressure(kernelValue: 1), .normal)
        XCTAssertEqual(MemoryPressure(kernelValue: 2), .warning)
        XCTAssertEqual(MemoryPressure(kernelValue: 4), .critical)
        XCTAssertEqual(MemoryPressure(kernelValue: 0), .unknown)
    }

    func testDecodesExactArgumentBoundaries() throws {
        var count: Int32 = 5
        var bytes = withUnsafeBytes(of: &count) { Array($0) }
        bytes += Array("/bin/llama-server\0\0\0llama-server\0--model\0./My Model.gguf\0--prompt\0\0MARKER=a=b\0\0".utf8)
        let command = try XCTUnwrap(ProcessArguments.decode(bytes))
        XCTAssertEqual(command.argv, ["llama-server", "--model", "./My Model.gguf", "--prompt", ""])
        XCTAssertEqual(command.environment, ["MARKER": "a=b"])
    }

    func testReadsLiveDarwinTelemetryAndProcessMetadata() throws {
        let system = MemoryMonitor.read()
        let used = try XCTUnwrap(system.used)
        XCTAssertTrue(system.total > 0)
        XCTAssertTrue(used > 0 && used <= system.total)
        let footprint = MemoryMonitor.footprint(pid: getpid(), fallbackRSS: 0)
        XCTAssertTrue(footprint.bytes > 0 && !footprint.isRSS)
        let command = try XCTUnwrap(RelaunchCommand.read(getpid()))
        XCTAssertTrue(command.executable.isFileURL)
        XCTAssertTrue(command.directory.isFileURL)
    }
}
