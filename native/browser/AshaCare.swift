import AppKit
import UserNotifications
import WebKit

// The native half of control/care.js: texts a page may lose, and reminders of free trials.
// Texts stay in Asha's own support folder for two days, never in the Asha Folder that other
// devices see, and are not kept in private windows.
@MainActor
final class AshaCare: NSObject, WKScriptMessageHandlerWithReply {
    static let shared = AshaCare()
    static let handlerName = "ashaCare"
    private static let script = AshaControl.resource("care.js").flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? ""
    private static let words = ["Someone ticked a box for you: “send me ads”. I unticked it.", "Someone ticked boxes for you: “send me ads”. I unticked them.", "Put it back",
                                "The pigeon wouldn't rush because of this.", "The page lost your text. I didn't.", "Bring it back", "Forget it"]

    static func userScript(for url: URL?) -> WKUserScript? {
        let flags = AshaFlags.shared, allowed = url?.host.map(AshaContentBlocker.shared.isAllowed(host:)) ?? false
        let honest = flags.isEnabled(AshaFlags.honestPages) && !allowed, drafts = flags.isEnabled(AshaFlags.savedText)
        let quiet = flags.isEnabled(AshaFlags.noNagging) && !allowed
        guard honest || drafts || quiet, !script.isEmpty else { return nil }
        let words = Dictionary(uniqueKeysWithValues: self.words.map { ($0, ashaText($0)) })
        return WKUserScript(source: script + "\n__ashaCare?.start({ honest: \(honest), drafts: \(drafts), quiet: \(quiet) }, \(AshaControl.json(words)), m => webkit.messageHandlers.\(handlerName).postMessage(m));",
                            injectionTime: .atDocumentStart, forMainFrameOnly: true, in: AshaControl.world)
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage, replyHandler: @escaping (Any?, String?) -> Void) {
        guard let body = message.body as? [String: Any], let kind = body["kind"] as? String else { replyHandler(nil, nil); return }
        let origin = message.frameInfo.securityOrigin, site = origin.protocol + "://" + origin.host, key = String((body["key"] as? String ?? "").prefix(600))
        switch kind {
        case "hello": replyHandler(texts(for: site), nil); return
        case "keep": if let text = body["text"] as? String, !key.isEmpty { keep(String(text.prefix(50_000)), site, key) }
        case "sent": sent(site, key)
        case "forget": forget(site, key)
        case "trial": if let days = (body["days"] as? NSNumber)?.intValue, let view = message.webView { offer(days: days, host: origin.host, page: view.url, over: view.window) }
        default: break
        }
        replyHandler(nil, nil)
    }

    // MARK: Texts

    private struct Draft: Codable { var site: String, key: String, text: String, until: Date }
    private lazy var drafts: [Draft] = ((try? Data(contentsOf: Self.file)).flatMap { try? JSONDecoder().decode([Draft].self, from: $0) } ?? []).filter { $0.until > Date() }
    private var saving = false
    private static let file: URL = {
        let folder = ProcessInfo.processInfo.environment["ASHA_SUPPORT_DIR"].map { URL(fileURLWithPath: $0, isDirectory: true) }
            ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Asha Browser", isDirectory: true)
        return folder.appendingPathComponent("Unsent Texts.json")
    }()

