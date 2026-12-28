import Foundation
import Security
import WebKit

// Passkeys work in a browser only with an entitlement Apple grants on request. Without it
// WebKit still offers the API to sites and then fails every time, so a sign-in such as
// Google's ends in an error. Until Asha has the entitlement, sites are told the truth:
// this browser has no passkeys. Then they ask for the password.
enum AshaPasskeys {
    static let areAllowed: Bool = {
        guard let task = SecTaskCreateFromSelf(nil) else { return false }
        return SecTaskCopyValueForEntitlement(task, "com.apple.developer.web-browser.public-key-credential" as CFString, nil) as? Bool == true
    }()

    static let hidingScript = """
    (() => {
      try { delete window.PublicKeyCredential; } catch (_) {}
      if (window.PublicKeyCredential) { try { Object.defineProperty(window, "PublicKeyCredential", { value: undefined, configurable: true }); } catch (_) {} }
      const store = navigator.credentials;
      if (!store) return;
      for (const name of ["get", "create"]) {
        const own = store[name];
        if (typeof own !== "function") continue;
        store[name] = function (options) {
          if (options && options.publicKey) return Promise.reject(new DOMException("Passkeys are not available in this browser.", "NotSupportedError"));
          return own.apply(store, arguments);
        };
      }
    })();
    """

    static let userScript = WKUserScript(source: hidingScript, injectionTime: .atDocumentStart, forMainFrameOnly: false)
}
