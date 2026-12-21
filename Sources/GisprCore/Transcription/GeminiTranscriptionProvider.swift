import Foundation

public typealias HTTPTransport = @Sendable (URLRequest) async throws -> (Data, URLResponse)

public struct GeminiTranscriptionProvider: TranscriptionProvider {
    public static let baseEndpoint = GeminiClient.baseModelsEndpoint

    private let client: GeminiClient
    private let clock: @Sendable () -> TimeInterval

    public init(
        transport: @escaping HTTPTransport = { request in
            try await URLSession.shared.data(for: request)
        },
        clock: @escaping @Sendable () -> TimeInterval = {
            Date().timeIntervalSince1970
        }
    ) {
        self.client = GeminiClient(transport: transport)
        self.clock = clock
    }

    public func transcribe(_ request: TranscriptionRequest, apiKey: String) async throws -> TranscriptionResult {
        let trimmedKey = try GeminiClient.trimmedAPIKey(apiKey)
        let modelID = request.modelID.trimmingCharacters(in: .whitespacesAndNewlines)
        let body = buildGenerateContentBody(request: request)

        let startedAt = clock()
        let rawText = try await client.generateContent(
            modelID: modelID,
            body: body,
            apiKey: trimmedKey,
            timeout: 45
        )
        let latency = max(0, clock() - startedAt)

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
        let trimmedKey = try GeminiClient.trimmedAPIKey(apiKey)
        try await client.getModel(modelID: modelID, apiKey: trimmedKey, timeout: 15)
    }

    func buildGenerateContentRequest(
        request: TranscriptionRequest,
        modelID: String,
        apiKey: String
    ) throws -> URLRequest {
        let url = try GeminiClient.modelURL(modelID: modelID, suffix: ":generateContent")
        let encodedBody = try JSONSerialization.data(withJSONObject: buildGenerateContentBody(request: request))

        var urlRequest = URLRequest(url: url)
        urlRequest.httpMethod = "POST"
        urlRequest.timeoutInterval = 45
        urlRequest.setValue(apiKey, forHTTPHeaderField: "x-goog-api-key")
        urlRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")
        urlRequest.httpBody = encodedBody
        return urlRequest
    }

    private func buildGenerateContentBody(request: TranscriptionRequest) -> [String: Any] {
        let audioBase64 = request.audio.wavData.base64EncodedString()
        let vocab = AppSettings.normalizeVocabulary(request.customVocabulary)

        if request.usesDedicatedTranscribeConfig {
            var transcriptionConfig: [String: Any] = ["mode": "SMART"]
            if !vocab.isEmpty {
                transcriptionConfig["customVocabulary"] = vocab
            }
            return [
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
        }

        return [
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
}
