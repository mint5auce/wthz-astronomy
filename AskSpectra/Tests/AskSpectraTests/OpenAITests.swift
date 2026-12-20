import Foundation
import Testing
@testable import AskSpectra

/// Test-only protocol. The path and synthetic token determine the reply, with no outbound connection.
private final class Fixture: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let key = request.value(forHTTPHeaderField: "Authorization")
        let status = key == "Bearer bad" ? 401 : 200
        let body: String
        if request.url?.lastPathComponent == "models" {
            body = #"{"data":[{"id":"gpt-sample-mini"},{"id":"audio"}]}"#
        } else if key == "Bearer capped" || key == "Bearer capped-stream" {
            let result = #"{"status":"incomplete","incomplete_details":{"reason":"max_output_tokens"},"output":[{"type":"message","content":[{"text":"Partial"}]}],"usage":{"total_tokens":100,"input_tokens":10,"input_tokens_details":{"cached_tokens":0},"output_tokens":90}}"#
            body = key == "Bearer capped" ? result : """
            data: {"type":"response.output_text.delta","delta":"Partial"}

            data: {"type":"response.incomplete","response":\(result)}

            """
        } else if key == "Bearer plain" {
            body = #"{"status":"completed","output":[{"type":"message","content":[{"text":"OK"}]}],"usage":{"total_tokens":12}}"#
        } else if key == "Bearer proposal" {
            body = #"{"status":"completed","output":[{"type":"function_call","name":"propose_sample","arguments":"{\"proposed_minutes\":17}"}]}"#
        } else {
            let stream = """
            event: response.output_text.delta
            data: {"type":"response.output_text.delta","delta":"Hydrogen "}

            data: {"type":"response.output_text.delta","delta":"λ"}

            """
            body = stream + (key == "Bearer partial" ? "\n" :
                "\ndata: {\"type\":\"response.completed\",\"response\":{\"status\":\"completed\",\"usage\":{\"total_tokens\":42}}}\n\n")
        }
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

private func service(_ token: String) -> OpenAI {
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [Fixture.self]
    return OpenAI(key: token, configuration: config)
}

@Test func modelAwareRequests() throws {
    var config = Configuration()
    func body(test: Bool = false) throws -> [String: Any] {
        let question = try Question("Sample", config: config, test: test)
        let data = try #require(service("test").request(for: question).httpBody)
        return try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }
    config.model = " gpt-6.3-astra "
    let standard = try body()
    #expect(standard["reasoning"] as? [String: String] == ["effort": "medium"])
    #expect(standard["max_output_tokens"] as? Int == 10240)
    config.effort = .xhigh
    let probe = try body(test: true)
    #expect(probe["reasoning"] as? [String: String] == ["effort": "xhigh"])
    #expect(probe["max_output_tokens"] as? Int == 4096)
    config.model = "gpt-5.4-mini-2026-03-17"
    let mini = try body()
    #expect(mini["reasoning"] as? [String: String] == ["effort": "none"])
    #expect(mini["max_output_tokens"] as? Int == 2048)
    for name in ["gpt-6.3-astra-audio", "gpt-4.1", "gpt-5.4-mini-custom", "unknown"] {
        config.model = name
        let unknown = try body()
        #expect(unknown["reasoning"] == nil)
        #expect(unknown["max_output_tokens"] as? Int == 2048)
        #expect(config.outputLimit(test: true) == 512)
    }
}

@MainActor @Test func incompleteRepliesRetainTextAndReportedUsage() async throws {
    for stream in [false, true] {
        let session = Session(defaults: nil, provider: service(stream ? "capped-stream" : "capped"))
        session.config.enabled = true
        session.config.savedKey = true
        session.config.model = "gpt-6.3-astra"
        session.config.stream = stream
        session.config.prices = TokenPrices(input: 1, output: 1)
        session.question = "Hydrogen?"
        session.send()
        try await settle(session)
        #expect(session.output == "Partial")
        #expect(session.problem && session.retryable && session.message.contains("token limit"))
        #expect(session.requests == 1 && session.tokens == 100)
        #expect(session.cost == 0.0001)
        #expect(session.month.tokens == 100)
        if !stream {
            session.testConnection()
            try await settle(session)
            #expect(session.problem && session.config.capability == nil)
            #expect(session.month.tokens == 200)
        }
    }
}

@Test func instructionsAndDataBoundaries() throws {
    var config = Configuration()
    config.model = "manual"
    config.style = .technical
    config.personal = "My private preference"
    let question = try Question("What is H I?", config: config)
    let request = try service("synthetic-key").request(for: question)
    #expect(request.url?.absoluteString == "https://api.openai.com/v1/responses")
    #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer synthetic-key")
    let body = try #require(request.httpBody)
    let fields = try #require(JSONSerialization.jsonObject(with: body) as? [String: Any])
    #expect(fields["store"] as? Bool == false)
    #expect(fields["stream"] as? Bool == true)
    #expect(fields["tools"] == nil)
    #expect(fields["model"] as? String == "manual")
    #expect(question.instructions.contains("You are Ask Spectra"))
    #expect(question.instructions.contains(config.style.instruction))
    #expect(!question.instructions.contains(config.personal))
    #expect((fields["input"] as? String)?.contains(config.personal) == true)
    #expect(!String(decoding: body, as: UTF8.self).contains("synthetic-key"))
    let probe = try Question("Sample", config: config, test: true, probe: .calculation)
    let testBody = try #require(service("key").request(for: probe).httpBody)
    #expect(!String(decoding: testBody, as: UTF8.self).contains(config.personal))
}

@MainActor @Test func streamAndIncompleteResponse() async throws {
    var text = ""
    let question = try Question("Question", config: Configuration())
    let result = try await service("good").answer(question, step: 1) { text += $0 }
    #expect(result.tokens == 42)
    #expect(text == "Hydrogen λ")
    text = ""
    do {
        _ = try await service("partial").answer(question, step: 1) { text += $0 }
        Issue.record("Missing completion event")
    } catch AskError.interrupted {}
    #expect(text == "Hydrogen λ")
}

@Test func lookupAndAuthentication() async throws {
    let names = try await service("ok").models()
    #expect(Configuration.recommendation(names) == "gpt-sample-mini")
    await #expect(throws: AskError.key) { try await service("bad").models() }
    let redirect = try #require(HTTPURLResponse(url: OpenAI.endpoint, statusCode: 307, httpVersion: nil, headerFields: nil))
    #expect(throws: AskError.redirect) { try OpenAI.check(redirect) }
    let limited = try #require(HTTPURLResponse(url: OpenAI.endpoint, statusCode: 429, httpVersion: nil, headerFields: nil))
    #expect(throws: AskError.limit) { try OpenAI.check(limited) }
}

@Test func validatesStructuredReplies() async throws {
    let query = try Question("Sample", config: Configuration(), test: true, probe: .proposal)
    let proposal = try await service("proposal").answer(query, step: 1) { _ in }
    let plain = try await service("plain").answer(query, step: 1) { _ in }
    #expect(proposal.verified)
    #expect(!plain.verified)
    var config = Configuration()
    config.stream = false
    let answer = try await service("plain").answer(Question("Test", config: config), step: 1) { _ in }
    #expect(answer.tokens == 12)
}
