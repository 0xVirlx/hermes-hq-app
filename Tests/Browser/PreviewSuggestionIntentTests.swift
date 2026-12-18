import Foundation
import Testing
@testable import HermesHQNative

@MainActor
struct PreviewSuggestionIntentTests {
    private func suggestions(_ tool: String = "terminal", args: [String: JSONValue] = [:],
                             result: JSONValue) -> [PreviewSuggestion] {
        ToolPresentation.detail(args: args, argsText: nil, result: result, isError: false,
                                inlineDiff: nil, payloadRef: nil, toolName: tool).previewSuggestions
    }

    @Test func printedCDPExampleDoesNotSuggestAPreview() {
        #expect(suggestions(args: ["command": "printf '%s\\n' 'http://127.0.0.1:9222/json/new?https://example.com'"],
                            result: ["output": "http://127.0.0.1:9222/json/new?https://example.com", "exit_code": 0]).isEmpty)
    }

    @Test(arguments: ["terminal", "execute_code", "process", "process_manage"])
    func passiveOutputDoesNotEstablishPreviewIntent(_ tool: String) {
        #expect(suggestions(tool, result: ["output": "README example: http://localhost:5173/\nhttp://localhost:3000/index.html"])
            .isEmpty)
        #expect(suggestions(tool, result: ["url": "http://localhost:5173/"]).isEmpty)
    }

    @Test func printedServerDocumentationIsNotAServerStart() {
        #expect(suggestions(args: ["command": "printf '%s\\n' 'Local: http://localhost:5173'"],
                            result: ["output": "Local: http://localhost:5173"]).isEmpty)
        #expect(suggestions("execute_code", args: ["code": "print('Local: http://localhost:5173')"],
                            result: ["output": "Local: http://localhost:5173"]).isEmpty)
    }

    @Test(arguments: ["printf '%s' '; npm run dev'", "printf 'hello\\nnpm run dev'", "cat <<EOF\nnpm run dev\nEOF",
                      "echo x # npm run dev", "printf '%s' \\; npm run dev"])
    func quotedServerCommandsDoNotEstablishIntent(_ command: String) {
        #expect(suggestions(args: ["command": .string(command)], result: ["output": "Local: http://localhost:5173"]).isEmpty)
    }

    @Test func devServerOnlySuggestsItsAnnouncedAddress() {
        #expect(suggestions(args: ["command": "npm run dev", "background": true], result: ["output": """
            > vite
            VITE ready in 123 ms
              ➜  Local:   http://localhost:5173/
            Documentation: http://localhost:9999/example
            """] ) == [.web("http://localhost:5173/")])
    }

    @Test func processPollCanReportAServerAnnouncement() {
        #expect(suggestions("process_manage", args: ["action": "poll", "session_id": "server"],
                            result: ["output": "Listening on http://127.0.0.1:8000/"])
            == [.web("http://127.0.0.1:8000/")])
    }

    @Test(arguments: ["http://127.0.0.1:9222/json/new?https://example.com", "http://localhost:9222/",
                      "http://[::1]:9333/json", "http://localhost:9333/json/list", "http://localhost:9333/devtools/page/123",
                      "http://localhost:9333/%6ason/list", "http://localhost:9333/other/../devtools/page/123"])
    func browserControlEndpointsNeverSuggest(_ address: String) {
        #expect(suggestions("desktop_preview", args: ["action": "open", "url": .string(address)],
                            result: ["success": true]).isEmpty)
        #expect(suggestions("dev_server", result: ["url": .string(address)]).isEmpty)
        #expect(suggestions(args: ["command": "npm run dev"], result: ["output": .string("Local: \(address)")]).isEmpty)
    }

    @Test func explicitDesktopOpenStillSuggests() {
        #expect(suggestions("desktop_preview", args: ["action": "open", "url": "http://localhost:5173/report?view=1#top"],
                            result: ["success": true]) == [.web("http://localhost:5173/report?view=1#top")])
    }

    @Test func unreachableNoticeDoesNotClaimNavigation() {
        #expect(PreviewTarget.unreachableNotice("http://localhost:5173/", bot: "Hermes")
            == "This address, http://localhost:5173/, is on Hermes’s computer. It can’t be shown on this \(DeviceWord.name).")
    }
}
