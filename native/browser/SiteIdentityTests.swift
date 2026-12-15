import Foundation

// Run: swiftc -parse-as-library SiteIdentityTests.swift AshaSiteIdentity.swift -o /tmp/site-identity && /tmp/site-identity
@main struct SiteIdentityTests {
    static func main() {
        for host in ["roblox.com", "www.roblox.com", "WWW.Roblox.com", "apis.roblox.com"] {
            precondition(AshaSiteIdentity.presentsAsChrome(host: host), host)
        }
        for host in ["notroblox.com", "roblox.com.evil.example", "youtube.com", "", nil] as [String?] {
            precondition(!AshaSiteIdentity.presentsAsChrome(host: host), host ?? "nil")
        }
        precondition(AshaSiteIdentity.userAgent(for: URL(string: "https://www.roblox.com/games/1")!)?.contains("Chrome/") == true)
        precondition(AshaSiteIdentity.userAgent(for: URL(string: "https://example.com")!) == nil)
        print("site identity: ok")
    }
}
