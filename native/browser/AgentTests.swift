import AppKit
import WebKit

// Run: swiftc -parse-as-library AgentTests.swift AshaAgent.swift -o /tmp/agent-tests && /tmp/agent-tests
@main struct AgentTests {
    static func main() {
        NSApplication.shared.setActivationPolicy(.prohibited)

        // HTTP: a request in pieces, then whole.
        let body = #"{"jsonrpc":"2.0","id":1,"method":"ping"}"#
        let raw = "POST /mcp HTTP/1.1\r\nHost: 127.0.0.1:47823\r\nAuthorization: Bearer secret\r\nContent-Length: \(body.utf8.count)\r\n\r\n" + body
        guard case .incomplete = AshaAgentHTTPRequest.parse(Data(raw.utf8).prefix(40)) else { fatalError("headers in pieces") }
        guard case .incomplete = AshaAgentHTTPRequest.parse(Data(raw.utf8).dropLast(3)) else { fatalError("body in pieces") }
        guard case let .request(request) = AshaAgentHTTPRequest.parse(Data(raw.utf8)) else { fatalError("whole request") }
        precondition(request.method == "POST" && request.path == "/mcp" && String(decoding: request.body, as: UTF8.self) == body)
        precondition(request.refusal(token: "secret") == nil)
        precondition(request.refusal(token: "other") == 401, "a wrong token is refused")
        var fromPage = request; fromPage.headers["origin"] = "https://evil.example"
        precondition(fromPage.refusal(token: "secret") == 403, "requests from web pages are refused")
        var rebound = request; rebound.headers["host"] = "evil.example:47823"
        precondition(rebound.refusal(token: "secret") == 403, "another host name is refused")
        var get = request; get.method = "GET"
        precondition(get.refusal(token: "secret") == 405)
        var noToken = request; noToken.headers["authorization"] = nil
        precondition(noToken.refusal(token: "secret") == 401)
        guard case .invalid = AshaAgentHTTPRequest.parse(Data("POST /mcp HTTP/1.1\r\nContent-Length: 99999999\r\n\r\n".utf8)) else { fatalError("too large") }
        precondition(ashaConstantTimeEqual("abc", "abc") && !ashaConstantTimeEqual("abc", "abd") && !ashaConstantTimeEqual("ab", "abc"))

        // JSON-RPC.
        func rpc(_ json: String, call: @escaping (String, [String: Any], @escaping (AshaAgentReply) -> Void) -> Void = { _, _, reply in reply(.text("ok")) }) -> [String: Any]? {
            var out: Data?? = .none
            AshaMCP.handle(Data(json.utf8), call: call) { out = .some($0) }
            guard case let .some(data) = out else { fatalError("no answer for \(json)") }
            return data.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
        }
        let initialized = rpc(#"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-03-26"}}"#)
        let result = initialized?["result"] as? [String: Any]
        precondition(result?["protocolVersion"] as? String == "2025-03-26")
        precondition((result?["serverInfo"] as? [String: Any])?["name"] as? String == "asha")
        precondition(rpc(#"{"jsonrpc":"2.0","method":"notifications/initialized"}"#) == nil, "notifications get no answer")
        let listed = (rpc(#"{"jsonrpc":"2.0","id":"a","method":"tools/list"}"#)?["result"] as? [String: Any])?["tools"] as? [[String: Any]]
        precondition(listed?.count == AshaMCP.tools.count && listed?.contains { $0["name"] as? String == "read_page" } == true)
        var called: (String, [String: Any])?
        let clicked = rpc(#"{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"click","arguments":{"element":3}}}"#) { name, arguments, reply in
            called = (name, arguments)
            reply(AshaAgentReply(content: [.text("Done."), .png(Data([1, 2]))]))
        }
        precondition(called?.0 == "click" && called?.1["element"] as? Int == 3)
        let content = (clicked?["result"] as? [String: Any])?["content"] as? [[String: Any]]
        precondition(content?.first?["text"] as? String == "Done." && content?.last?["data"] as? String == "AQI=" && content?.last?["mimeType"] as? String == "image/png")
        precondition((rpc(#"{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"rm_rf"}}"#)?["error"] as? [String: Any])?["code"] as? Int == -32602)
        precondition((rpc(#"{"jsonrpc":"2.0","id":4,"method":"nope"}"#)?["error"] as? [String: Any])?["code"] as? Int == -32601)
        precondition((rpc("not json")?["error"] as? [String: Any])?["code"] as? Int == -32700)

        // Commands for agents quote the path.
        precondition(AshaAgentServer.shellQuoted("/a b/it's") == #"'/a b/it'\''s'"#)

        // The page scripts, in a real page.
        let web = WKWebView(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
        let delegate = LoadDelegate()
        web.navigationDelegate = delegate
        web.loadHTMLString("""
        <form onsubmit="event.preventDefault(); document.title = 'sent ' + this.q.value">
          <label>Search <input name="q" placeholder="Words"></label>
          <input type="password" value="hunter2">
          <select name="size"><option>Small</option><option>Large</option></select>
          <button type="button" onclick="this.textContent = 'Pressed'">Press me</button>
          <a href="/next">Next page</a>
          <div style="display:none"><button>Hidden</button></div>
        </form>
        <p>Plain text here.</p>
        """, baseURL: URL(string: "https://example.com/"))
        wait { delegate.loaded }
        func run(_ script: String) -> [String: Any] {
            var value: [String: Any]?
            var done = false
            web.callAsyncJavaScript("return " + script, arguments: [:], in: nil, in: .page) { result in
                if case let .success(object) = result { value = object as? [String: Any] }
                if case let .failure(error) = result { fatalError("\(error)") }
                done = true
            }
            wait { done }
            return value ?? [:]
        }
        let page = run(AshaAgentScripts.read(maxText: 20_000))
        let controls = page["controls"] as? String ?? ""
        precondition(controls.contains(#"[1] text field "Search" placeholder "Words""#), controls)
        precondition(controls.contains("password field (filled)") && !controls.contains("hunter2"), "passwords are never read out")
        precondition(controls.contains(#"list "Small" of: Small | Large"#) && controls.contains(#"button "Press me""#), controls)
        precondition(controls.contains(#"link "Next page" -> /next"#) && !controls.contains("Hidden"))
        precondition((page["text"] as? String)?.contains("Plain text here.") == true)
        let text = ashaAgentPageText(page, tab: "abcd1234")
        precondition(text.contains("Tab: abcd1234") && text.contains("Controls (numbers for click and type):"))

        precondition(run(AshaAgentScripts.click(4))["ok"] as? Bool == true)
        precondition(run(#"({ text: document.querySelector('button').textContent })"#)["text"] as? String == "Pressed")
        precondition(run(AshaAgentScripts.type(3, text: "large", submit: false))["ok"] as? Bool == true)
        precondition(run(#"({ size: document.querySelector('select').value })"#)["size"] as? String == "Large")
        precondition(run(AshaAgentScripts.type(1, text: "cats \"and\" 'dogs'", submit: true))["ok"] as? Bool == true)
        precondition(run(#"({ title: document.title })"#)["title"] as? String == "sent cats \"and\" 'dogs'", "typing then Return submits the form")
        precondition((run(AshaAgentScripts.click(99))["error"] as? String)?.contains("Read the page again") == true)
        precondition(run(AshaAgentScripts.scroll(direction: "down", element: nil))["ok"] as? Bool == true)
        print("agent: ok")
    }

    static func wait(_ condition: () -> Bool) {
        let deadline = Date().addingTimeInterval(10)
        while !condition() {
            precondition(Date() < deadline, "timed out")
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        }
    }
}

final class LoadDelegate: NSObject, WKNavigationDelegate {
    var loaded = false
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { loaded = true }
}
