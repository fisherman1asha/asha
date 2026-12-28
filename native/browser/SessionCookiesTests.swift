import AppKit
import WebKit

@main struct SessionCookiesTests {
    static func wait(_ body: (@escaping () -> Void) -> Void) {
        var done = false
        body { done = true }
        let limit = Date().addingTimeInterval(10)
        while !done, Date() < limit { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        precondition(done, "timed out")
    }

    static func main() {
        NSApplication.shared.setActivationPolicy(.prohibited)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let file = folder.appendingPathComponent("cookies.plist")
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = URL(string: "https://example.com/")!
        func made(_ header: String) -> HTTPCookie { HTTPCookie.cookies(withResponseHeaderFields: ["Set-Cookie": header], for: url)[0] }
        let session = made("sid=a%20b; Path=/; Secure; HttpOnly; SameSite=Lax")
        let lasting = made("keep=1; Path=/; Max-Age=86400")
        precondition(session.isSessionOnly && !lasting.isSessionOnly)

        let first = WKWebsiteDataStore.nonPersistent()
        let saver = AshaSessionCookies(file: file, delay: 0.1)
        wait { saver.start(in: first.httpCookieStore, done: $0) }
        wait { done in first.httpCookieStore.setCookie(session) { first.httpCookieStore.setCookie(lasting, completionHandler: done) } }
        wait { saver.save(done: $0) }
        let mode = try! FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as! NSNumber
        precondition(mode.intValue == 0o600, "only this user may read sign-ins")

        // The next launch: an empty store gets the session cookie as it was, and only that one.
        let second = WKWebsiteDataStore.nonPersistent()
        let next = AshaSessionCookies(file: file, delay: 0.1)
        wait { next.start(in: second.httpCookieStore, done: $0) }
        var back: [HTTPCookie] = []
        wait { done in second.httpCookieStore.getAllCookies { back = $0; done() } }
        precondition(back.count == 1 && back[0].name == "sid" && back[0].value == "a%20b" && back[0].domain == session.domain)
        precondition(back[0].isSessionOnly && back[0].isSecure && back[0].isHTTPOnly && back[0].sameSitePolicy == .sameSiteLax)

        // Signing out is remembered too.
        wait { second.httpCookieStore.delete(back[0], completionHandler: $0) }
        wait { next.save(done: $0) }
        precondition(!FileManager.default.fileExists(atPath: file.path))
        precondition(AshaSessionCookies.decode(Data("junk".utf8)).isEmpty)
        print("Session cookies: kept across launches, private, forgotten on sign-out OK")
        exit(0)
    }
}
