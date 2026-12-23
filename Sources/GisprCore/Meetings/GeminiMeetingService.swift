import Foundation

public protocol MeetingAIService: Sendable {
    func transcribeChunk(
        fileURL: URL,
        modelID: String,
        customVocabulary: [String],
        apiKey: String
    ) async throws -> String

    func summarizeMeeting(
        title: String,
        transcript: String,
        template: MeetingSummaryTemplate,
        context: MeetingContextHint?,
        modelID: String,
        apiKey: String
    ) async throws -> String

    func askMeeting(
        title: String,
        transcript: String,
        question: String,
        history: [MeetingQAEntry],
        modelID: String,
        apiKey: String
    ) async throws -> String

    func askMeetingStreaming(
        title: String,
        transcript: String,
        question: String,
        history: [MeetingQAEntry],
        modelID: String,
        apiKey: String,
        onDelta: @escaping @Sendable (String) async -> Void
    ) async throws -> String
}

public extension MeetingAIService {
    func askMeetingStreaming(
        title: String,
        transcript: String,
        question: String,
        history: [MeetingQAEntry],
        modelID: String,
        apiKey: String,
        onDelta: @escaping @Sendable (String) async -> Void
    ) async throws -> String {
        let answer = try await askMeeting(
            title: title,
            transcript: transcript,
            question: question,
            history: history,
            modelID: modelID,
            apiKey: apiKey
        )
        if !answer.isEmpty {
            await onDelta(answer)
        }
        return answer
    }
}

public struct GeminiMeetingService: MeetingAIService {
    public static let baseModelsEndpoint = GeminiClient.baseModelsEndpoint
    public static let uploadFilesEndpoint = GeminiClient.uploadFilesEndpoint
    public static let filesAPIBase = GeminiClient.filesAPIBase

    private let client: GeminiClient
    private let inlineByteThreshold: Int

    public init(
        inlineByteThreshold: Int = 4 * 1024 * 1024
    ) {
        self.client = GeminiClient()
        self.inlineByteThreshold = inlineByteThreshold
    }

    public init(
        transport: @escaping HTTPTransport,
        inlineByteThreshold: Int = 4 * 1024 * 1024
    ) {
        self.client = GeminiClient(transport: transport)
        self.inlineByteThreshold = inlineByteThreshold
    }

    public func transcribeChunk(
        fileURL: URL,
        modelID: String,
        customVocabulary: [String],
        apiKey: String
    ) async throws -> String {
        let trimmedKey = try GeminiClient.trimmedAPIKey(apiKey)

        let audioData = try Data(contentsOf: fileURL)
        guard audioData.count > 44 else {
            throw TranscriptionError.emptyTranscript
        }

        let cleanModelID = modelID.trimmingCharacters(in: .whitespacesAndNewlines)
        var uploadedFile: UploadedGeminiFile?
        defer {
            if let uploadedFile {
                let name = uploadedFile.name
                let key = trimmedKey
                let client = self.client
                Task {
                    await client.deleteResource(path: name, apiKey: key)
                }
            }
        }

        let audioPart: [String: Any]
        if audioData.count > inlineByteThreshold {
            let file = try await uploadAudioResumable(
                data: audioData,
                displayName: fileURL.lastPathComponent,
                mimeType: "audio/wav",
                apiKey: trimmedKey
            )
            uploadedFile = file
            audioPart = [
                "fileData": [
                    "mimeType": "audio/wav",
                    "fileUri": file.uri,
                ],
            ]
        } else {
            audioPart = [
                "inlineData": [
                    "mimeType": "audio/wav",
                    "data": audioData.base64EncodedString(),
                ],
            ]
        }

        let usesDedicated = GeminiModelPreset.usesDedicatedTranscribeConfig(forModelID: cleanModelID)
        let body: [String: Any]
        if usesDedicated {
            body = [
                "contents": [
                    ["parts": [audioPart]],
                ],
                "generationConfig": [
                    "audioTranscriptionConfig": [
                        "mode": "VERBATIM",
                        "diarization": true,
                    ],
                ],
            ]
        } else {
            let vocab = AppSettings.normalizeVocabulary(customVocabulary)
            var prompt = """
            You are a meeting transcriber.
            Transcribe this meeting audio faithfully in its original language, including mixed Chinese and English.
            Do not translate.
            Label distinct speakers clearly (e.g., Speaker 1, Speaker 2) on separate paragraphs when speaker changes occur.
            Add natural punctuation. If there is only silence or noise, return an empty string.
            """
            if !vocab.isEmpty {
                prompt += "\nPreferred terms: \(vocab.joined(separator: ", "))."
            }
            body = [
                "systemInstruction": [
                    "parts": [["text": prompt]],
                ],
                "contents": [
                    [
                        "parts": [
                            audioPart,
                            ["text": "Transcribe this meeting recording with speaker labels."],
                        ],
                    ],
                ],
                "generationConfig": [
                    "temperature": 0.0,
                ],
            ]
        }

        let text = try await client.generateContent(
            modelID: cleanModelID,
            body: body,
            apiKey: trimmedKey,
            timeout: 180
        )
        return TextPostProcessor.clean(text)
    }

