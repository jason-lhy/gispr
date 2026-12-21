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
        modelID: String,
        apiKey: String
    ) async throws -> String
}

public struct GeminiMeetingService: MeetingAIService {
    public static let baseModelsEndpoint = "https://generativelanguage.googleapis.com/v1beta/models"
    public static let uploadFilesEndpoint = "https://generativelanguage.googleapis.com/upload/v1beta/files"
    public static let filesAPIBase = "https://generativelanguage.googleapis.com/v1beta"

    private let transport: HTTPTransport
    private let inlineByteThreshold: Int

    public init(
        transport: @escaping HTTPTransport = { request in
            try await URLSession.shared.data(for: request)
        },
        inlineByteThreshold: Int = 4 * 1024 * 1024
    ) {
        self.transport = transport
        self.inlineByteThreshold = inlineByteThreshold
    }

    public func transcribeChunk(
        fileURL: URL,
        modelID: String,
        customVocabulary: [String],
        apiKey: String
    ) async throws -> String {
        let trimmedKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedKey.isEmpty else {
            throw TranscriptionError.missingAPIKey
        }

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
                let transport = self.transport
                Task {
                    await Self.deleteUploadedFile(name: name, apiKey: key, transport: transport)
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

        let text = try await generateContent(modelID: cleanModelID, body: body, apiKey: trimmedKey)
        return TextPostProcessor.clean(text)
    }

    public func summarizeMeeting(
        title: String,
        transcript: String,
        modelID: String,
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

        let systemPrompt = """
        You write concise, factual meeting notes in Markdown.
        Match the primary language of the transcript (Chinese, English, or bilingual).
        Use these headings only when relevant:
        ### Summary
        ### Key Decisions
        ### Action Items
        ### Open Questions
        Use Markdown task checkboxes (`- [ ]`) for action items and include owners or due dates only if stated in the transcript.
        Do not invent facts or omit concrete commitments.
        """

        let body: [String: Any] = [
            "systemInstruction": [
                "parts": [["text": systemPrompt]],
            ],
            "contents": [
                [
                    "parts": [
                        ["text": "Meeting title: \(title)\n\nTranscript:\n\(cleanTranscript)"],
                    ],
                ],
            ],
            "generationConfig": [
                "temperature": 0.2,
            ],
        ]

        let text = try await generateContent(
            modelID: modelID.trimmingCharacters(in: .whitespacesAndNewlines),
            body: body,
            apiKey: trimmedKey
        )
        return TextPostProcessor.clean(text)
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

        let (startData, startResponse) = try await performTransport(startRequest)
        guard let startHTTP = startResponse as? HTTPURLResponse else {
            throw TranscriptionError.invalidResponse("Non-HTTP response starting upload.")
        }
        guard (200...299).contains(startHTTP.statusCode) else {
            throw mapHTTPError(statusCode: startHTTP.statusCode, data: startData, modelID: "files")
        }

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

        let (uploadData, uploadResponse) = try await performTransport(uploadRequest)
        guard let uploadHTTP = uploadResponse as? HTTPURLResponse else {
            throw TranscriptionError.invalidResponse("Non-HTTP response uploading audio.")
        }
        guard (200...299).contains(uploadHTTP.statusCode) else {
            throw mapHTTPError(statusCode: uploadHTTP.statusCode, data: uploadData, modelID: "files")
        }

        guard let envelope = try? JSONDecoder().decode(UploadedFileEnvelope.self, from: uploadData) else {
            throw TranscriptionError.invalidResponse("Could not parse uploaded file metadata.")
        }
        return envelope.file
    }

    private func generateContent(
        modelID: String,
        body: [String: Any],
        apiKey: String
    ) async throws -> String {
        let encodedModel = modelID.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? modelID
        guard let url = URL(string: "\(Self.baseModelsEndpoint)/\(encodedModel):generateContent") else {
            throw TranscriptionError.badRequest("Invalid model ID: \(modelID)")
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 180
        request.setValue(apiKey, forHTTPHeaderField: "x-goog-api-key")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await performTransport(request)
        guard let http = response as? HTTPURLResponse else {
            throw TranscriptionError.invalidResponse("Non-HTTP response received.")
        }
        guard (200...299).contains(http.statusCode) else {
            throw mapHTTPError(statusCode: http.statusCode, data: data, modelID: modelID)
        }

        guard let decoded = try? JSONDecoder().decode(MeetingGenerateContentResponse.self, from: data),
              let parts = decoded.candidates?.first?.content?.parts else {
            return ""
        }
        return parts.compactMap(\.text).joined()
    }

    private func performTransport(_ request: URLRequest) async throws -> (Data, URLResponse) {
        do {
            return try await transport(request)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw TranscriptionError.networkError(error.localizedDescription)
        }
    }

    private static func deleteUploadedFile(name: String, apiKey: String, transport: HTTPTransport) async {
        let cleanName = name.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard !cleanName.isEmpty, let url = URL(string: "\(filesAPIBase)/\(cleanName)") else {
            return
        }
        var request = URLRequest(url: url)
        request.httpMethod = "DELETE"
        request.timeoutInterval = 15
        request.setValue(apiKey, forHTTPHeaderField: "x-goog-api-key")
        _ = try? await transport(request)
    }

    private func mapHTTPError(statusCode: Int, data: Data, modelID: String) -> TranscriptionError {
        let message: String
        if let decoded = try? JSONDecoder().decode(MeetingErrorEnvelope.self, from: data) {
            message = decoded.error.message
        } else {
            message = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "HTTP \(statusCode)"
        }

        switch statusCode {
        case 401, 403: return .unauthorized(message)
        case 429: return .rateLimited(message)
        case 404: return .modelUnavailable(modelID: modelID, message: message)
        case 500...599: return .networkError(message)
        default: return .badRequest(message)
        }
    }
}

private struct UploadedGeminiFile: Decodable, Sendable {
    let name: String
    let uri: String
}

private struct UploadedFileEnvelope: Decodable {
    let file: UploadedGeminiFile
}

private struct MeetingGenerateContentResponse: Decodable {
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

private struct MeetingErrorEnvelope: Decodable {
    struct ErrorDetail: Decodable {
        let message: String
    }
    let error: ErrorDetail
}
