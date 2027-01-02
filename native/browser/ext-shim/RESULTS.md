# Popular Chrome extensions in Asha

Each extension is downloaded from the Chrome Web Store during the test and must do its job on a test page (block an ad request, darken a page, show its badge, list a cookie), not just load. "Before" is WebKit as Asha uses it today; "after" adds native/browser/ext-shim. Run on a GitHub macOS 26.7.3 runner on Jan 2, 2027.

**11 of 20 work with the shim, 6 of 20 before.** Full uBlock Origin (extra, not in the 20) doesn't work yet.

| Extension | Before | After | What happens after |
|---|---|---|---|
| uBlock Origin Lite | works | works | ad request blocked |
| AdGuard AdBlocker | works | works | ad request blocked |
| Ghostery | works | works | ad request blocked |
| Vue.js devtools | works | works | hook on the page |
| Redux DevTools | works | works | hook on the page |
| Video Speed Controller | works | works | speed controls on the video |
| Dark Reader | broken | works | page turned dark |
| React Developer Tools | broken | works | hook on the page sees React |
| I still don't care about cookies | broken | works | cookie banners hidden |
| Wappalyzer | broken | works | badge shows 6 technologies |
| Cookie-Editor | broken | works | popup lists the page's cookie after "This site" |
| Adblock Plus | broken | broken | its worker stops at an error in its own setup; being traced |
| Picture-in-Picture (by Google) | broken | broken | no error reported, video doesn't enter picture in picture |
| GoFullPage | broken | broken | takes the first screenshot, then stops |
| OneTab | broken | broken | its page doesn't open after a click |
| Tampermonkey | broken | broken | WebKit refuses a tab listener it adds after startup; Asha's wrapper can't get in front of WebKit's tabs object without breaking other extensions |
| Volume Master | broken | broken | needs tab audio capture, which WebKit has no API for |
| Return YouTube Dislike | broken | broken | no counts on YouTube |
| Google Translate | broken | broken | no translate button on selected text |
| JSON Formatter | broken | broken | the test can't download it from the store yet |
| uBlock Origin (full, MV2) | broken | broken | starts without errors now, but blocks nothing: it blocks through webRequest, and WebKit's webRequest can only watch requests |

On macOS 15.8 the results are the same except Wappalyzer, which works only on 26.7.

## Extension panels in Asha's DevTools

Asha's View › Developer Tools (Option-Command-I) now opens WebKit's Web Inspector inside Asha for WebKit pages. Inspect Element (Option-Command-C) and JavaScript Console sit next to it; Blink pages keep Chromium's DevTools.

With the shim, React Developer Tools adds its Components, Profiler and Suspense panels to that inspector (tested on macOS 26.7.3, Jan 2, 2027). Without the shim WebKit refuses them: React passes an empty icon, which Chrome accepts and WebKit doesn't, so the shim gives the panel the extension's own icon.
