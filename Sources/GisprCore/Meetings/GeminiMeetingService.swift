import Foundation

public enum MeetingAudioTrackRole: String, Sendable {
    case microphone
    case systemAudio
}

public struct MeetingTrackTranscriptionHint: Sendable {
    public let role: MeetingAudioTrackRole
    public let customVocabulary: [String]
    public let expectedRemoteParticipantCount: Int?
    public let attendeeNames: [String]
    public let trackDurationSeconds: TimeInterval

    public init(
        role: MeetingAudioTrackRole,
        customVocabulary: [String] = [],
        expectedRemoteParticipantCount: Int? = nil,
        attendeeNames: [String] = [],
        trackDurationSeconds: TimeInterval = 0
    ) {
        self.role = role
        self.customVocabulary = customVocabulary
        self.expectedRemoteParticipantCount = expectedRemoteParticipantCount
        self.attendeeNames = attendeeNames
        self.trackDurationSeconds = trackDurationSeconds
    }
}

public protocol MeetingAIService: Sendable {
    func transcribeChunk(
        fileURL: URL,
        modelID: String,
        customVocabulary: [String],
        apiKey: String
    ) async throws -> String

    func transcribeTrackSegments(
        fileURL: URL,
        mimeType: String,
        modelID: String,
        hint: MeetingTrackTranscriptionHint,
        apiKey: String
    ) async throws -> [MeetingTranscriptSegment]

    func summarizeMeeting(
        title: String,
        transcript: String,
        template: MeetingSummaryTemplate,
        context: MeetingContextHint?,
        modelID: String,
        apiKey: String
    ) async throws -> String

    func summarizeMeetingStreaming(
        title: String,
        transcript: String,
        template: MeetingSummaryTemplate,
        context: MeetingContextHint?,
        modelID: String,
        apiKey: String,
        onDelta: @escaping @Sendable (String) async -> Void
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
    func transcribeTrackSegments(
        fileURL: URL,
        mimeType: String,
        modelID: String,
        hint: MeetingTrackTranscriptionHint,
        apiKey: String
    ) async throws -> [MeetingTranscriptSegment] {
        let text = try await transcribeChunk(
            fileURL: fileURL,
            modelID: modelID,
            customVocabulary: hint.customVocabulary,
            apiKey: apiKey
        )
        let cleaned = TextPostProcessor.clean(text)
        guard !cleaned.isEmpty else { return [] }
        let speaker = hint.role == .microphone ? "Me" : "Speaker 1"
        let source: MeetingSpeakerSource = hint.role == .microphone ? .me : .remote
        return [
            MeetingTranscriptSegment(
                startSeconds: 0,
                endSeconds: max(0, hint.trackDurationSeconds),
                speakerKey: speaker,
                source: source,
                text: cleaned
            ),
        ]
    }

    func summarizeMeetingStreaming(
        title: String,
        transcript: String,
        template: MeetingSummaryTemplate,
        context: MeetingContextHint?,
        modelID: String,
        apiKey: String,
        onDelta: @escaping @Sendable (String) async -> Void
    ) async throws -> String {
        let summary = try await summarizeMeeting(
            title: title,
            transcript: transcript,
            template: template,
            context: context,
            modelID: modelID,
            apiKey: apiKey
        )
        if !summary.isEmpty {
            await onDelta(summary)
        }
        return summary
    }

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

    public func transcribeTrackSegments(
        fileURL: URL,
        mimeType: String,
        modelID: String,
        hint: MeetingTrackTranscriptionHint,
        apiKey: String
    ) async throws -> [MeetingTranscriptSegment] {
        let trimmedKey = try GeminiClient.trimmedAPIKey(apiKey)
        let audioData = try Data(contentsOf: fileURL)
        guard audioData.count > 44 else {
            throw TranscriptionError.emptyTranscript
        }

        let rawModelID = modelID.trimmingCharacters(in: .whitespacesAndNewlines)
        let effectiveModelID = GeminiModelPreset.usesDedicatedTranscribeConfig(forModelID: rawModelID)
            ? GeminiModelPreset.flash38.defaultModelID
            : rawModelID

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
                mimeType: mimeType,
                apiKey: trimmedKey
            )
            uploadedFile = file
            audioPart = [
                "fileData": [
                    "mimeType": mimeType,
                    "fileUri": file.uri,
                ],
            ]
        } else {
            audioPart = [
                "inlineData": [
                    "mimeType": mimeType,
                    "data": audioData.base64EncodedString(),
                ],
            ]
        }

