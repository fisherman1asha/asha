import AppKit
import LocalAuthentication
import WebKit

// The page script runs in its own content world. The site's JavaScript cannot see
// its variables or its message handler, and it only ever receives a password when
// the person picks a login from the browser's own menu.
final class AshaPasswordAutofill: NSObject, WKScriptMessageHandler {
    static let world = WKContentWorld.world(name: "asha-passwords")
    private static let handlerName = "ashaPasswords"
    private static let pendingLifetime: TimeInterval = 30

    private struct Pending {
        let origin: AshaPasswordOrigin
        let account: String
        let password: String
        let time: Date
    }

    private let store: AshaPasswordStore
    private var pending: [ObjectIdentifier: Pending] = [:]
    private var lastAccount: [AshaPasswordOrigin: String] = [:]
    // A sign-in spread over several pages should not ask for the finger on each.
    private static let authenticationReuse: TimeInterval = 60
    private var authentication: LAContext?
    lazy var authenticate: (String, @escaping (Bool) -> Void) -> Void = { [weak self] reason, done in
        guard let self else { return done(false) }
        let context = self.authentication ?? LAContext()
        context.touchIDAuthenticationAllowableReuseDuration = Self.authenticationReuse
        self.authentication = context
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else { return done(false) }
        context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason) { success, _ in
            DispatchQueue.main.async { done(success) }
        }
    }
    var isActive: (WKWebView) -> Bool = { _ in false }
    var onShowManager: () -> Void = {}

    init(store: AshaPasswordStore = .shared) {
        self.store = store
    }

    func install(on configuration: WKWebViewConfiguration) {
        configuration.userContentController.add(self, contentWorld: Self.world, name: Self.handlerName)
    }

    func addScript(to controller: WKUserContentController) {
        controller.addUserScript(WKUserScript(source: Self.pageScript, injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: Self.world))
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.frameInfo.isMainFrame, let webView = message.webView, let body = message.body as? [String: Any],
              let url = webView.url, let origin = AshaPasswordOrigin(url: url),
              message.frameInfo.securityOrigin.host.lowercased() == origin.host else { return }
        switch body["event"] as? String {
        case "username":
            if let account = Self.bounded(body["username"]) { lastAccount[origin] = account }
        case "candidate":
            guard let password = Self.bounded(body["password"]) else { return }
            let account = Self.bounded(body["username"]) ?? lastAccount[origin] ?? ""
            pending[ObjectIdentifier(webView)] = Pending(origin: origin, account: account, password: password, time: Date())
        case "newField":
            guard isActive(webView), let rect = body["rect"] as? [NSNumber], rect.count == 4 else { return }
            let zoom = webView.pageZoom
            offerStrongPassword(in: webView, at: NSPoint(x: rect[0].doubleValue * zoom, y: (rect[1].doubleValue + rect[3].doubleValue) * zoom + 4), origin: origin)
        case "field":
            guard isActive(webView), let rect = body["rect"] as? [NSNumber], rect.count == 4 else { return }
            let zoom = webView.pageZoom
            showMenu(in: webView, at: NSPoint(x: rect[0].doubleValue * zoom, y: (rect[1].doubleValue + rect[3].doubleValue) * zoom + 4), origin: origin, onlyIfSaved: true)
        default:
            break
        }
    }

    private static func bounded(_ value: Any?) -> String? {
        guard let text = value as? String, !text.isEmpty, text.utf8.count <= 4_096 else { return nil }
        return text
    }

    // MARK: Filling

    func showMenu(in webView: WKWebView, at point: NSPoint, origin: AshaPasswordOrigin? = nil, onlyIfSaved: Bool = false) {
        guard let origin = origin ?? webView.url.flatMap(AshaPasswordOrigin.init(url:)) else { return }
        let saved = store.logins(for: origin)
        if saved.isEmpty, onlyIfSaved { return }
        let menu = NSMenu()
        menu.autoenablesItems = false
        for login in saved {
            let item = NSMenuItem(title: login.account.isEmpty ? ashaText("No Username") : login.account, action: #selector(chooseLogin(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = ChosenLogin(login: login, webView: webView)
            menu.addItem(item)
        }
        if saved.isEmpty {
            let empty = NSMenuItem(title: ashaText("No Passwords for This Site"), action: nil, keyEquivalent: "")
            empty.isEnabled = false
            menu.addItem(empty)
        }
        menu.addItem(.separator())
        let manage = NSMenuItem(title: ashaText("Manage Passwords…"), action: #selector(manage), keyEquivalent: "")
        manage.target = self
        menu.addItem(manage)
        menu.popUp(positioning: nil, at: point, in: webView)
    }

    private final class ChosenLogin {
        let login: AshaSavedLogin
        weak var webView: WKWebView?
        init(login: AshaSavedLogin, webView: WKWebView) {
            self.login = login
            self.webView = webView
        }
    }

    @objc private func manage() { onShowManager() }

    @objc private func chooseLogin(_ sender: NSMenuItem) {
        guard let chosen = sender.representedObject as? ChosenLogin, let webView = chosen.webView else { return }
        fillAfterAuthentication(chosen.login, in: webView)
    }

    // The finger comes first; the Keychain is read only after it. The page may have
    // moved on during the prompt, so the origin is checked once more afterwards.
    func fillAfterAuthentication(_ login: AshaSavedLogin, in webView: WKWebView, completion: ((Bool) -> Void)? = nil) {
        authenticate(ashaText("sign in to %@", login.origin.display)) { [weak self, weak webView] allowed in
            guard allowed, let self, let webView, let url = webView.url, AshaPasswordOrigin(url: url) == login.origin,
                  let password = self.store.password(for: login) else { completion?(false); return }
            Self.fill(webView, account: login.account, password: password, completion: completion)
        }
    }

    static func fill(_ webView: WKWebView, account: String, password: String, completion: ((Bool) -> Void)? = nil) {
        webView.callAsyncJavaScript("return window.ashaPasswordFill(account, password);", arguments: ["account": account, "password": password], in: nil, in: world) { result in
            if case let .success(value) = result { completion?(value as? Bool ?? false) } else { completion?(false) }
        }
    }

    // MARK: New passwords

    // Like Safari's: three groups of six letters and digits, about 71 bits,
    // with at least one capital and one digit, which most sites ask for.
    static func strongPassword() -> String {
        let lower = Array("abcdefghijkmnopqrstuvwxyz"), upper = Array("ABCDEFGHJKLMNPQRSTUVWXYZ"), digits = Array("23456789")
        let all = lower + upper + digits
        func pick(_ set: [Character]) -> Character {
            var byte: UInt32 = 0
            _ = SecRandomCopyBytes(kSecRandomDefault, 4, &byte)
            return set[Int(byte % UInt32(set.count))]
        }
        while true {
            let chars = (0..<18).map { _ in pick(all) }
            guard chars.contains(where: upper.contains), chars.contains(where: digits.contains), chars.contains(where: lower.contains) else { continue }
            return stride(from: 0, to: 18, by: 6).map { String(chars[$0..<$0 + 6]) }.joined(separator: "-")
        }
    }

    // On a sign-up or change-password field: one item, Return takes it.
    func offerStrongPassword(in webView: WKWebView, at point: NSPoint, origin: AshaPasswordOrigin) {
        let password = Self.strongPassword()
        let menu = NSMenu()
        menu.autoenablesItems = false
        let item = NSMenuItem(title: ashaText("Use Strong Password"), action: #selector(useStrongPassword(_:)), keyEquivalent: "")
        if #available(macOS 14.4, *) { item.subtitle = password } else { item.title += " " + password }
        item.target = self
        item.representedObject = [webView, password] as [Any]
        menu.addItem(item)
        menu.addItem(.separator())
        let manage = NSMenuItem(title: ashaText("Manage Passwords…"), action: #selector(manage), keyEquivalent: "")
        manage.target = self
        menu.addItem(manage)
        menu.popUp(positioning: item, at: point, in: webView)
    }

    @objc private func useStrongPassword(_ sender: NSMenuItem) {
        guard let pair = sender.representedObject as? [Any], let webView = pair[0] as? WKWebView, let password = pair[1] as? String else { return }
        webView.callAsyncJavaScript("return window.ashaPasswordFillNew(password);", arguments: ["password": password], in: nil, in: Self.world) { [weak self, weak webView] result in
            guard let self, let webView, case let .success(value) = result, let account = value as? String,
                  let origin = webView.url.flatMap(AshaPasswordOrigin.init(url:)) else { return }
            // Kept for the save question even if the form never reports itself.
            self.pending[ObjectIdentifier(webView)] = Pending(origin: origin, account: account.isEmpty ? self.lastAccount[origin] ?? "" : account, password: password, time: Date())
        }
    }

    // MARK: Saving

    // Asked after the page moves on: a login that failed usually stays where it was.
    func pageChanged(_ webView: WKWebView, window: NSWindow?) {
        guard let item = pending.removeValue(forKey: ObjectIdentifier(webView)),
              Date().timeIntervalSince(item.time) <= Self.pendingLifetime, isActive(webView), let window else { return }
        let login = AshaSavedLogin(origin: item.origin, account: item.account)
        let offer = store.offer(for: login, password: item.password)
        guard offer != .none else { return }
        let alert = NSAlert()
        alert.messageText = offer == .update ? ashaText("Update Password for %@?", item.origin.display) : ashaText("Save Password for %@?", item.origin.display)
        alert.informativeText = item.account.isEmpty ? ashaText("No username found on the page.") : ashaText("Username: %@", item.account)
        alert.addButton(withTitle: offer == .update ? ashaText("Update") : ashaText("Save"))
        alert.addButton(withTitle: ashaText("Not Now"))
        alert.addButton(withTitle: ashaText("Never for This Site"))
        alert.beginSheetModal(for: window) { [store] response in
            switch response {
            case .alertFirstButtonReturn: store.save(login, password: item.password)
            case .alertThirdButtonReturn: store.setNever(item.origin)
            default: break
            }
        }
    }

    func forget(_ webView: WKWebView) { pending[ObjectIdentifier(webView)] = nil }

    static let pageScript = """
    (() => {
      const post = message => window.webkit.messageHandlers.ashaPasswords.postMessage(message);
      const visible = field => {
        const rect = field.getBoundingClientRect();
        return rect.width > 0 && rect.height > 0 && getComputedStyle(field).visibility !== 'hidden';
      };
      const passwordFields = root => [...root.querySelectorAll('input[type=password]')].filter(visible);
      const isNameField = field => {
        if (field.tagName !== 'INPUT' || !['text', 'email', 'tel', ''].includes(field.type)) return false;
        const hint = `${field.autocomplete} ${field.name} ${field.id} ${field.getAttribute('aria-label') || ''} ${field.placeholder}`.toLowerCase();
        return field.type === 'email' || /user|login|email|mail|account|phone|логин|почт|телефон/.test(hint);
      };
      const nameFieldFor = password => {
        const scope = password?.form || document;
        const fields = [...scope.querySelectorAll('input')].filter(field => visible(field) && isNameField(field));
        if (!password) return fields[0] || null;
        return fields.filter(field => field.compareDocumentPosition(password) & Node.DOCUMENT_POSITION_FOLLOWING).pop() || fields[0] || null;
      };
      const report = () => {
        const fields = passwordFields(document).filter(field => field.value);
        if (fields.length) {
          // On a change-password form the last field holds the new password.
          const password = fields[fields.length - 1];
          post({ event: 'candidate', username: nameFieldFor(fields[0])?.value || '', password: password.value });
        } else {
          const name = nameFieldFor(null);
          if (name?.value) post({ event: 'username', username: name.value });
        }
      };
      document.addEventListener('submit', report, true);
      document.addEventListener('click', event => {
        if (!event.isTrusted) return;
        if (event.target.closest?.('button, input[type=submit], input[type=button], [role=button], a')) report();
        const field = event.target;
        if (field.tagName === 'INPUT' && (field.type === 'password' || isNameField(field)) && field.autocomplete !== 'new-password' && !offered.has(field) && !(field.type === 'password' && isNew(field))) {
          const rect = field.getBoundingClientRect();
          post({ event: 'field', rect: [rect.x, rect.y, rect.width, rect.height] });
        }
      }, true);
      document.addEventListener('keydown', event => {
        if (event.isTrusted && event.key === 'Enter' && event.target.tagName === 'INPUT') report();
      }, true);
      // A field for a new password: marked so, named so, or one of two or more
      // password fields in a form that doesn't ask for the current one.
      const newFields = field => {
        const scope = field.form || document;
        let fields = passwordFields(scope).filter(f => f.autocomplete !== 'current-password');
        const marked = fields.filter(f => /new-password/.test(f.autocomplete));
        if (marked.length) return marked;
        if (passwordFields(scope).length === 3 && fields.length === 3) fields = fields.slice(1);
        return fields;
      };
      const isNew = field => {
        if (field.tagName !== 'INPUT' || field.type !== 'password' || field.value) return false;
        if (/new-password/.test(field.autocomplete)) return true;
        if (field.autocomplete === 'current-password') return false;
        const hint = `${field.name} ${field.id} ${field.getAttribute('aria-label') || ''} ${field.placeholder}`.toLowerCase();
        if (/new|confirm|repeat|again|signup|sign-up|register|create|нов|повтор|подтверд|придума/.test(hint)) return true;
        return passwordFields(field.form || document).length >= 2 && newFields(field).includes(field);
      };
      const offered = new WeakSet();
      document.addEventListener('focusin', event => {
        const field = event.target;
        if (!event.isTrusted || offered.has(field) || !isNew(field)) return;
        // After a tick, so a field the site focused on its own and Asha took back is skipped.
        setTimeout(() => {
          if (document.activeElement !== field || !document.hasFocus()) return;
          offered.add(field);
          const rect = field.getBoundingClientRect();
          post({ event: 'newField', rect: [rect.x, rect.y, rect.width, rect.height] });
        }, 0);
      }, true);
      window.ashaPasswordFillNew = password => {
        const field = document.activeElement?.tagName === 'INPUT' && document.activeElement.type === 'password' ? document.activeElement : null;
        const fields = field ? newFields(field) : [];
        if (field && !fields.includes(field)) fields.push(field);
        fields.forEach(f => setValue(f, password));
        return nameFieldFor(fields[0] || null)?.value || '';
      };
      const setValue = (field, value) => {
        Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, 'value').set.call(field, value);
        field.dispatchEvent(new Event('input', { bubbles: true }));
        field.dispatchEvent(new Event('change', { bubbles: true }));
      };
      window.ashaPasswordFill = (account, password) => {
        const target = passwordFields(document).find(field => field.autocomplete !== 'new-password') || null;
        const name = nameFieldFor(target);
        if (name && account) setValue(name, account);
        if (target) setValue(target, password);
        return Boolean(target || name);
      };
    })();
    """
}
