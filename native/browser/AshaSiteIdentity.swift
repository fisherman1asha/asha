import Foundation
import WebKit

// Some sites let only Google Chrome in, by its name rather than by what the
// browser can do. Roblox's Web Play is one: it needs WebGPU, which WebKit has,
// but shows its button to Chrome alone. On those sites Asha introduces itself
// as Chrome on the Mac; everywhere else it stays Safari-compatible WebKit.
enum AshaSiteIdentity {
    static let chromeMajor = "155"

    static let chromeUserAgent =
        "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/\(chromeMajor).0.0.0 Safari/537.36"

    // Hosts that are told Asha is Chrome, with their subdomains.
    static let chromeOnlyHosts = ["roblox.com"]

    static func presentsAsChrome(host: String?) -> Bool {
        guard let host = host?.lowercased(), !host.isEmpty else { return false }
        return chromeOnlyHosts.contains { host == $0 || host.hasSuffix("." + $0) }
    }

    // The user agent a page at this address should see; nil keeps WebKit's own.
    static func userAgent(for url: URL) -> String? {
        presentsAsChrome(host: url.host) ? chromeUserAgent : nil
    }

    // Chrome also answers through navigator.userAgentData and has window.chrome;
    // sites that check those would still see WebKit without them.
    static let chromeScript = """
    (() => {
      const brands = [{ brand: 'Google Chrome', version: '\(chromeMajor)' }, { brand: 'Chromium', version: '\(chromeMajor)' }, { brand: 'Not_A Brand', version: '24' }];
      const full = '\(chromeMajor).0.0.0';
      const data = {
        brands, mobile: false, platform: 'macOS',
        getHighEntropyValues: hints => Promise.resolve({
          brands, mobile: false, platform: 'macOS', platformVersion: '15.0.0', architecture: 'arm', bitness: '64', model: '',
          uaFullVersion: full, fullVersionList: brands.map(b => ({ brand: b.brand, version: b.brand === 'Not_A Brand' ? '24.0.0.0' : full }))
        }),
        toJSON() { return { brands, mobile: false, platform: 'macOS' }; }
      };
      try { Object.defineProperty(Navigator.prototype, 'userAgentData', { get: () => data, configurable: true }); } catch (_) {}
      try { Object.defineProperty(Navigator.prototype, 'vendor', { get: () => 'Google Inc.', configurable: true }); } catch (_) {}
      if (!window.chrome) window.chrome = { runtime: {}, app: { isInstalled: false } };
    })();
    """

    static var chromeUserScript: WKUserScript {
        WKUserScript(source: chromeScript, injectionTime: .atDocumentStart, forMainFrameOnly: false)
    }
}