        let vocab = AppSettings.normalizeVocabulary(hint.customVocabulary + hint.attendeeNames)
        let durationNote = hint.trackDurationSeconds > 0
            ? String(format: "Total audio duration is approximately %.1f seconds.", hint.trackDurationSeconds)
            : ""

        var systemLines: [String] = []
        let userPrompt: String
        switch hint.role {
        case .microphone:
            systemLines.append("You are a precise meeting transcriber for a single-speaker local microphone track.")
            systemLines.append("Transcribe faithfully in the original language, including mixed Chinese and English. Do not translate.")
            systemLines.append("Always set \"speaker\" to \"Me\" for every segment.")
            systemLines.append("Provide accurate \"startSeconds\" and \"endSeconds\" relative to the start of this audio file.")
            systemLines.append("Ignore silence, keyboard clicks, breathing, or very faint background audio bleed.")
            systemLines.append("Add natural punctuation. If there is no clear speech, return {\"segments\": []}.")
            if !durationNote.isEmpty { systemLines.append(durationNote) }
            if !vocab.isEmpty { systemLines.append("Preferred terms: \(vocab.joined(separator: ", ")).") }
            userPrompt = "Return timestamped transcript segments for the local speaker (Me)."

        case .systemAudio:
            systemLines.append("You are a precise meeting transcriber and speaker diarizer for a remote-participants-only audio track.")
            systemLines.append("The local user is recorded on a separate track and is NOT in this audio.")
            systemLines.append("Transcribe faithfully in the original language, including mixed Chinese and English. Do not translate.")
            systemLines.append("Separate distinct voices consistently from the beginning to the end of the entire recording using \"Speaker 1\", \"Speaker 2\", \"Speaker 3\", etc.")
            systemLines.append("Keep the exact same speaker label for the same voice throughout the whole audio.")
            if let count = hint.expectedRemoteParticipantCount, count > 0 {
                systemLines.append("Expected remote participants: approximately \(count).")
            }
            if !hint.attendeeNames.isEmpty {
                systemLines.append("Known participant names for spelling accuracy (do not guess names unless unambiguously spoken): \(hint.attendeeNames.joined(separator: ", ")).")
            }
            systemLines.append("Provide accurate \"startSeconds\" and \"endSeconds\" relative to the start of this audio file.")
            systemLines.append("Add natural punctuation. If there is only silence or noise, return {\"segments\": []}.")
            if !durationNote.isEmpty { systemLines.append(durationNote) }
            if !vocab.isEmpty { systemLines.append("Preferred terms: \(vocab.joined(separator: ", ")).") }
            userPrompt = "Return timestamped, speaker-diarized transcript segments for the remote participants."
        }

        let responseSchema: [String: Any] = [
            "type": "OBJECT",
            "properties": [
                "segments": [
                    "type": "ARRAY",
                    "items": [
                        "type": "OBJECT",
                        "properties": [
                            "startSeconds": ["type": "NUMBER"],
                            "endSeconds": ["type": "NUMBER"],
                            "speaker": ["type": "STRING"],
                            "text": ["type": "STRING"],
                        ],
                        "required": ["startSeconds", "endSeconds", "speaker", "text"],
                    ],
                ],
            ],
            "required": ["segments"],
        ]

        let body: [String: Any] = [
            "systemInstruction": [
                "parts": [["text": systemLines.joined(separator: "\n")]],
            ],
            "contents": [
                [
                    "parts": [
                        audioPart,
                        ["text": userPrompt],
                    ],
                ],
            ],
            "generationConfig": [
                "temperature": 0.0,
                "responseMimeType": "application/json",
                "responseSchema": responseSchema,
            ],
        ]

        let text = try await client.generateContent(
            modelID: effectiveModelID,
            body: body,
            apiKey: trimmedKey,
            timeout: 300
        )