    public func summarizeMeeting(
        title: String,
        transcript: String,
        template: MeetingSummaryTemplate = .general,
        context: MeetingContextHint? = nil,
        modelID: String,
        apiKey: String
    ) async throws -> String {
        let trimmedKey = try GeminiClient.trimmedAPIKey(apiKey)
        let cleanTranscript = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanTranscript.isEmpty else {
            throw TranscriptionError.emptyTranscript
        }

        let systemPrompt = """
        You write concise, factual meeting notes in Markdown.
        Match the primary language of the transcript (Chinese, English, or bilingual).
        Template: \(template.displayName)
        Use these headings only when relevant:
        \(template.sectionInstructions)
        Use Markdown task checkboxes (`- [ ]`) for action items and include owners or due dates only if stated in the transcript.
        If calendar attendees are provided, use their exact names for matching speakers or owners without inventing unstated assignments.
        Do not invent facts or omit concrete commitments.
        """

        var userParts: [String] = ["Meeting title: \(title)"]
        if let context, !context.isEmpty {
            if !context.attendees.isEmpty {
                userParts.append("Calendar attendees: \(context.attendees.joined(separator: ", "))")
            }
            let trimmedAgenda = context.agendaNotes.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmedAgenda.isEmpty {
                let capped = String(trimmedAgenda.prefix(1200))
                userParts.append("Calendar agenda:\n\(capped)")
            }
        }
        userParts.append("Transcript:\n\(cleanTranscript)")

        let body: [String: Any] = [
            "systemInstruction": [
                "parts": [["text": systemPrompt]],
            ],
            "contents": [
                [
                    "parts": [
                        ["text": userParts.joined(separator: "\n\n")],
                    ],
                ],
            ],
            "generationConfig": [
                "temperature": 0.2,
            ],
        ]

        let text = try await client.generateContent(
            modelID: modelID,
            body: body,
            apiKey: trimmedKey,
            timeout: 180
        )
        return TextPostProcessor.clean(text)
    }

    public func askMeeting(
        title: String,
        transcript: String,
        question: String,
        history: [MeetingQAEntry],
        modelID: String,
        apiKey: String
    ) async throws -> String {
        let trimmedKey = try GeminiClient.trimmedAPIKey(apiKey)
        let body = try buildAskBody(
            title: title,
            transcript: transcript,
            question: question,
            history: history
        )

        let text = try await client.generateContent(
            modelID: modelID,
            body: body,
            apiKey: trimmedKey,
            timeout: 60
        )
        let cleaned = TextPostProcessor.clean(text)
        guard !cleaned.isEmpty else {
            throw TranscriptionError.emptyTranscript
        }
        return cleaned
    }

    public func askMeetingStreaming(
        title: String,
        transcript: String,
        question: String,
        history: [MeetingQAEntry],
        modelID: String,
        apiKey: String,
        onDelta: @escaping @Sendable (String) async -> Void
    ) async throws -> String {
        let trimmedKey = try GeminiClient.trimmedAPIKey(apiKey)
        let body = try buildAskBody(
            title: title,
            transcript: transcript,
            question: question,
            history: history
        )

        let text = try await client.streamGenerateContent(
            modelID: modelID,
            body: body,
            apiKey: trimmedKey,
            timeout: 90,
            onDelta: onDelta
        )
        let cleaned = TextPostProcessor.clean(text)
        guard !cleaned.isEmpty else {
            throw TranscriptionError.emptyTranscript
        }
        return cleaned
    }