    private func texts(for site: String) -> [String: String] {
        Dictionary(drafts.filter { $0.site == site && $0.until > Date() }.map { ($0.key, $0.text) }, uniquingKeysWith: { _, new in new })
    }
    private func keep(_ text: String, _ site: String, _ key: String) {
        drafts.removeAll { $0.site == site && $0.key == key || $0.until <= Date() }
        drafts.append(Draft(site: site, key: key, text: text, until: Date().addingTimeInterval(48 * 3600)))
        if drafts.count > 60 { drafts.removeFirst(drafts.count - 60) }
        save()
    }
    // Sent, it seems. If the page answers with an empty form instead, there are ten minutes to notice.
    private func sent(_ site: String, _ key: String) {
        for i in drafts.indices where drafts[i].site == site && drafts[i].key == key { drafts[i].until = Date().addingTimeInterval(600) }
        save()
    }
    private func forget(_ site: String, _ key: String) { drafts.removeAll { $0.site == site && $0.key == key }; save() }
    func forgetTexts() { drafts = []; try? FileManager.default.removeItem(at: Self.file) }
    private func save() {
        guard !saving else { return }
        saving = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            guard let self else { return }
            self.saving = false
            if self.drafts.isEmpty { try? FileManager.default.removeItem(at: Self.file); return }
            guard let data = try? JSONEncoder().encode(self.drafts), (try? data.write(to: Self.file, options: .atomic)) != nil else { return }
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: Self.file.path)
        }
    }

    // MARK: Free trials

    private static let mark = "asha-trial-"
    private var asked = Set<String>()

    // The day to tell: the one before the money goes, in the morning.
    static func morning(before days: Int, from now: Date = Date(), calendar: Calendar = .current) -> Date? {
        guard days > 0, let end = calendar.date(byAdding: .day, value: days, to: now),
              let day = calendar.date(byAdding: .day, value: days > 1 ? -1 : 0, to: end), let at = calendar.date(bySettingHour: 10, minute: 0, second: 0, of: day) else { return nil }
        return at > now ? at : now.addingTimeInterval(3 * 3600)
    }

    private func offer(days: Int, host: String, page: URL?, over window: NSWindow?) {
        guard !asked.contains(host), let window, window.attachedSheet == nil, let at = Self.morning(before: days) else { return }
        asked.insert(host)
        let alert = NSAlert()
        alert.icon = AshaPigeonPicture.calm
        alert.messageText = ashaText("A free trial? I'll remind you.")
        alert.informativeText = ashaText("%@ says %d days. If you do start it, I can call you on %@, before they take money.", host, days, Self.say(at))
        alert.addButton(withTitle: ashaText("Remind Me"))
        alert.addButton(withTitle: ashaText("No Need"))
        // After the page's own step, so its payment form is not covered by surprise.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
            guard window.attachedSheet == nil else { return }
            alert.beginSheetModal(for: window) { answer in if answer == .alertFirstButtonReturn { self?.remind(host, at, page) } }
        }
    }
    private static func say(_ date: Date) -> String {
        let format = DateFormatter()
        format.locale = AshaLanguage.current.locale
        format.dateStyle = .long
        format.timeStyle = .none
        return format.string(from: date)
    }
    private func remind(_ host: String, _ at: Date, _ page: URL?) {
        let center = UNUserNotificationCenter.current()
        center.requestAuthorization(options: [.alert, .sound]) { allowed, _ in
            let content = UNMutableNotificationContent()
            content.title = ashaText("%@: the free trial is about to end", host)
            content.body = ashaText("Cancel today if you don't need it. Tomorrow they take money.")
            content.sound = .default
            if let page, let scheme = page.scheme, let site = page.host { content.userInfo = ["url": scheme + "://" + site] }
            let when = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: at)
            center.add(UNNotificationRequest(identifier: Self.mark + host, content: content, trigger: UNCalendarNotificationTrigger(dateMatching: when, repeats: false)))
            // macOS may be told to keep Asha silent: then the promise would be empty, and it is said now.
            if !allowed { DispatchQueue.main.async { AshaCare.tellSilenced() } }
        }
    }
    private static func tellSilenced() {
        let alert = NSAlert()
        alert.messageText = ashaText("I can't call you: notifications are off")
        alert.informativeText = ashaText("Turn them on in System Settings › Notifications › Asha Browser, or write the date down yourself.")
        alert.runModal()
    }

    func showTrials(over window: NSWindow?) {
        UNUserNotificationCenter.current().getPendingNotificationRequests { all in
            let own = all.filter { $0.identifier.hasPrefix(Self.mark) }
                .map { ($0.identifier, ($0.trigger as? UNCalendarNotificationTrigger)?.nextTriggerDate() ?? .distantFuture) }.sorted { $0.1 < $1.1 }
            DispatchQueue.main.async {
                guard let window else { return }
                let alert = NSAlert()
                alert.icon = AshaPigeonPicture.calm
                alert.messageText = ashaText("Free Trials")
                alert.informativeText = own.isEmpty ? ashaText("Nothing to watch. When you start a free trial somewhere, I'll offer to remind you before it ends.")
                    : own.map { String($0.0.dropFirst(Self.mark.count)) + ": " + Self.say($0.1) }.joined(separator: "\n")
                alert.addButton(withTitle: ashaText("OK"))
                if !own.isEmpty { alert.addButton(withTitle: ashaText("Forget All")) }
                alert.beginSheetModal(for: window) { answer in
                    if answer == .alertSecondButtonReturn { UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: own.map(\.0)) }
                }
            }
        }
    }
}

// What the pigeon can be asked for with one click. Each is a sentence that goes into the chat; the
// person sees it, may change it, and sends it.
enum AshaPigeonSkill {
    static let all: [(title: String, words: String)] = [
        ("Find Where to Cancel", "Find where to cancel my subscription on this site and open that page. Tell me what I lose and what it costs to leave. Stop before the last button: I press it myself."),
        ("Find Where to Delete My Account", "Find where to delete my account on this site and open that page. Tell me what will be gone for good. Don't delete anything yourself."),
        ("What Will I Really Pay?", "Look at this page and count what I will really pay: price, delivery, taxes, fees, and what repeats every month. Say what isn't shown yet."),
        ("Write a Refund Request", "Help me write a short, polite and firm refund request for the order on this page. Use only facts from the page and ask me for what is missing."),
        ("Check This Form", "Check the form on this page before I send it: what is empty, what looks wrong, and which boxes agree to something I may not want. Don't send it."),
        ("What Papers Do They Want?", "Make a list of every document this page asks for, with the format and deadline of each, in plain words."),
        ("Wait for a Free Slot", "Keep an eye on this page and tell me at once when a free appointment slot appears. Don't book anything."),
        ("Ask Them to Delete My Data", "Write a request to this site to delete my personal data (GDPR, article 17) and find where to send it. Don't send it."),
        ("Compare My Open Tabs", "Compare what is open in my tabs: what they agree on, where they differ, and what I should choose. Say which tab each thing comes from."),
        ("Make Flashcards", "Make flashcards from this page: question and answer, only from what the page says.")
    ]
}
