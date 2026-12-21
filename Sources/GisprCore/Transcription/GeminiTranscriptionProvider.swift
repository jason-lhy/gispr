import Foundation

public typealias HTTPTransport = @Sendable (URLRequest) async throws -> (Data, URLResponse)

public struct GeminiTranscriptionProvider: TranscriptionProvider {
    public static let baseEndpoint = "https://generativelanguage.googleapis.com/v1beta/models"

    private let transport: HTTPTransport
    private let clock: @Sendable () -> TimeInterval

    public init(
        transport: @escaping HTTPTransport = { request in
            try await URLSession.shared.data(for: request)
        },
        clock: @escaping @Sendable () -> TimeInterval = {
            Date().timeIntervalSince1970
        }
    ) {
        self.transport = transport
        self.clock = clock
    }

    public func transcribe(_ request: TranscriptionRequest, apiKey: String) async throws -> TranscriptionResult {
        let trimmedKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedKey.isEmpty else {
            throw TranscriptionError.missingAPIKey
        }

        let modelID = request.modelID.trimmingCharacters(in: .whitespacesAndNewlines)
        let urlRequest = try buildGenerateContentRequest(
            request: request,
            modelID: modelID,
            apiKey: trimmedKey
        )

        let startedAt = clock()
        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await transport(urlRequest)
        } catch {
            throw TranscriptionError.networkError(error.localizedDescription)
        }
        let latency = max(0, clock() - startedAt)

        guard let httpResponse = response as? HTTPURLResponse else {
            throw TranscriptionError.invalidResponse("Non-HTTP response received.")
        }

        if !(200...299).contains(httpResponse.statusCode) {
            throw mapHTTPError(statusCode: httpResponse.statusCode, data: data, modelID: modelID)
        }

        let rawText = try parseTranscriptText(from: data)
        let cleaned = TextPostProcessor.clean(rawText)
        guard !cleaned.isEmpty else {
            throw TranscriptionError.emptyTranscript
        }

        return TranscriptionResult(
            text: cleaned,
            modelID: modelID,
            latencySeconds: latency
        )
    }

    public func validateConnection(modelID: String, apiKey: String) async throws {
        let trimmedKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedKey.isEmpty else {
            throw TranscriptionError.missingAPIKey
        }

        let cleanModelID = modelID.trimmingCharacters(in: .whitespacesAndNewlines)
        let encodedModel = encodeModelPathComponent(cleanModelID)
        guard let url = URL(string: "\(Self.baseEndpoint)/\(encodedModel)") else {
            throw TranscriptionError.badRequest("Invalid model ID: \(cleanModelID)")
        }

        var urlRequest = URLRequest(url: url)
        urlRequest.httpMethod = "GET"
        urlRequest.timeoutInterval = 15
        urlRequest.setValue(trimmedKey, forHTTPHeaderField: "x-goog-api-key")

        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await transport(urlRequest)
        } catch {
            throw TranscriptionError.networkError(error.localizedDescription)
        }

        guard let httpResponse = response as? HTTPURLResponse else {
            throw TranscriptionError.invalidResponse("Non-HTTP response received.")
        }

        if !(200...299).contains(httpResponse.statusCode) {
            throw mapHTTPError(statusCode: httpResponse.statusCode, data: data, modelID: cleanModelID)
        }
    }

    func buildGenerateContentRequest(
        request: TranscriptionRequest,
        modelID: String,
        apiKey: String
    ) throws -> URLRequest {
        let encodedModel = encodeModelPathComponent(modelID)
        guard let url = URL(string: "\(Self.baseEndpoint)/\(encodedModel):generateContent") else {
            throw TranscriptionError.badRequest("Invalid model ID: \(modelID)")
        }

        let audioBase64 = request.audio.wavData.base64EncodedString()
        let vocab = AppSettings.normalizeVocabulary(request.customVocabulary)

        let body: [String: Any]
        if request.usesDedicatedTranscribeConfig {
            var transcriptionConfig: [String: Any] = ["mode": "SMART"]
            if !vocab.isEmpty {
                transcriptionConfig["customVocabulary"] = vocab
            }
            body = [
                "contents": [
                    [
                        "parts": [
                            [
                                "inlineData": [
                                    "mimeType": "audio/wav",
                                    "data": audioBase64,
                                ],
                            ],
                        ],
                    ],
                ],
                "generationConfig": [
                    "audioTranscriptionConfig": transcriptionConfig,
                ],
            ]
        } else {
            body = [
                "systemInstruction": [
                    "parts": [
                        ["text": Self.buildFlashSystemPrompt(vocabulary: vocab)],
                    ],
                ],
                "contents": [
                    [
                        "parts": [
                            [
                                "inlineData": [
                                    "mimeType": "audio/wav",
                                    "data": audioBase64,
                                ],
                            ],
                            ["text": "Transcribe this speech."],
                        ],
                    ],
                ],
                "generationConfig": [
                    "temperature": 0.0,
                ],
            ]
        }

        let encodedBody = try JSONSerialization.data(withJSONObject: body)
        var urlRequest = URLRequest(url: url)
        urlRequest.httpMethod = "POST"
        urlRequest.timeoutInterval = 45
        urlRequest.setValue(apiKey, forHTTPHeaderField: "x-goog-api-key")
        urlRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")
        urlRequest.httpBody = encodedBody
        return urlRequest
    }

    static func buildFlashSystemPrompt(vocabulary: [String]) -> String {
        var prompt = """
        You are a speech dictation transcriber.
        Transcribe the spoken audio accurately in its original language, including mixed Chinese and English.
        Do not translate.
        Remove filler words and disfluencies such as um, uh, er, 嗯, 啊, 那个 when they add no meaning.
        Apply obvious inline self-corrections so only the intended wording remains.
        Add natural punctuation and capitalization.
        Output only the transcribed text with no quotes, markdown fences, or commentary.
        If the audio contains only silence or noise, return an empty string.
        """
        if !vocabulary.isEmpty {
            prompt += "\nPreferred terms and spellings: \(vocabulary.joined(separator: ", "))."
        }
        return prompt
    }

    private func parseTranscriptText(from data: Data) throws -> String {
        let decoded: GeminiGenerateContentResponse
        do {
            decoded = try JSONDecoder().decode(GeminiGenerateContentResponse.self, from: data)
        } catch {
            throw TranscriptionError.invalidResponse("Failed to decode JSON response.")
        }

        guard let parts = decoded.candidates?.first?.content?.parts else {
            return ""
        }
        return parts.compactMap(\.text).joined()
    }

    private func mapHTTPError(statusCode: Int, data: Data, modelID: String) -> TranscriptionError {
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

    private func parseErrorMessage(from data: Data) -> String? {
        guard let decoded = try? JSONDecoder().decode(GeminiErrorEnvelope.self, from: data) else {
            return String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return decoded.error.message
    }

    private func encodeModelPathComponent(_ modelID: String) -> String {
        modelID.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? modelID
    }
}

private struct GeminiGenerateContentResponse: Decodable {
    struct Candidate: Decodable {
        struct Content: Decodable {
            struct Part: Decodable {
                let text: String?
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
