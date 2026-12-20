import Foundation

final class NoRedirect: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

struct OpenAI: AnswerProvider {
    static let endpoint = URL(string: "https://api.openai.com/v1")!
    private let key: String
    private let configuration: URLSessionConfiguration

    init(key: String, configuration: URLSessionConfiguration = .ephemeral) {
        self.key = key
        self.configuration = configuration
    }

    private func connection() -> URLSession {
        let config = configuration.copy() as! URLSessionConfiguration
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.urlCache = nil
        config.timeoutIntervalForResource = 180
        return URLSession(configuration: config, delegate: NoRedirect(), delegateQueue: nil)
    }

    private func request(_ path: String) -> URLRequest {
        var request = URLRequest(url: Self.endpoint.appendingPathComponent(path))
        request.setValue("Bearer " + key, forHTTPHeaderField: "Authorization")
        return request
    }

    static func check(_ response: URLResponse) throws {
        switch (response as? HTTPURLResponse)?.statusCode ?? 0 {
        case 200..<300: return
        case 300..<400: throw AskError.redirect
        case 401, 403: throw AskError.key
        case 429: throw AskError.limit
        case 400, 404: throw AskError.model
        default: throw AskError.failed
        }
    }

    func models() async throws -> [String] {
        struct Models: Decodable {
            struct Model: Decodable { let id: String }
            let data: [Model]
        }
        let session = connection()
        defer { session.invalidateAndCancel() }
        let (data, response) = try await session.data(for: request("models"))
        try Self.check(response)
        let models = try JSONDecoder().decode(Models.self, from: data)
        return models.data.map(\.id).sorted { $0.localizedStandardCompare($1) == .orderedDescending }
    }

    func request(for question: Question) throws -> URLRequest {
        let config = question.configuration
        let personal = question.isTest ? "" : config.personal
        let input = [personal.isEmpty ? nil : "Style preference:\n\(personal)",
                     question.context.flatMap { $0.isEmpty ? nil : "Reviewed context:\n\($0)" },
                     "Question:\n\(question.text)"].compactMap { $0 }.joined(separator: "\n\n")
        var body: [String: Any] = [
            "model": config.selectedModel, "instructions": question.instructions, "input": input,
            "store": false, "stream": config.stream && !question.isTest,
            "max_output_tokens": config.outputLimit(test: question.isTest)
        ]
        if let effort = config.effort {
            body["reasoning"] = ["effort": effort.rawValue]
        }
        if let probe = question.probe {
            let field = probe == .calculation ? "minutes" : "proposed_minutes"
            let parameters: [String: Any] = [
                "type": "object", "properties": [field: ["type": "integer"]],
                "required": [field], "additionalProperties": false
            ]
            body["tools"] = [["type": "function", "name": probe.rawValue,
                              "strict": true, "parameters": parameters] as [String: Any]]
            body["tool_choice"] = ["type": "function", "name": probe.rawValue]
        }
        var result = request("responses")
        result.httpMethod = "POST"
        result.setValue("application/json", forHTTPHeaderField: "Content-Type")
        result.httpBody = try JSONSerialization.data(withJSONObject: body)
        return result
    }

    func answer(_ question: Question, step: Int, receive: @escaping Delta) async throws -> Reply {
        let session = connection()
        defer { session.invalidateAndCancel() }
        let request = try request(for: question)
        try Task.checkCancellation()
        if question.isTest || !question.configuration.stream {
            let (data, response) = try await session.data(for: request)
            try Self.check(response)
            let result = try JSONDecoder().decode(Response.self, from: data)
            if result.status == "incomplete" {
                if !question.isTest { await receive(result.text) }
                return result.reply(for: question)
            }
            guard result.status == "completed" else { throw AskError.interrupted }
            if let probe = question.probe {
                return result.reply(for: question, verified: result.verifies(probe))
            }
            guard !result.text.isEmpty else { throw AskError.invalid }
            await receive(result.text)
            return result.reply(for: question)
        }

        let (bytes, response) = try await session.bytes(for: request)
        try Self.check(response)
        return try await withTaskCancellationHandler {
            var received = false
            for try await line in bytes.lines where line.hasPrefix("data:") {
                try Task.checkCancellation()
                let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
                guard payload != "[DONE]" else { break }
                let event = try JSONDecoder().decode(Event.self, from: Data(payload.utf8))
                switch event.type {
                case "response.output_text.delta", "response.refusal.delta":
                    if let delta = event.delta, !delta.isEmpty {
                        received = true
                        await receive(delta)
                    }
                case "response.completed":
                    guard let result = event.response, result.status == "completed" else { throw AskError.invalid }
                    if !received {
                        guard !result.text.isEmpty else { throw AskError.invalid }
                        await receive(result.text)
                    }
                    return result.reply(for: question)
                case "response.failed", "error": throw AskError.failed
                case "response.incomplete":
                    guard let result = event.response, result.status == "incomplete" else { throw AskError.interrupted }
                    if !received { await receive(result.text) }
                    return result.reply(for: question)
                default: continue
                }
            }
            throw AskError.interrupted
        } onCancel: {
            bytes.task.cancel()
        }
    }

    private struct Event: Decodable {
        let type: String
        let delta: String?
        let response: Response?
    }

    private struct Response: Decodable {
        struct Usage: Decodable {
            struct Details: Decodable { let cached_tokens: Int? }
            let total_tokens: Int
            let input_tokens: Int?
            let output_tokens: Int?
            let input_tokens_details: Details?
        }
        struct Item: Decodable {
            struct Content: Decodable {
                let text: String?
                let refusal: String?
            }
            let type: String
            let name: String?
            let arguments: String?
            let content: [Content]?
        }
        let status: String
        struct IncompleteDetails: Decodable { let reason: String? }
        let incomplete_details: IncompleteDetails?
        let output: [Item]?
        let usage: Usage?

        var text: String {
            (output ?? []).flatMap { $0.content ?? [] }.compactMap { $0.text ?? $0.refusal }.joined()
        }

        func reply(for question: Question, verified: Bool = false) -> Reply {
            var cost: Double?
            if let input = usage?.input_tokens, let output = usage?.output_tokens,
               let cached = usage?.input_tokens_details?.cached_tokens {
                cost = question.configuration.prices.estimate(inputCount: input, cachedCount: cached, outputCount: output)
            }
            var reply = Reply(tokens: usage?.total_tokens, cost: cost, verified: verified)
            if status == "incomplete" {
                reply.interruption = incomplete_details?.reason == "max_output_tokens" ? .outputLimit : .interrupted
            }
            return reply
        }

        func verifies(_ probe: Probe) -> Bool {
            let calls = (output ?? []).filter { $0.type == "function_call" }
            guard calls.count == 1, let call = calls.first, call.name == probe.rawValue,
                  let arguments = call.arguments,
                  let fields = try? JSONDecoder().decode([String: Int].self, from: Data(arguments.utf8))
            else { return false }
            return fields == [probe == .calculation ? "minutes" : "proposed_minutes": 17]
        }
    }
}
