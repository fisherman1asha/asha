# Asha

**English** · [Українська](README.uk.md) · [Русский](README.ru.md)

A Mac browser with a pigeon living in it. Two engines (WebKit and Blink), a built-in AI
chat, a music player, and one folder for everything you customise. Works entirely from
the keyboard. Free, with no accounts or subscriptions.

**[Download Asha.dmg](https://github.com/fisherman1asha/asha/releases/latest/download/Asha.dmg)** · [website](https://fisherman1asha.github.io/asha/)

![Asha's start page: a pigeon made of the words “hello world”](shots/pigeon.webp)

| ![The words follow the song, even a slowed one](shots/lyrics.webp) | ![F gives every link a key](shots/keys.webp) |
|---|---|
| The words follow the song, even a slowed one | `F` gives every link a key |
| ![⌘K lists everything Asha can do](shots/commands.webp) | ![Eleven themes, this one is Fisherman](shots/themes.webp) |
| `⌘K` lists everything Asha can do | Eleven themes, this one is Fisherman |

## What it does

- **The pigeon.** A mechanical pigeon in a suit, made of letters. He meets you on the first
  launch and rebuilds himself from your name, shows the time on a new tab and forms from
  whatever you type there, and answers in the chat. Turn him off in `browser://flags`.
- **Two engines.** WebKit is the Mac's own and the lightest. Blink (Chromium) is for sites
  that only work in Chrome. Switching keeps you signed in.
- **Spaces.** Each has its own tabs, folders and theme. Swipe over the sidebar to switch.
- **AI chat.** Claude Code, Codex, an Anthropic or OpenAI key, or Ollama on your Mac. It sees
  your open tabs, clicks, types on pages and controls the player. Voice mode lets you interrupt.
  Pick the model and how hard it thinks right in the chat.
- **Fenced in.** The chat's agent works in `~/Asha` and the folders you open for it. macOS itself
  closes the rest of your home folder, so a page can't talk it into reading your files.
- **Mods.** Ask the chat for a new button, command or little window, and Asha gets it while it
  runs, with nothing to rebuild. They live in `~/Asha/Mods`.
- **User Folder** (`~/Asha`): `chrome.css`, scripts, extensions, `settings.json`, downloads
  and notes in one ordinary folder. The chat can read the files you download.
- **Watchers and a morning report.** "Tell me when the tickets show up": Asha checks the page
  and lets you know. Once a day the news fits in three lines on the start page.
- **Hands on your Mac.** With Full Control on, the chat opens apps, changes the volume, and
  runs AppleScript and Shortcuts, each only after you press Run.
- **Page scripts** in `~/Asha/Scripts` with `// @match` headers, like userscripts.
- **Chrome and Firefox extensions** in WebKit (macOS 15.4+), from a folder, a `.crx`, an `.xpi`
  or straight from the store page.
- **A music player** for any site, with lyrics that follow the song, even a slowed one, and
  effects (slowed, reverb, bass and more). It turns the
  sound down when you leave the tab.
- **No mouse needed.** `F` labels every button on the page, `Shift+F` the hidden ones too;
  `⌥⌘M` is a keyboard mouse; arrows move through messages and chats.
- Ad blocking (EasyList), a reader mode a model can check (it answers with the numbers of
  page pieces, so it can't add a word), on-device page translation, passwords, picture in
  picture, themes, and your own interface through `chrome.css`.

## Shortcuts

| Keys | What they do |
|---|---|
| `⌘J` | Write in the chat |
| `⌘⇧J` | Voice mode |
| `⌃⌘J` | List of chats, picked with the arrows |
| `⌥↑` in the chat | Select a message: arrows, Return to edit, `⌘C` to copy |
| `⌥⌘J` | Voice from any app |
| `⌥⌘O` | Attach the files selected in Finder to the chat (from any app) |
| `⌥⌘E` | Quick note from any app |
| `⌥⌘U` | Open the User Folder |
| `⌃⌥S`, `⌃1`–`⌃9` | New space, switch spaces |
| `F` / `Shift+F` | Label the buttons on a page / hidden ones too |
| `⌥⌘M` | Keyboard mouse: arrows, Return to click, `⌘Return` to right-click |
| `⌘L` | Address bar ↔ page |
| `⌘K` | Every command |

## Installing

Download [Asha.dmg](https://github.com/fisherman1asha/asha/releases/latest/download/Asha.dmg),
open it and drag Asha to Applications. The build has no Apple Developer ID signature, so macOS
will say it doesn't know the developer. Go to System Settings › Privacy & Security and press
“Open Anyway”.

You need macOS 13 or later on Apple silicon. Extensions need macOS 15.4.

## Building

```bash
native/browser/fetch-cef.sh   # Chromium Embedded Framework, for the Blink engine
native/browser/build.sh       # builds Asha Browser.app in the root of the repository
```

You need the Xcode Command Line Tools.

## Third-party components

- [Chromium Embedded Framework](https://bitbucket.org/chromiumembedded/cef), BSD licence.
- [EasyList](https://easylist.to), blocking rules, GPLv3 / CC BY-SA 3.0.
- [Mozilla Readability](https://github.com/mozilla/readability), reader mode, Apache 2.0.
