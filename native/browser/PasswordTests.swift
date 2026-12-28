import AppKit
import WebKit

// Runs with no window, no Dock icon and no focus.
private final class MemoryPasswords: AshaPasswordBackend {
    var items: [AshaSavedLogin: String] = [:]
    func logins() -> [AshaSavedLogin] { Array(items.keys) }
    func password(for login: AshaSavedLogin) -> String? { items[login] }
    func save(_ login: AshaSavedLogin, password: String) -> Bool { items[login] = password; return true }
    func remove(_ login: AshaSavedLogin) -> Bool { items[login] = nil; return true }
}

private final class Recorder: NSObject, WKScriptMessageHandler {
    var messages: [[String: Any]] = []
    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        if let body = message.body as? [String: Any] { messages.append(body) }
    }
}

@main struct PasswordTests {
    static func spin(_ seconds: TimeInterval) { RunLoop.main.run(until: Date().addingTimeInterval(seconds)) }

    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        testOriginsAndStore()
        testKeychainRoundTrip()
        testPageScript()
        testFillNeedsAuthentication()
        testStrongPassword()
        print("Passwords: origins, offers, Keychain, capture, fill, isolation and strong passwords OK")
        exit(0)
    }

    static func testOriginsAndStore() {
        precondition(AshaPasswordOrigin(url: URL(string: "http://example.com/")!) == nil)
        precondition(AshaPasswordOrigin(url: URL(string: "http://127.0.0.1:4599/")!) != nil)
        let site = AshaPasswordOrigin(url: URL(string: "https://Example.com/login")!)!
        precondition(site != AshaPasswordOrigin(url: URL(string: "https://evil-example.com/")!))
        precondition(site != AshaPasswordOrigin(url: URL(string: "https://sub.example.com/")!))
        let suite = "asha.password.tests." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = AshaPasswordStore(backend: MemoryPasswords(), defaults: defaults)
        let login = AshaSavedLogin(origin: site, account: "user")
        let word = UUID().uuidString
        precondition(store.offer(for: login, password: word) == .save)
        precondition(store.save(login, password: word) && !store.save(login, password: ""))
        precondition(store.offer(for: login, password: word) == .none)
        precondition(store.offer(for: login, password: word + "x") == .update)
        precondition(store.logins(for: site) == [login] && store.search("exam") == [login] && store.search("нет").isEmpty)
        store.setNever(site)
        precondition(store.offer(for: AshaSavedLogin(origin: site, account: "other"), password: word) == .none)
        precondition(store.remove(login) && store.logins.isEmpty)
    }

    static func testKeychainRoundTrip() {
        let keychain = AshaKeychainPasswords()
        let login = AshaSavedLogin(origin: AshaPasswordOrigin(scheme: "https", host: "asha-test-\(UUID().uuidString.lowercased()).invalid", port: 8443), account: "tester")
        let word = UUID().uuidString
        defer { _ = keychain.remove(login) }
        precondition(keychain.save(login, password: word))
        precondition(keychain.password(for: login) == word)
        precondition(keychain.logins().contains(login))
        precondition(keychain.save(login, password: word + "2") && keychain.password(for: login) == word + "2")
        precondition(keychain.remove(login) && keychain.password(for: login) == nil)
    }

    static func testFillNeedsAuthentication() {
        let suite = "asha.password.tests." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let backend = MemoryPasswords()
        let store = AshaPasswordStore(backend: backend, defaults: defaults)
        let origin = AshaPasswordOrigin(url: URL(string: "https://example.com/")!)!
        let login = AshaSavedLogin(origin: origin, account: "user@example.com")
        let word = UUID().uuidString
        store.save(login, password: word)
        let autofill = AshaPasswordAutofill(store: store)
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.userContentController.addUserScript(WKUserScript(source: AshaPasswordAutofill.pageScript, injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: AshaPasswordAutofill.world))
        let view = WKWebView(frame: NSRect(x: 0, y: 0, width: 800, height: 600), configuration: configuration)
        func load(_ base: String) {
            view.loadHTMLString("<!doctype html><form><input id=u type=email><input id=p type=password></form>", baseURL: URL(string: base))
            spin(1)
        }
        func value() -> String? {
            var output: String?, finished = false
            view.evaluateJavaScript("document.getElementById('p').value") { result, _ in output = result as? String; finished = true }
            while !finished { spin(0.02) }
            return output
        }
        func attempt() -> Bool {
            var outcome = false, finished = false
            autofill.fillAfterAuthentication(login, in: view) { outcome = $0; finished = true }
            while !finished { spin(0.02) }
            return outcome
        }
        load("https://example.com/")
        var asked = 0
        autofill.authenticate = { _, done in asked += 1; done(false) }
        precondition(!attempt() && value() == "" && asked == 1, "a refused finger fills nothing")
        autofill.authenticate = { _, done in asked += 1; done(true) }
        precondition(attempt() && value() == word && asked == 2)
        load("https://evil-example.com/")
        precondition(!attempt() && value() == "", "a page on another site never receives the password")
    }

    static func testPageScript() {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let recorder = Recorder()
        let world = AshaPasswordAutofill.world
        configuration.userContentController.addUserScript(WKUserScript(source: AshaPasswordAutofill.pageScript, injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: world))
        configuration.userContentController.add(recorder, contentWorld: world, name: "ashaPasswords")
        // Never added to a window. Layout still works because of the frame.
        let view = WKWebView(frame: NSRect(x: 0, y: 0, width: 800, height: 600), configuration: configuration)
        view.loadHTMLString("""
        <!doctype html><title>t</title><form onsubmit="return false">
        <input id=u type=email name=email><input id=p type=password><button>Go</button></form>
        <script>window.pageSaw=[];document.getElementById('p').addEventListener('input',()=>window.pageSaw.push('input'));</script>
        """, baseURL: URL(string: "https://example.com/"))
        spin(1.5)
        func page(_ script: String) -> Any? {
            var output: Any?, finished = false
            view.evaluateJavaScript(script) { value, _ in output = value; finished = true }
            while !finished { spin(0.02) }
            return output
        }
        var filled = false, finished = false
        let word = UUID().uuidString
        AshaPasswordAutofill.fill(view, account: "user@example.com", password: word) { filled = $0; finished = true }
        while !finished { spin(0.02) }
        precondition(filled)
        precondition(page("document.getElementById('u').value") as? String == "user@example.com")
        precondition(page("document.getElementById('p').value") as? String == word)
        precondition(page("window.pageSaw.length") as? Int == 1, "the site's own handler must see the fill")
        // The site's JavaScript cannot reach the script's function or its handler.
        precondition(page("typeof window.ashaPasswordFill") as? String == "undefined")
        precondition(page("typeof (window.webkit?.messageHandlers?.ashaPasswords)") as? String == "undefined")

        _ = page("document.querySelector('form').requestSubmit(); 1")
        spin(0.4)
        let candidate = recorder.messages.last { $0["event"] as? String == "candidate" }
        precondition(candidate?["username"] as? String == "user@example.com" && candidate?["password"] as? String == word)

        // A script's synthetic click must not open the browser's login menu.
        recorder.messages.removeAll()
        _ = page("document.getElementById('p').click(); 1")
        spin(0.3)
        precondition(!recorder.messages.contains { $0["event"] as? String == "field" })
    }

    static func testStrongPassword() {
        var seen = Set<String>()
        for _ in 0..<200 {
            let word = AshaPasswordAutofill.strongPassword()
            let groups = word.split(separator: "-")
            precondition(word.count == 20 && groups.count == 3 && groups.allSatisfy { $0.count == 6 })
            precondition(word.contains(where: \.isUppercase) && word.contains(where: \.isLowercase) && word.contains(where: \.isNumber))
            seen.insert(word)
        }
        precondition(seen.count == 200)

        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let recorder = Recorder()
        let world = AshaPasswordAutofill.world
        configuration.userContentController.addUserScript(WKUserScript(source: AshaPasswordAutofill.pageScript, injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: world))
        configuration.userContentController.add(recorder, contentWorld: world, name: "ashaPasswords")
        let view = WKWebView(frame: NSRect(x: 0, y: 0, width: 800, height: 600), configuration: configuration)
        view.loadHTMLString("""
        <!doctype html><form><input id=u type=email value="me@example.com"><input id=a type=password name=password>
        <input id=b type=password name=confirm></form>
        """, baseURL: URL(string: "https://example.com/"))
        spin(1.5)
        func page(_ script: String) -> Any? {
            var output: Any?, finished = false
            view.evaluateJavaScript(script) { value, _ in output = value; finished = true }
            while !finished { spin(0.02) }
            return output
        }
        // A site focusing the field itself never brings up the offer.
        _ = page("document.getElementById('a').focus(); 1")
        spin(0.3)
        precondition(!recorder.messages.contains { $0["event"] as? String == "newField" })
        var account: String?, finished = false
        view.callAsyncJavaScript("return window.ashaPasswordFillNew('Abcdef-ghijk2-mnopqr');", arguments: [:], in: nil, in: world) { result in
            if case let .success(value) = result { account = value as? String }
            finished = true
        }
        while !finished { spin(0.02) }
        precondition(account == "me@example.com")
        precondition(page("document.getElementById('a').value") as? String == "Abcdef-ghijk2-mnopqr")
        precondition(page("document.getElementById('b').value") as? String == "Abcdef-ghijk2-mnopqr")
    }
}
