import Foundation

typealias HTTPStreamTransport = @Sendable (URLRequest) async throws -> (AsyncThrowingStream<String, Error>, URLResponse)

private final class SendableAsyncBytesBox: @unchecked Sendable {
    let bytes: URLSession.AsyncBytes
    init(_ bytes: URLSession.AsyncBytes) {
        self.bytes = bytes
    }
}

struct GeminiClient: Sendable {
    static let baseModelsEndpoint = "https://generativelanguage.googleapis.com/v1beta/models"
    static let uploadFilesEndpoint = "https://generativelanguage.googleapis.com/upload/v1beta/files"
    static let filesAPIBase = "https://generativelanguage.googleapis.com/v1beta"

    let transport: HTTPTransport
    private let streamTransport: HTTPStreamTransport?
    private let usesDefaultStreamFallback: Bool

    init() {
        self.transport = { request in
            try await URLSession.shared.data(for: request)
        }
        self.streamTransport = Self.defaultStreamTransport
        self.usesDefaultStreamFallback = false
    }

    init(
        transport: @escaping HTTPTransport,
        streamTransport: HTTPStreamTransport? = nil
    ) {
        self.transport = transport
        self.streamTransport = streamTransport
        self.usesDefaultStreamFallback = (streamTransport == nil)
    }