        return Self.decodeTrackSegments(from: text, role: hint.role)
    }

    static func decodeTrackSegments(from rawText: String, role: MeetingAudioTrackRole) -> [MeetingTranscriptSegment] {
        let stripped = stripMarkdownCodeFence(rawText)
        guard let data = stripped.data(using: .utf8),
              let envelope = try? JSONDecoder().decode(SegmentEnvelope.self, from: data) else {
            let fallback = TextPostProcessor.clean(rawText)
            guard !fallback.isEmpty else { return [] }
            let speaker = role == .microphone ? "Me" : "Speaker 1"
            let source: MeetingSpeakerSource = role == .microphone ? .me : .remote
            return [
                MeetingTranscriptSegment(
                    startSeconds: 0,
                    endSeconds: 0,
                    speakerKey: speaker,
                    source: source,
                    text: fallback
                ),
            ]
        }

        return envelope.segments.compactMap { item in
            let cleaned = TextPostProcessor.clean(item.text)
            guard !cleaned.isEmpty else { return nil }
            let start = max(0, item.startSeconds)
            let end = max(start, item.endSeconds)
            let normalizedSpeaker: String
            let source: MeetingSpeakerSource
            switch role {
            case .microphone:
                normalizedSpeaker = "Me"
                source = .me
            case .systemAudio:
                let trimmed = item.speaker.trimmingCharacters(in: .whitespacesAndNewlines)
                if trimmed.isEmpty || trimmed.lowercased() == "me" || trimmed == "我" {
                    normalizedSpeaker = "Speaker 1"
                } else {
                    normalizedSpeaker = trimmed
                }
                source = .remote
            }
            return MeetingTranscriptSegment(
                startSeconds: start,
                endSeconds: end,
                speakerKey: normalizedSpeaker,
                source: source,
                text: cleaned
            )
        }
    }

    private static func stripMarkdownCodeFence(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("```") else { return trimmed }
        var lines = trimmed.components(separatedBy: "\n")
        if !lines.isEmpty { lines.removeFirst() }
        if let last = lines.last, last.trimmingCharacters(in: .whitespaces).hasPrefix("```") {
            lines.removeLast()
        }
        return lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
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
        let body = try buildSummarizeBody(
            title: title,
            transcript: transcript,
            template: template,
            context: context
        )

        let text = try await client.generateContent(
            modelID: modelID,
            body: body,
            apiKey: trimmedKey,
            timeout: 180
        )
        return TextPostProcessor.clean(text)
    }

    public func summarizeMeetingStreaming(
        title: String,
        transcript: String,
        template: MeetingSummaryTemplate = .general,
        context: MeetingContextHint? = nil,
        modelID: String,
        apiKey: String,
        onDelta: @escaping @Sendable (String) async -> Void
    ) async throws -> String {
        let trimmedKey = try GeminiClient.trimmedAPIKey(apiKey)
        let body = try buildSummarizeBody(
            title: title,
            transcript: transcript,
            template: template,
            context: context
        )

        let text = try await client.streamGenerateContent(
            modelID: modelID,
            body: body,
            apiKey: trimmedKey,
            timeout: 180,
            onDelta: onDelta
        )
        return TextPostProcessor.clean(text)
    }

    private func buildSummarizeBody(
        title: String,
        transcript: String,
        template: MeetingSummaryTemplate,
        context: MeetingContextHint?
    ) throws -> [String: Any] {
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

        return [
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

private struct SegmentEnvelope: Decodable {
    let segments: [RawTranscriptSegment]
}

private struct RawTranscriptSegment: Decodable {
    let startSeconds: TimeInterval
    let endSeconds: TimeInterval
    let speaker: String
    let text: String

    private enum CodingKeys: String, CodingKey {
        case startSeconds
        case endSeconds
        case speaker
        case text
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.startSeconds = Self.decodeTimestamp(from: container, key: .startSeconds)
        self.endSeconds = Self.decodeTimestamp(from: container, key: .endSeconds)
        self.speaker = (try? container.decode(String.self, forKey: .speaker)) ?? ""
        self.text = (try? container.decode(String.self, forKey: .text)) ?? ""
    }

    private static func decodeTimestamp(from container: KeyedDecodingContainer<CodingKeys>, key: CodingKeys) -> TimeInterval {
        if let number = try? container.decode(Double.self, forKey: key) {
            return max(0, number)
        }
        if let text = try? container.decode(String.self, forKey: key) {
            return parseTimestampString(text)
        }
        return 0
    }

    private static func parseTimestampString(_ raw: String) -> TimeInterval {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let direct = Double(trimmed) {
            return max(0, direct)
        }
        let parts = trimmed.split(separator: ":").compactMap { Double($0) }
        if parts.count == 2 {
            return max(0, parts[0] * 60 + parts[1])
        }
        if parts.count == 3 {
            return max(0, parts[0] * 3600 + parts[1] * 60 + parts[2])
        }
        return 0
    }
}
