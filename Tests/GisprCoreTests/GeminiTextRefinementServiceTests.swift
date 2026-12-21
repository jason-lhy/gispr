import Foundation
import Testing
@testable import GisprCore

struct GeminiTextRefinementServiceTests {
    @Test func commandModeIncludesSelectedTextAndReturnsReplacement() async throws {
        let recorder = RequestRecorder()
        let service = GeminiTextRefinementService(modelID: "gemini-3.5-flash-lite") { request in
            recorder.record(request)
            let responseJSON: [String: Any] = [
                "candidates": [
                    ["content": ["parts": [["text": "Please review this by Friday."]]]]
                ]
            ]
            let data = try JSONSerialization.data(withJSONObject: responseJSON)
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (data, response)
        }

        let output = try await service.refine(
            transcript: "翻成更礼貌的英文",
            selectedText: "周五前看一下",
            appStyle: .document,
            vocabulary: ["Gispr"],
            apiKey: "test-key"
        )

        #expect(output == "Please review this by Friday.")
        let bodyString = String(data: recorder.lastRequest?.httpBody ?? Data(), encoding: .utf8) ?? ""
        #expect(bodyString.contains("<selected_text>"))
        #expect(bodyString.contains("周五前看一下"))
        #expect(bodyString.contains("翻成更礼貌的英文"))
        #expect(bodyString.contains("Gispr"))
    }

    @Test func polishModeSendsAppStyleGuidanceAndCleansResult() async throws {
        let recorder = RequestRecorder()
        let service = GeminiTextRefinementService(modelID: "gemini-3.5-flash-lite") { request in
            recorder.record(request)
            let responseJSON: [String: Any] = [
                "candidates": [
                    ["content": ["parts": [["text": "```\n明天四点开会\n```"]]]]
                ]
            ]
            let data = try JSONSerialization.data(withJSONObject: responseJSON)
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (data, response)
        }

        let output = try await service.refine(
            transcript: "嗯明天三点不对改四点开会",
            selectedText: nil,
            appStyle: .chat,
            vocabulary: [],
            apiKey: "test-key"
        )

        #expect(output == "明天四点开会")
        let bodyString = String(data: recorder.lastRequest?.httpBody ?? Data(), encoding: .utf8) ?? ""
        #expect(!bodyString.contains("<selected_text>"))
        #expect(bodyString.contains("Casual chat message"))
    }

    @Test func classifiesBundleIdentifiersIntoStyles() {
        #expect(AppContextStyle.classify(bundleIdentifier: "com.tinyspeck.slackmacgap") == .chat)
        #expect(AppContextStyle.classify(bundleIdentifier: "com.tencent.xinWeChat") == .chat)
        #expect(AppContextStyle.classify(bundleIdentifier: "com.todesktop.230313mzl4w4u92") == .code)
        #expect(AppContextStyle.classify(bundleIdentifier: "com.jetbrains.intellij") == .code)
        #expect(AppContextStyle.classify(bundleIdentifier: "com.linear") == .document)
        #expect(AppContextStyle.classify(bundleIdentifier: "com.unknown.app") == .neutral)
    }
}

private final class RequestRecorder: @unchecked Sendable {
    var lastRequest: URLRequest?
    func record(_ request: URLRequest) {
        lastRequest = request
    }
}