    private static let defaultStreamTransport: HTTPStreamTransport = { request in
        let (bytes, response) = try await URLSession.shared.bytes(for: request)
        let box = SendableAsyncBytesBox(bytes)
        let stream = AsyncThrowingStream<String, Error> { continuation in
            let task = Task {
                do {
                    for try await line in box.bytes.lines {
                        continuation.yield(line)
                    }
                    continuation.finish()
                } catch is CancellationError {
                    continuation.finish(throwing: CancellationError())
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in
                task.cancel()
            }
        }
        return (stream, response)
    }

    static func trimmedAPIKey(_ raw: String) throws -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw TranscriptionError.missingAPIKey
        }
        return trimmed
    }

    static func modelURL(modelID: String, suffix: String = "") throws -> URL {
        let cleanModelID = modelID.trimmingCharacters(in: .whitespacesAndNewlines)
        let encodedModel = cleanModelID.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? cleanModelID
        guard let url = URL(string: "\(baseModelsEndpoint)/\(encodedModel)\(suffix)") else {
            throw TranscriptionError.badRequest("Invalid model ID: \(cleanModelID)")
        }
        return url
    }

    func generateContent(
        modelID: String,
        body: [String: Any],
        apiKey: String,
        timeout: TimeInterval
    ) async throws -> String {
        let cleanModelID = modelID.trimmingCharacters(in: .whitespacesAndNewlines)
        let url = try Self.modelURL(modelID: cleanModelID, suffix: ":generateContent")

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = timeout
        request.setValue(apiKey, forHTTPHeaderField: "x-goog-api-key")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, _) = try await send(request, modelIDForErrors: cleanModelID)
        return try Self.decodeCandidateText(from: data)
    }

    func streamGenerateContent(
        modelID: String,
        body: [String: Any],
        apiKey: String,
        timeout: TimeInterval,
        onDelta: @escaping @Sendable (String) async -> Void
    ) async throws -> String {
        if usesDefaultStreamFallback {
            let fullText = try await generateContent(
                modelID: modelID,
                body: body,
                apiKey: apiKey,
                timeout: timeout
            )
            if !fullText.isEmpty {
                await onDelta(fullText)
            }
            return fullText
        }

        guard let streamTransport else {
            throw TranscriptionError.invalidResponse("Streaming transport unavailable.")
        }

        let cleanModelID = modelID.trimmingCharacters(in: .whitespacesAndNewlines)
        let url = try Self.modelURL(modelID: cleanModelID, suffix: ":streamGenerateContent?alt=sse")

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = timeout
        request.setValue(apiKey, forHTTPHeaderField: "x-goog-api-key")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (lineStream, response): (AsyncThrowingStream<String, Error>, URLResponse)
        do {
            (lineStream, response) = try await streamTransport(request)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw TranscriptionError.networkError(error.localizedDescription)
        }

        guard let httpResponse = response as? HTTPURLResponse else {
            throw TranscriptionError.invalidResponse("Non-HTTP response received.")
        }

        if !(200...299).contains(httpResponse.statusCode) {
            var errorBody = ""
            do {
                for try await line in lineStream {
                    errorBody.append(line)
                    errorBody.append("\n")
                    if errorBody.utf8.count >= 16_384 { break }
                }
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                // Keep whatever error body was collected
            }
            throw Self.mapHTTPError(
                statusCode: httpResponse.statusCode,
                data: Data(errorBody.utf8),
                modelID: cleanModelID
            )
        }

        var accumulated = ""
        do {
            for try await line in lineStream {
                if let delta = Self.decodeSSEDataLine(line), !delta.isEmpty {
                    accumulated.append(delta)
                    await onDelta(delta)
                }
            }
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw TranscriptionError.networkError(error.localizedDescription)
        }
        return accumulated
    }

    static func decodeSSEDataLine(_ line: String) -> String? {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("data:") else { return nil }
        let payload = trimmed.dropFirst(5).trimmingCharacters(in: .whitespaces)
        guard !payload.isEmpty, payload != "[DONE]" else { return nil }
        return try? decodeCandidateText(from: Data(payload.utf8))
    }

    func getModel(
        modelID: String,
        apiKey: String,
        timeout: TimeInterval = 15
    ) async throws {
        let cleanModelID = modelID.trimmingCharacters(in: .whitespacesAndNewlines)
        let url = try Self.modelURL(modelID: cleanModelID)

        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = timeout
        request.setValue(apiKey, forHTTPHeaderField: "x-goog-api-key")

        _ = try await send(request, modelIDForErrors: cleanModelID)
    }

    func send(
        _ request: URLRequest,
        modelIDForErrors modelID: String
    ) async throws -> (Data, HTTPURLResponse) {
        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await transport(request)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw TranscriptionError.networkError(error.localizedDescription)
        }

        guard let httpResponse = response as? HTTPURLResponse else {
            throw TranscriptionError.invalidResponse("Non-HTTP response received.")
        }

        if !(200...299).contains(httpResponse.statusCode) {
            throw Self.mapHTTPError(statusCode: httpResponse.statusCode, data: data, modelID: modelID)
        }

        return (data, httpResponse)
    }

    func deleteResource(path: String, apiKey: String) async {
        let cleanPath = path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard !cleanPath.isEmpty, let url = URL(string: "\(Self.filesAPIBase)/\(cleanPath)") else {
            return
        }
        var request = URLRequest(url: url)
        request.httpMethod = "DELETE"
        request.timeoutInterval = 15
        request.setValue(apiKey, forHTTPHeaderField: "x-goog-api-key")
        _ = try? await transport(request)
    }

    static func decodeCandidateText(from data: Data) throws -> String {
        let decoded: GeminiGenerateContentResponse
        do {
            decoded = try JSONDecoder().decode(GeminiGenerateContentResponse.self, from: data)
        } catch {
            throw TranscriptionError.invalidResponse("Failed to decode JSON response.")
        }

        guard let parts = decoded.candidates?.first?.content?.parts else {
            return ""
        }
        return parts.filter { $0.thought != true }.compactMap(\.text).joined()
    }

    static func mapHTTPError(statusCode: Int, data: Data, modelID: String) -> TranscriptionError {
        let message = parseErrorMessage(from: data) ?? "HTTP \(statusCode)"
        let lowerMessage = message.lowercased()

        switch statusCode {
        case 401, 403:
            return .unauthorized(message)
        case 429:
            return .rateLimited(message)
        case 404:
            return .modelUnavailable(modelID: modelID, message: message)
        case 400:
            if lowerMessage.contains("model") && (lowerMessage.contains("not found") || lowerMessage.contains("unsupported")) {
                return .modelUnavailable(modelID: modelID, message: message)
            }
            return .badRequest(message)
        case 500...599:
            return .networkError(message)
        default:
            return .badRequest(message)
        }
    }

    private static func parseErrorMessage(from data: Data) -> String? {
        guard let decoded = try? JSONDecoder().decode(GeminiErrorEnvelope.self, from: data) else {
            return String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return decoded.error.message
    }
}

private struct GeminiGenerateContentResponse: Decodable {
    struct Candidate: Decodable {
        struct Content: Decodable {
            struct Part: Decodable {
                let text: String?
                let thought: Bool?
            }
            let parts: [Part]?
        }
        let content: Content?
    }
    let candidates: [Candidate]?
}

private struct GeminiErrorEnvelope: Decodable {
    struct ErrorDetail: Decodable {
        let code: Int?
        let message: String
        let status: String?
    }
    let error: ErrorDetail
}
