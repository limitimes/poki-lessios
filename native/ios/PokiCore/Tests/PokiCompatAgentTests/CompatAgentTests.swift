import XCTest
import PokiCore
@testable import PokiCompatAgent

final class CompatAgentTests: XCTestCase {
    private let endpoint = "https://example.org/v1/chat/completions"
    private let look: JSON = ["choices": [["finish_reason": "tool_calls", "message": [
        "role": "assistant", "tool_calls": [["id": "one", "type": "function",
        "function": ["name": "look", "arguments": "{}"]]]]]]]

    func testChatOnlyRejectsUnexpectedTool() async throws {
        let agent = try CompatAgent(endpoint: endpoint, key: "fixture", model: "test") { request in
            XCTAssertNil(try JSON.parse(request.httpBody!)["tools"])
            return (self.look.data(), 200)
        }
        do {
            _ = try await agent.run("hello", phone: false) { _, _ in
                XCTFail("unexpected phone access")
                throw CancellationError()
            }
            XCTFail("expected a refusal")
        } catch CompatAgent.Failure.unsupportedCall {}
    }

    func testForwardsReadAndDoesNotRepeatCall() async throws {
        var calls = 0
        let agent = try CompatAgent(endpoint: endpoint, key: "fixture", model: "test") { request in
            let body = try JSON.parse(request.httpBody!)
            let names = body["tools"]?.array?.compactMap { $0["function"]?["name"]?.string }
            XCTAssertEqual(names?.sorted(), ["do", "look", "status"])
            if calls == 1 {
                XCTAssertEqual(body["messages"]?[3]?["tool_call_id"], "one")
                XCTAssertEqual(body["messages"]?[3]?["content"], "Home")
                XCTAssertEqual(body["messages"]?[4]?["content"]?[0]?["image_url"]?["url"], "data:image/jpeg;base64,AQ==")
            }
            return (self.look.data(), 200)
        }
        do {
            _ = try await agent.run("read", phone: true) { name, _ in
                XCTAssertEqual(name, "look")
                calls += 1
                return .init(text: "Home", jpeg: Data([1]), isError: false)
            }
            XCTFail("duplicate call was not rejected")
        } catch CompatAgent.Failure.unsupportedCall {}
        XCTAssertEqual(calls, 1)
    }

    func testCancelledModelReplyCannotReachPhone() async throws {
        let agent = try CompatAgent(endpoint: endpoint, key: "fixture", model: "test") { _ in
            withUnsafeCurrentTask { $0?.cancel() }
            return (self.look.data(), 200)
        }
        let task = Task {
            try await agent.run("stop", phone: true) { _, _ in
                XCTFail("call dispatched after cancellation")
                throw CancellationError()
            }
        }
        do { _ = try await task.value; XCTFail("expected cancellation") } catch is CancellationError {}
    }

    func testRefusalEndsTaskWithoutAnotherRequest() async throws {
        var requests = 0
        let agent = try CompatAgent(endpoint: endpoint, key: "fixture", model: "test") { _ in
            requests += 1
            return (self.look.data(), 200)
        }
        let result = try await agent.run("test", phone: true) { _, _ in
            .init(text: "declined", jpeg: nil, isError: true)
        }
        XCTAssertEqual(requests, 1)
        XCTAssertEqual(result, "declined")
    }
}
