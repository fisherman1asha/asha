# 20 Chrome extensions in Asha

Each extension is downloaded from the Chrome Web Store during the test and must do its job on a test page (block an ad request, darken a page, show its badge, open its page), not just load. Run on GitHub macOS runners on Jan 2, 2027 (workflow run 53298020745). "Before" is WebKit as Asha uses it today; "after" adds native/browser/ext-shim.

- **macOS 26.7 (Apple silicon):** 5 of 20 before, 9 of 20 after.
- **macOS 15.8 (Apple silicon):** 5 of 20 before, 8 of 20 after.
- **macOS 15.8 (Intel):** 2 of 20 before, 5 of 20 after.

| Extension | macOS 26.7 before | macOS 26.7 after | What happens on macOS 26.7 after |
|---|---|---|---|
| uBlock Origin Lite | works | works | ad script blocked |
| AdGuard AdBlocker | works | works | ad script blocked |
| Adblock Plus | timed out | timed out | - |
| Ghostery | works | works | ad script blocked |
| Dark Reader | broken | works | background rgb(24, 26, 27), darkreader styles 10 |
| React Developer Tools | timed out | timed out | - |
| Vue.js devtools | works | works | hook: id,devtoolsVersion,enabled,appRecords,apps,events |
| Redux DevTools | timed out | works | function |
| JSON Formatter | broken | broken | didn't load: not downloaded |
| Video Speed Controller | works | works | speed controls added to the video |
| I still don't care about cookies | broken | works | cookie-law-info-bar hidden true, cookie-notice hidden true |
| Wappalyzer | broken | works | badge 6 |
| Picture-in-Picture Extension (by Google) | broken | broken | pip false, marked false |
| GoFullPage | broken | broken | no capture page opened; captures 1 |
| OneTab | broken | broken | no OneTab page opened |
| Cookie-Editor | broken | broken | popup opens, but the test page's cookie isn't listed |
| Tampermonkey | broken | broken | no install page for the userscript |
| Volume Master | broken | broken | tab audio not captured: offscreen.create /html/offscreen.html; tabCapt |
| Return YouTube Dislike | broken | broken | dislike:  /  / |
| Google Translate | broken | broken | no translate button |

macOS 15.8 results match 26.7 except: Wappalyzer works only on 26.7; on Intel, AdGuard, Ghostery, I still don't care about cookies, Wappalyzer and Tampermonkey crash the test process (WebKit on Intel), and uBlock Origin Lite blocks only with the shim.

