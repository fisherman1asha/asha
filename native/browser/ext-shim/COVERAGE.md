# Chrome extension API in Asha

Made by `native/browser/ext-shim/api/coverage.py` from a test run on a GitHub macOS runner. It lists every function and event of Chrome's extension API (from the @types/chrome declarations, which follow Chrome's reference) and what an extension page in Asha really has.

Measured on macOS 26.7.3 (GitHub runner, Apple silicon), Jan 2, 2027. On macOS 15.8 Apple has 2 functions fewer.

**151 of 415 functions and events are real:** 128 come from Apple (WKWebExtension in WebKit), 23 from Asha's ext-shim. 136 more answer without doing anything, 8 always fail with a reason, 120 are missing. Deprecated ones aren't counted.

"Native" means WebKit has the function. For tabs and windows it returns real data only because the shim tells WebKit about Asha's tabs and windows.

Asha uses Apple's WKWebExtensionController for everything it has. The shim only adds what Apple doesn't have; it never replaces an Apple function.

| Namespace | Real | From Apple | From Asha | Stub | Unsupported | Missing | Not real yet |
|---|---|---|---|---|---|---|---|
| `bookmarks` | 0/18 | 0 | 0 | 18 | 0 | 0 | create, get, getChildren, getRecent, getSubTree, getTree, move, remove, removeTree, search, update, onChanged, onChildrenReordered, onCreated, onImportBegan, onImportEnded, onMoved, onRemoved |
| `fontSettings` | 0/17 | 0 | 0 | 6 | 0 | 11 | setDefaultFontSize, getFont, getDefaultFontSize, getMinimumFontSize, setMinimumFontSize, getDefaultFixedFontSize, clearDefaultFontSize, setDefaultFixedFontSize, clearFont, setFont, clearMinimumFontSize, getFontList, clearDefaultFixedFontSize, onDefaultFixedFontSizeChanged, onDefaultFontSizeChanged,  |
| `management` | 0/17 | 0 | 0 | 9 | 0 | 8 | setEnabled, getPermissionWarningsById, get, getAll, getPermissionWarningsByManifest, launchApp, uninstall, getSelf, installReplacementWebApp, uninstallSelf, createAppShortcut, setLaunchType, generateAppForLink, onDisabled, onUninstalled, onInstalled, onEnabled |
| `downloads` | 3/18 | 0 | 3 | 15 | 0 | 0 | search, pause, getFileIcon, resume, cancel, open, show, showDefaultFolder, erase, removeFile, acceptDanger, setShelfEnabled (deprecated), setUiOptions, onErased, onDeterminingFilename |
| `system.display` | 0/15 | 0 | 0 | 2 | 0 | 13 | getInfo, getDisplayLayout, setDisplayProperties, setDisplayLayout, enableUnifiedDesktop, overscanCalibrationStart, overscanCalibrationAdjust, overscanCalibrationReset, overscanCalibrationComplete, showNativeTouchCalibration, startCustomTouchCalibration, completeCustomTouchCalibration, clearTouchCali |
| `browsingData` | 0/16 | 0 | 0 | 12 | 0 | 4 | settings, removePluginData (deprecated), removeServiceWorkers, removeFormData, removeFileSystems, remove, removePasswords (deprecated), removeCookies, removeWebSQL (deprecated), removeAppcache (deprecated), removeCacheStorage, removeDownloads, removeLocalStorage, removeCache, removeHistory, removeIn |
| `runtime` | 19/33 | 18 | 1 | 2 | 0 | 12 | getPackageDirectoryEntry, requestUpdateCheck, restart, restartAfterDelay, onConnectNative, onEnabled, onExtensionLoaded, onSuspend, onSuspendCanceled, onRestartRequired, onUpdateAvailable, onBrowserUpdateAvailable (deprecated), onUserScriptConnect, onUserScriptMessage |
| `tabs` | 25/44 | 25 | 0 | 0 | 0 | 19 | executeScript (deprecated), getAllInWindow (deprecated), getSelected (deprecated), createSplit, unsplit, move, sendRequest (deprecated), insertCSS (deprecated), removeCSS (deprecated), highlight, setZoomSettings, getZoomSettings, discard, group, ungroup, onSelectionChanged (deprecated), onActiveChan |
| `ttsEngine` | 0/10 | 0 | 0 | 4 | 0 | 6 | updateLanguage, updateVoices, onInstallLanguageRequest, onLanguageStatusRequest, onPause, onResume, onSpeak, onSpeakWithAudioStream, onStop, onUninstallLanguageRequest |
| `history` | 0/8 | 0 | 0 | 8 | 0 | 0 | search, addUrl, deleteRange, deleteAll, getVisits, deleteUrl, onVisited, onVisitRemoved |
| `tabGroups` | 0/8 | 0 | 0 | 0 | 0 | 8 | get, move, query, update, onCreated, onMoved, onRemoved, onUpdated |
| `identity` | 1/8 | 0 | 1 | 4 | 2 | 1 | clearAllCachedAuthTokens, getAccounts, getAuthToken, getProfileUserInfo, removeCachedAuthToken, launchWebAuthFlow, onSignInChanged |
| `readingList` | 0/7 | 0 | 0 | 7 | 0 | 0 | addEntry, query, removeEntry, updateEntry, onEntryAdded, onEntryRemoved, onEntryUpdated |
| `sidePanel` | 2/9 | 0 | 2 | 3 | 0 | 4 | close, getLayout, getOptions, getPanelBehavior, setPanelBehavior, onClosed, onOpened |
| `debugger` | 0/6 | 0 | 0 | 4 | 2 | 0 | attach, detach, sendCommand, getTargets, onDetach, onEvent |
| `gcm` | 0/6 | 0 | 0 | 6 | 0 | 0 | register, unregister, send, onMessage, onMessagesDeleted, onSendError |
| `instanceID` | 0/6 | 0 | 0 | 6 | 0 | 0 | deleteID, deleteToken, getCreationTime, getID, getToken, onTokenRefresh |
| `omnibox` | 0/6 | 0 | 0 | 0 | 0 | 6 | setDefaultSuggestion, onInputEntered, onInputChanged, onInputStarted, onInputCancelled, onDeleteSuggestion |
| `declarativeNetRequest` | 9/14 | 9 | 0 | 0 | 0 | 5 | getAvailableStaticRuleCount, getDisabledRuleIds, testMatchOutcome, updateStaticRules, onRuleMatchedDebug |
| `devtools.inspectedWindow` | 0/5 | 0 | 0 | 0 | 0 | 5 | reload, eval, getResources, onResourceAdded, onResourceContentCommitted |
| `notifications` | 5/10 | 0 | 5 | 5 | 0 | 0 | getAll, getPermissionLevel, update, onPermissionLevelChanged, onShowSettings (deprecated) |
| `system.storage` | 0/5 | 0 | 0 | 3 | 0 | 2 | getInfo, ejectDevice, getAvailableCapacity, onAttached, onDetached |
| `action` | 14/18 | 14 | 0 | 0 | 0 | 4 | getBadgeTextColor, getUserSettings, setBadgeTextColor, onUserSettingsChanged |
| `devtools.panels` | 0/4 | 0 | 0 | 0 | 0 | 4 | create, setOpenResourceHandler, setThemeChangeHandler, openResource |
| `idle` | 0/4 | 0 | 0 | 4 | 0 | 0 | queryState, setDetectionInterval, getAutoLockDelay, onStateChanged |
| `sessions` | 0/4 | 0 | 0 | 4 | 0 | 0 | getRecentlyClosed, getDevices, restore, onChanged |
| `tts` | 3/7 | 0 | 3 | 4 | 0 | 0 | isSpeaking, pause, resume, onVoicesChanged |
| `userScripts` | 4/8 | 0 | 4 | 3 | 1 | 0 | configureWorld, getWorldConfigurations, execute, resetWorldConfiguration |
| `webNavigation` | 7/11 | 7 | 0 | 0 | 0 | 4 | onReferenceFragmentUpdated, onHistoryStateUpdated, onCreatedNavigationTarget, onTabReplaced |
| `devtools.network` | 0/3 | 0 | 0 | 0 | 0 | 3 | getHAR, onRequestFinished, onNavigated |
| `power` | 0/3 | 0 | 0 | 2 | 0 | 1 | requestKeepAwake, releaseKeepAwake, reportActivity |
| `tabCapture` | 1/4 | 0 | 1 | 2 | 1 | 0 | capture, getCapturedTabs, onStatusChanged |
| `commands` | 0/2 | 0 | 0 | 0 | 0 | 2 | getAll, onCommand |
| `desktopCapture` | 0/2 | 0 | 0 | 1 | 1 | 0 | chooseDesktopMedia, cancelChooseDesktopMedia |
| `devtools.performance` | 0/2 | 0 | 0 | 0 | 0 | 2 | onProfilingStarted, onProfilingStopped |
| `devtools.recorder` | 0/2 | 0 | 0 | 0 | 0 | 2 | createView, registerRecorderExtensionPlugin |
| `permissions` | 6/8 | 6 | 0 | 0 | 0 | 2 | addHostAccessRequest, removeHostAccessRequest |
| `webRequest` | 9/11 | 9 | 0 | 0 | 0 | 2 | handlerBehaviorChanged, onActionIgnored |
| `cookies` | 6/7 | 6 | 0 | 0 | 0 | 1 | getPartitionKey |
| `extension` | 4/10 | 4 | 0 | 0 | 0 | 6 | getURL (deprecated), setUpdateUrlData, sendRequest (deprecated), getExtensionTabs (deprecated), onRequest (deprecated), onRequestExternal (deprecated) |
| `pageCapture` | 0/1 | 0 | 0 | 0 | 1 | 0 | saveAsMHTML |
| `proxy` | 0/1 | 0 | 0 | 1 | 0 | 0 | onProxyError |
| `search` | 0/1 | 0 | 0 | 1 | 0 | 0 | query |
| `system.cpu` | 0/1 | 0 | 0 | 1 | 0 | 0 | getInfo |
| `system.memory` | 0/1 | 0 | 0 | 1 | 0 | 0 | getInfo |
| `topSites` | 0/1 | 0 | 0 | 1 | 0 | 0 | get |
| `windows` | 10/11 | 10 | 0 | 0 | 0 | 1 | onBoundsChanged |
| `alarms` | 6/6 | 6 | 0 | 0 | 0 | 0 | - |
| `contextMenus` | 5/5 | 5 | 0 | 0 | 0 | 0 | - |
| `declarativeContent` | 1/1 | 1 | 0 | 0 | 0 | 0 | - |
| `dom` | 1/1 | 1 | 0 | 0 | 0 | 0 | - |
| `offscreen` | 3/3 | 0 | 3 | 0 | 0 | 0 | - |
| `scripting` | 7/7 | 7 | 0 | 0 | 0 | 0 | - |
| `storage` | 1/1 | 1 | 0 | 0 | 0 | 0 | - |

Not counted: `browserAction` and `pageAction` (Manifest V2 only, gone in Chrome's Manifest V3 too); ChromeOS only, private, or never shipped: `audio`, `browserAction`, `certificateProvider`, `declarativeWebRequest`, `documentScan`, `enterprise.deviceAttributes`, `enterprise.hardwarePlatform`, `enterprise.login`, `enterprise.networkingAttributes`, `enterprise.platformKeys`, `fileBrowserHandler`, `fileSystemProvider`, `input.ime`, `loginState`, `mimeHandler`, `pageAction`, `platformKeys`, `printerProvider`, `printing`, `printingMetrics`, `publicSuffix`, `systemLog`, `vpnProvider`, `wallpaper`, `webAuthenticationProxy`.