    private func buildAskBody(
        title: String,
        transcript: String,
        question: String,
        history: [MeetingQAEntry]
    ) throws -> [String: Any] {
        let cleanTranscript = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanTranscript.isEmpty else {
            throw TranscriptionError.emptyTranscript
        }
        let cleanQuestion = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanQuestion.isEmpty else {
            throw TranscriptionError.badRequest("Question cannot be empty.")
        }

        let systemPrompt = """
        You answer questions strictly grounded in the provided meeting transcript.
        Match the language of the user's question (Chinese, English, or bilingual).
        If the transcript does not contain the answer, say so clearly without inventing facts.
        Use clean Markdown formatting (headings, bullets, numbered lists, and bold text where helpful).
        When the user asks for copyable output (such as a Slack update, email draft, or Markdown snippet), place that draft inside a fenced code block (```).
        Keep answers concise and well-structured.
        """

        var promptParts: [String] = [
            "Meeting title: \(title)",
            "",
            "Transcript:",
            cleanTranscript,
        ]

        let recentHistory = history.suffix(6)
        if !recentHistory.isEmpty {
            promptParts.append("")
            promptParts.append("Prior Q&A:")
            for item in recentHistory {
                promptParts.append("Q: \(item.question)")
                promptParts.append("A: \(item.answer)")
            }
        }

        promptParts.append("")
        promptParts.append("Question: \(cleanQuestion)")

        return [
            "systemInstruction": [
                "parts": [["text": systemPrompt]],
            ],
            "contents": [
                [
                    "parts": [
                        ["text": promptParts.joined(separator: "\n")],
                    ],
                ],
            ],
            "generationConfig": [
                "temperature": 0.1,
            ],
        ]
    }

    private func uploadAudioResumable(
        data: Data,
        displayName: String,
        mimeType: String,
        apiKey: String
    ) async throws -> UploadedGeminiFile {
        guard let startURL = URL(string: Self.uploadFilesEndpoint) else {
            throw TranscriptionError.badRequest("Invalid Gemini Files API endpoint.")
        }

        var startRequest = URLRequest(url: startURL)
        startRequest.httpMethod = "POST"
        startRequest.timeoutInterval = 30
        startRequest.setValue(apiKey, forHTTPHeaderField: "x-goog-api-key")
        startRequest.setValue("resumable", forHTTPHeaderField: "X-Goog-Upload-Protocol")
        startRequest.setValue("start", forHTTPHeaderField: "X-Goog-Upload-Command")
        startRequest.setValue(String(data.count), forHTTPHeaderField: "X-Goog-Upload-Header-Content-Length")
        startRequest.setValue(mimeType, forHTTPHeaderField: "X-Goog-Upload-Header-Content-Type")
        startRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")
        startRequest.httpBody = try JSONSerialization.data(withJSONObject: [
            "file": ["display_name": displayName],
        ])

        let (_, startHTTP) = try await client.send(startRequest, modelIDForErrors: "files")
        guard let uploadURLString = startHTTP.value(forHTTPHeaderField: "X-Goog-Upload-URL"),
              let uploadURL = URL(string: uploadURLString) else {
            throw TranscriptionError.invalidResponse("Missing X-Goog-Upload-URL header.")
        }

        var uploadRequest = URLRequest(url: uploadURL)
        uploadRequest.httpMethod = "POST"
        uploadRequest.timeoutInterval = 180
        uploadRequest.setValue(String(data.count), forHTTPHeaderField: "Content-Length")
        uploadRequest.setValue("0", forHTTPHeaderField: "X-Goog-Upload-Offset")
        uploadRequest.setValue("upload, finalize", forHTTPHeaderField: "X-Goog-Upload-Command")
        uploadRequest.httpBody = data

        let (uploadData, _) = try await client.send(uploadRequest, modelIDForErrors: "files")
        guard let envelope = try? JSONDecoder().decode(UploadedFileEnvelope.self, from: uploadData) else {
            throw TranscriptionError.invalidResponse("Could not parse uploaded file metadata.")
        }
        return envelope.file
    }
}

private struct UploadedGeminiFile: Decodable, Sendable {
    let name: String
    let uri: String
}

private struct UploadedFileEnvelope: Decodable {
    let file: UploadedGeminiFile
}
