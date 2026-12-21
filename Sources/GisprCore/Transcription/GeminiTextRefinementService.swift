import Foundation

public protocol TextRefinementProvider: Sendable {
    func refine(
        transcript: String,
        selectedText: String?,
        appStyle: AppContextStyle,
        vocabulary: [String],
        apiKey: String
    ) async throws -> String
}

public struct GeminiTextRefinementService: TextRefinementProvider {
    public static let defaultModelID = "gemini-3.5-flash-lite"

    private let transport: HTTPTransport
    private let modelID: String

    public init(
        modelID: String = defaultModelID,
        transport: @escaping HTTPTransport = { request in
            try await URLSession.shared.data(for: request)
        }
    ) {
        self.modelID = modelID
        self.transport = transport
    }

    public func refine(
        transcript: String,
        selectedText: String?,
        appStyle: AppContextStyle,
        vocabulary: [String],
        apiKey: String
    ) async throws -> String {
        let trimmedKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedKey.isEmpty else {
            throw TranscriptionError.missingAPIKey
        }

        let cleanTranscript = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanTranscript.isEmpty else {
            throw TranscriptionError.emptyTranscript
        }

        let encodedModel = modelID.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? modelID
        guard let url = URL(string: "\(GeminiTranscriptionProvider.baseEndpoint)/\(encodedModel):generateContent") else {
            throw TranscriptionError.badRequest("Invalid refinement model ID: \(modelID)")
        }

        let systemPrompt: String
        let userContent: String
        let normalizedVocab = AppSettings.normalizeVocabulary(vocabulary, limit: 120)

        if let selectedText, !selectedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            systemPrompt = Self.commandModeSystemPrompt(appStyle: appStyle, vocabulary: normalizedVocab)
            userContent = """
            <selected_text>
            \(selectedText)
            </selected_text>

            <spoken_input>
            \(cleanTranscript)
            </spoken_input>
            """
        } else {
            systemPrompt = Self.polishModeSystemPrompt(appStyle: appStyle, vocabulary: normalizedVocab)
            userContent = cleanTranscript
        }

        let body: [String: Any] = [
            "systemInstruction": [
                "parts": [
                    ["text": systemPrompt]
                ]
            ],
            "contents": [
                [
                    "parts": [
                        ["text": userContent]
                    ]
                ]
            ],
            "generationConfig": [
                "temperature": 0.0
            ]
        ]

        let encodedBody = try JSONSerialization.data(withJSONObject: body)
        var urlRequest = URLRequest(url: url)
        urlRequest.httpMethod = "POST"
        urlRequest.timeoutInterval = 8
        urlRequest.setValue(trimmedKey, forHTTPHeaderField: "x-goog-api-key")
        urlRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")
        urlRequest.httpBody = encodedBody

        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await transport(urlRequest)
        } catch {
            throw TranscriptionError.networkError(error.localizedDescription)
        }

        guard let httpResponse = response as? HTTPURLResponse else {
            throw TranscriptionError.invalidResponse("Non-HTTP response received.")
        }
        guard (200...299).contains(httpResponse.statusCode) else {
            throw TranscriptionError.networkError("Refinement failed with HTTP \(httpResponse.statusCode)")
        }

        guard let decoded = try? JSONDecoder().decode(RefinementResponse.self, from: data),
              let rawText = decoded.candidates?.first?.content?.parts?.compactMap(\.text).joined() else {
            throw TranscriptionError.invalidResponse("Failed to decode refinement response.")
        }

        let cleaned = TextPostProcessor.clean(rawText)
        guard !cleaned.isEmpty else {
            throw TranscriptionError.emptyTranscript
        }
        return cleaned
    }

    static func commandModeSystemPrompt(appStyle: AppContextStyle, vocabulary: [String]) -> String {
        var prompt = """
        You are an inline voice editing assistant on macOS.
        The user has highlighted <selected_text> and spoken <spoken_input>.
        If <spoken_input> is an instruction about <selected_text> (such as rewrite, translate, shorten, expand, change tone, fix grammar, summarize, or format as bullets/code), apply that instruction to <selected_text> and output ONLY the resulting replacement text.
        If <spoken_input> is simply replacement dictation unrelated to editing <selected_text>, output ONLY the cleaned spoken text.
        Preserve the intended language unless translation is requested.
        Output only the final replacement text with no quotes, XML tags, markdown fences, or explanations.
        """
        prompt += "\nTarget app style: \(styleGuidance(appStyle))"
        if !vocabulary.isEmpty {
            prompt += "\nPreferred spellings: \(vocabulary.joined(separator: ", "))."
        }
        return prompt
    }

    static func polishModeSystemPrompt(appStyle: AppContextStyle, vocabulary: [String]) -> String {
        var prompt = """
        You lightly clean up speech-to-text dictation transcripts without changing meaning.
        Keep the original language, including mixed Chinese and English. Do not translate.
        Remove filler words (um, uh, 嗯, 啊, 那个 when meaningless) and apply obvious inline self-corrections (for example: "明天三点不对改四点" -> "明天四点").
        Do not add extra information or commentary.
        Output only the cleaned text with no quotes or markdown fences.
        """
        prompt += "\nTarget app style: \(styleGuidance(appStyle))"
        if !vocabulary.isEmpty {
            prompt += "\nPreferred spellings: \(vocabulary.joined(separator: ", "))."
        }
        return prompt
    }

    private static func styleGuidance(_ style: AppContextStyle) -> String {
        switch style {
        case .chat: "Casual chat message. Concise and natural, avoid stiff formal phrasing."
        case .code: "Technical / coding context. Preserve exact technical casing, identifiers, and ASCII punctuation."
        case .document: "Email or document. Use complete natural punctuation and clean paragraph breaks."
        case .neutral: "Natural general writing with clean punctuation."
        }
    }
}

private struct RefinementResponse: Decodable {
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
