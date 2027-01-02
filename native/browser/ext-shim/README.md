# ext-shim: Chrome extensions in Asha

Asha runs Chrome extensions (Manifest V3) in WebKit through Apple's
`WKWebExtensionController`. Apple's controller does most of the work: it runs
the background, injects content scripts, keeps storage, applies
declarativeNetRequest rules. This folder adds only what Apple's controller
leaves to the app or doesn't have at all. It never replaces an Apple function.

- `AshaExtShim.swift`: tabs and windows for extensions (without them
  `chrome.tabs.query` finds nothing and a click on an extension has no tab to
  act on), popups, new tabs, and the APIs WebKit lacks: notifications,
  downloads, offscreen documents, side panel, userScripts, text to speech.
- `js/asha-shim.js`: put into each extension's background and pages when it's
  added. Defines the missing `chrome.*` namespaces and sends their calls to
  `AshaExtShim` through native messaging. Functions that only answer without
  doing anything are marked as stubs, and the coverage table counts them apart.
- `AshaExtShimAsha.swift` and `AshaExtShimLoader.m`: connect the shim to Asha at
  launch without changing `AshaBrowser.swift` or `AshaExtensions.swift`, and add
  an Extensions menu (a click there is a click on the extension's button).

## Where it stands

- [COVERAGE.md](COVERAGE.md): every function and event of Chrome's extension API
  and whether Asha has it (from Apple, from the shim, a stub, or missing).
- [RESULTS.md](RESULTS.md): 20 popular extensions, tested on whether they do
  their job, not whether they load.
- [AshaDevTools.swift](AshaDevTools.swift): Developer Tools for WebKit pages,
  the Web Inspector opened inside Asha, with extensions' DevTools panels.
  Opening it in the app uses WebKit's undocumented _WKInspector (there since
  macOS 10.14.4); if a macOS release drops it, the menu falls back to the old
  behaviour.

## Why not Chromium (CEF) tabs

CEF 156 builds a browser embedded in our own window as Alloy style: "Alloy style
will always be used if |windowless_rendering_enabled| is true or if
|parent_view| is provided"
([CEF 156 docs](https://cef-builds.spotifycdn.com/docs/156.0/structcef__window__info__t.html)),
and "The Chrome extension API is supported with Chrome style browsers/windows
only" ([CEF announcement](https://groups.google.com/g/cef-announce/c/s1WaovAopFo/m/my-groups)).
So a Blink tab inside Asha's window can't run Chrome's own extension system.

## Tests

`tests/run.sh out` builds a small test app, downloads the extensions from the
Chrome Web Store (they are never kept in the repository), and runs each one
twice: as WebKit runs it in Asha today, and with the shim. The GitHub workflow
`.github/workflows/ext-shim.yml` runs it on macOS runners. Needs macOS 15.4 or
later.
