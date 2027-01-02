import AppKit
import NaturalLanguage

// Run: swiftc -parse-as-library ChatTests.swift AshaChat.swift AshaAgent.swift AshaLocalization.swift -o /tmp/chat-tests && /tmp/chat-tests
// The parsers only: lines as Claude Code and Codex print them.
@main struct ChatTests {
    static func main() {
        let claude = AshaChatParser.claude
        precondition(claude(#"{"type":"system","subtype":"init","session_id":"abc"}"#) == [.session("abc")])
        precondition(claude(#"{"type":"system","subtype":"hook_started"}"#).isEmpty)
        precondition(claude(#"{"type":"stream_event","event":{"type":"content_block_delta","index":0,"delta":{"type":"text_delta","text":"при"}}}"#) == [.text("при")])
        precondition(claude(#"{"type":"stream_event","event":{"type":"content_block_start","index":1,"content_block":{"type":"tool_use","name":"mcp__asha__read_page"}}}"#) == [.step("read_page")])
        precondition(claude(#"{"type":"stream_event","event":{"type":"content_block_start","index":2,"content_block":{"type":"text"}}}"#) == [.text("\n\n")])
        precondition(claude(#"{"type":"stream_event","event":{"type":"content_block_start","index":0,"content_block":{"type":"text"}}}"#).isEmpty)
        precondition(claude(#"{"type":"result","subtype":"success","is_error":false,"result":"привет"}"#) == [.done])
        precondition(claude(#"{"type":"result","subtype":"error_during_execution","is_error":true,"errors":["boom"]}"#) == [.failure("boom")])
        precondition(claude("not json").isEmpty)
        precondition(claude(#"{"type":"stream_event","event":{"type":"content_block_start","index":0,"content_block":{"type":"tool_use","name":"ToolSearch"}}}"#).isEmpty, "the agent's own tools aren't steps")
        precondition(AshaChatParser.plain("Это **«Example»**.\n## Итог\nok") == "Это «Example».\nИтог\nok")

        let codex = AshaChatParser.codex
        precondition(codex(#"{"type":"thread.started","thread_id":"t1"}"#) == [.session("t1")])
        precondition(codex(#"{"type":"item.completed","item":{"id":"item_0","type":"error","message":"Model metadata not found"}}"#).isEmpty, "warnings aren't failures")
        precondition(codex(#"{"type":"item.started","item":{"type":"mcp_tool_call","server":"asha","tool":"click"}}"#) == [.step("click")])
        precondition(codex(#"{"type":"item.completed","item":{"type":"agent_message","text":"Готово"}}"#) == [.text("Готово\n\n")])
        precondition(codex(#"{"type":"turn.completed","usage":{}}"#) == [.done])
        let failed = #"{"type":"turn.failed","error":{"message":"{\"type\":\"error\",\"status\":400,\"error\":{\"type\":\"invalid_request_error\",\"message\":\"The model is not supported.\"}}"}}"#
        precondition(codex(failed) == [.failure("The model is not supported.")], "\(codex(failed))")

        precondition(AshaChatParser.stepTitle("read_page") == "Reading the page")
        precondition(ashaChatInstructions(tab: "ab12 “Mail”").contains("The tab in front is ab12"))
        // The APIs: a Claude turn with thinking, text and a tool call.
        func json(_ text: String) -> [String: Any] { try! JSONSerialization.jsonObject(with: Data(text.utf8)) as! [String: Any] }
        let claudeTurn = AshaAPIFormat.parseAnthropic(json(#"{"content":[{"type":"thinking","thinking":"","signature":"s"},{"type":"text","text":"Читаю."},{"type":"tool_use","id":"t1","name":"read_page","input":{"max_text":100}}],"stop_reason":"tool_use"}"#))
        guard case let .answer(texts, calls, assistant, more) = claudeTurn else { preconditionFailure("claude turn") }
        precondition(texts == ["Читаю."] && more && calls.count == 1 && calls[0].name == "read_page" && calls[0].input["max_text"] as? Int == 100)
        precondition((assistant["content"] as? [[String: Any]])?.count == 3, "thinking goes back unchanged")
        guard case .failure = AshaAPIFormat.parseAnthropic(json(#"{"content":[],"stop_reason":"refusal"}"#)) else { preconditionFailure("refusal") }
        guard case let .failure(message) = AshaAPIFormat.parseAnthropic(json(#"{"type":"error","error":{"type":"authentication_error","message":"invalid x-api-key"}}"#)), message == "invalid x-api-key" else { preconditionFailure("error") }
        guard case let .answer(_, _, _, done) = AshaAPIFormat.parseAnthropic(json(#"{"content":[{"type":"text","text":"ok"}],"stop_reason":"end_turn"}"#)), !done else { preconditionFailure("end") }
        let result = AshaAPIFormat.anthropicResult("t1", AshaAgentReply(content: [.text("a"), .png(Data([1]))]))
        precondition(result["tool_use_id"] as? String == "t1" && (result["content"] as? [[String: Any]])?.last?["type"] as? String == "image")

        // OpenAI-compatible, as Ollama answers: arguments as a string or an object.
        let openTurn = AshaAPIFormat.parseOpenAI(json(#"{"choices":[{"message":{"role":"assistant","content":"","tool_calls":[{"id":"c1","type":"function","function":{"name":"click","arguments":"{\"number\":3}"}},{"id":"c2","type":"function","function":{"name":"list_tabs","arguments":{}}}]},"finish_reason":"tool_calls"}]}"#))
        guard case let .answer(openTexts, openCalls, openAssistant, openMore) = openTurn else { preconditionFailure("openai turn") }
        precondition(openTexts.isEmpty && openMore && openCalls.map(\.name) == ["click", "list_tabs"] && openCalls[0].input["number"] as? Int == 3)
        precondition(openAssistant["tool_calls"] != nil)
        let toolMessage = AshaAPIFormat.openAIResult("c1", AshaAgentReply(content: [.png(Data([1]))], isError: false))
        precondition(toolMessage["role"] as? String == "tool" && (toolMessage["content"] as? String)?.contains("read_page") == true)
        precondition(AshaAPIFormat.anthropicTools().count == AshaMCP.tools.count && AshaAPIFormat.openAITools().first?["type"] as? String == "function")
        precondition(AshaChatBackend.anthropic.provider == .anthropic && AshaChatBackend.claude.provider == nil)

        // Full Control: the extra tools exist only while it is on.
        let wasOn = AshaAgentServer.fullControl
        AshaAgentServer.fullControl = false
        precondition(AshaMCP.tools.count == AshaMCP.pageTools.count && !AshaMCP.tools.contains { $0.name == "run_command" })
        AshaAgentServer.fullControl = true
        precondition(AshaMCP.tools.map(\.name).contains("run_command") && AshaAPIFormat.anthropicTools().count == AshaMCP.pageTools.count + AshaMCP.controlTools.count)
        AshaAgentServer.fullControl = wasOn

        // Memory and history, kept in a folder of their own.
        let support = FileManager.default.temporaryDirectory.appendingPathComponent("asha-chat-\(UUID().uuidString)")
        setenv("ASHA_SUPPORT_DIR", support.path, 1)
        precondition(AshaChatNotes.read().isEmpty)
        AshaChatNotes.remember("Пишет по-русски, коротко")
        AshaChatNotes.remember("пишет по-русски, коротко")
        AshaChatNotes.remember("Делает браузер Asha\nна Swift")
        precondition(AshaChatNotes.read() == "Пишет по-русски, коротко\nДелает браузер Asha на Swift", AshaChatNotes.read())
        for index in 0..<400 { AshaChatNotes.remember("Заметка номер \(index) с каким-то текстом") }
        precondition(AshaChatNotes.read().count <= AshaChatNotes.limit && AshaChatNotes.read().hasSuffix("399 с каким-то текстом"))
        precondition(ashaChatInstructions(tab: nil).contains("399 с каким-то текстом"))
        AshaChatNotes.forget()
        precondition(AshaChatNotes.read().isEmpty && !ashaChatInstructions(tab: nil).contains("remember about the user from"))

        precondition(AshaChatRecord.title(for: "привет что на странице") == "привет что на странице")
        let long = AshaChatRecord.title(for: "посмотри пожалуйста что на этой странице и найди мне самый дешёвый вариант доставки")
        precondition(long.hasSuffix("…") && long.count <= 49 && !long.contains("  "), long)
        var first = AshaChatRecord(backend: "claude", title: "один")
        first.turns = [AshaChatTurn(kind: .user, text: "привет"), AshaChatTurn(kind: .step, text: "Reading the page"), AshaChatTurn(kind: .answer, text: "ok")]
        first.session = "s1"
        AshaChatHistory.save(first)
        var second = AshaChatRecord(backend: "anthropic", title: "два")
        second.messages = try! JSONSerialization.data(withJSONObject: [["role": "user", "content": "hi"]])
        AshaChatHistory.save(second)
        precondition(AshaChatHistory.load().map(\.title) == ["два", "один"])
        first.title = "один, снова"
        AshaChatHistory.save(first)
        let loaded = AshaChatHistory.load()
        precondition(loaded.map(\.title) == ["один, снова", "два"] && loaded[0].turns == first.turns && loaded[0].session == "s1" && loaded[1].messages != nil)
        for index in 0..<60 { AshaChatHistory.save(AshaChatRecord(backend: "claude", title: "\(index)")) }
        precondition(AshaChatHistory.load().count == AshaChatHistory.keep)
        AshaChatHistory.forget()
        precondition(AshaChatHistory.load().isEmpty)

        // Attachments: copied in, referenced in the conversation, read in when sent.
        let source = support.appendingPathComponent("заметка.txt")
        try! "привет из файла".write(to: source, atomically: true, encoding: .utf8)
        let note = AshaChatAttachment.importing(source)!
        precondition(note.kind == .text && note.name == "заметка.txt" && note.url.deletingLastPathComponent().path == AshaChatAttachment.folder.path)
        let png = AshaChatAttachment.importing(png: Data([0x89, 0x50, 0x4E, 0x47]))!
        precondition(png.kind == .image("image/png") && png.name == "Image.png")
        precondition(AshaChatAttachment.kind(for: URL(fileURLWithPath: "/a/b.PDF")) == .pdf && AshaChatAttachment.kind(for: URL(fileURLWithPath: "/a/b.zip")) == .other)
        let blocks = AshaChatAttachment.anthropicContent("что тут?", [note, png]) as! [[String: Any]]
        precondition(blocks.count == 3 && (blocks[0]["text"] as! String).contains("привет из файла") && (blocks.last!["text"] as! String) == "что тут?")
        let stored = ((blocks[1]["source"] as! [String: Any])["data"] as! String)
        precondition(stored.hasPrefix(AshaChatAttachment.referencePrefix) && stored.count < 80)
        let sent = AshaChatAttachment.expand([["role": "user", "content": blocks]])
        let sentData = (((sent[0]["content"] as! [[String: Any]])[1]["source"] as! [String: Any])["data"] as! String)
        precondition(sentData == Data([0x89, 0x50, 0x4E, 0x47]).base64EncodedString(), sentData)
        let parts = AshaChatAttachment.openAIContent("что тут?", [png]) as! [[String: Any]]
        let url = ((AshaChatAttachment.expand([["content": parts]])[0]["content"] as! [[String: Any]])[0]["image_url"] as! [String: Any])["url"] as! String
        precondition(url == "data:image/png;base64," + Data([0x89, 0x50, 0x4E, 0x47]).base64EncodedString())
        precondition(AshaChatAttachment.anthropicContent("просто", []) as? String == "просто")
        precondition(AshaChatAttachment.agentPrompt("глянь", [note]).contains(note.url.path))
        try? FileManager.default.removeItem(at: support)

        // Voice: whole sentences are read as soon as they are written.
        precondition(AshaVoice.sentenceEnd(in: "Привет. Как де") == 7)
        precondition(AshaVoice.sentenceEnd(in: "Версия 1.5 вышла") == nil)
        precondition(AshaVoice.sentenceEnd(in: "Готово!") == nil)
        precondition(AshaVoice.sentenceEnd(in: "Готово! Дальше? Да") == 15)
        precondition(AshaVoice.speakable("**Жирно** и [ссылка](https://a.b) `код` — https://x.y/z\n- пункт") == "Жирно и ссылка код — \nпункт", AshaVoice.speakable("**Жирно** и [ссылка](https://a.b) `код` — https://x.y/z\n- пункт"))
        precondition(AshaVoice.pause(after: "Открой ютуб.") < AshaVoice.pause(after: "открой ютуб") && AshaVoice.pause(after: "открой ютуб") < AshaVoice.pause(after: "открой ютуб и"))
        precondition(AshaVoice.pause(after: "найди мне что-то, ") == AshaVoice.pause(after: "find something that"))
        UserDefaults.standard.removeObject(forKey: AshaVoice.savedKey)
        // Only a Mac that can recognise Russian speech picks Russian; GitHub's Mac can't.
        if AshaVoice.supported("ru") != nil {
            let russian = AshaVoice.guessLocale(from: ["открой ютубчик асмр", "это правда круто братан"])
            let heard = NLLanguageRecognizer(); heard.processString("открой ютубчик асмр\nэто правда круто братан")
            precondition(russian.language.languageCode?.identifier == "ru", "\(russian.identifier), the text reads as \(heard.languageHypotheses(withMaximum: 3))")
            precondition(AshaVoice.choices(around: russian).first?.language.languageCode?.identifier == "ru" && AshaVoice.choices(around: russian).count >= 2)
        } else {
            print("ChatTests: no Russian speech recognition on this Mac, Russian voice choice not checked")
        }
        precondition(AshaVoice.guessLocale(from: ["open youtube and find something calm to listen to"]).language.languageCode?.identifier == "en")
        var turn = AshaChatTurn(kind: .user, text: "a")
        turn.mark = 4
        let decoded = try! JSONDecoder().decode(AshaChatTurn.self, from: JSONEncoder().encode(turn))
        precondition(decoded.mark == 4 && (try! JSONDecoder().decode(AshaChatTurn.self, from: Data(#"{"kind":"user","text":"b"}"#.utf8))).mark == nil)

        print("chat: ok")
    }
}
