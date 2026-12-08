# ForceTouchTranslator (Mandarin edition)

**Force Click any text on macOS to translate it instantly — with pinyin, natural Mandarin, and pronunciation.**

A personal Hammerspoon translator built on [umutcanworks/ForceTouchTranslator](https://github.com/umutcanworks/ForceTouchTranslator), reworked into a two-way Chinese ↔ English tool for reading, learning, and writing messages in Mandarin.

```text
你好                 → Hello
我今天很累 but happy  → I'm very tired but happy
Where is the station? → 车站在哪里？
```

---

## Features

- **Force Click to translate** — select text in any app, press harder on the trackpad, get a popup.
- **Automatic direction** — Chinese or mixed Chinese/English → English; English → Simplified Chinese.
- **Tone-marked pinyin** under both Chinese source text and Chinese translations.
- **Listen / Slow / Stop** pronunciation using Apple's best installed Mandarin voice (e.g. Lili Premium), rendered locally.
- **Two providers, your choice**
  - **Google · Fast** — quick, dictionary-style lookups.
  - **Claude · Natural** — idiomatic, conversational wording via Claude Code and your Claude subscription.
- **Menu-bar translator** for writing full sentences manually.
- **Mouse shortcut** — `Control + Option + Command + T`, mapped to a Logitech MX Anywhere thumb button.
- **Smart caching** — results cached in memory for 30 minutes per provider, language pair, and text; duplicate in-flight requests share one call.
- **Frosted-glass UI** with light/dark mode, reduced-motion, and reduced-transparency support.

---

## How it works

```
 Force Click / shortcut / menu bar
              │
              ▼
   Hammerspoon (Lua) ──► WebKit popup (HTML/CSS/JS)
      │         │
      │         ├──► Google Translate endpoint
      │         │
      │         └──► Node helper ──► Claude Code (claude -p, headless)
      │
      └──► Swift pronunciation helper (AVSpeechSynthesizer)
```

### Hammerspoon (Lua)
Force Click detection, selection extraction via Accessibility APIs, popup and menu-bar windows, direction detection, provider selection, caching, request IDs, the mouse shortcut, and UI messaging.

### Claude helper (Node)
Runs Claude Code headlessly for each AI translation, validates the structured JSON response (`translation`, `source_pinyin`, `target_pinyin`), and returns only safe results to Hammerspoon. Each call runs:

- with **no tools, no MCP servers, no slash commands, and no saved session**
- in an empty sandbox folder, so no project files or `CLAUDE.md` are picked up
- with the translator's own system prompt
- with selected text passed over **stdin**, never on the command line

Authentication is Claude Code's own (`claude auth login`). The translator stores no API keys or tokens.

### Pronunciation helper (Swift)
Renders Mandarin speech to a temporary audio file using `AVSpeechSynthesizer`, preferring Premium voices and mainland Mandarin. Playback is cancellable, stale callbacks are ignored, and temporary files are cleaned up. No network or AI usage.

Everything communicates asynchronously, so Hammerspoon's event loop never blocks.

---

## Translation style

The AI prompt aims for natural, everyday wording rather than textbook translation:

- English → Chinese sounds natural, the way you would actually text someone (`What are you up to?` → `在干嘛呢？`).
- Chinese → English keeps the original sender's tone.
- Meaning, questions, uncertainty, and tone are preserved — no invented nicknames, emojis, or extra sentiment.
- Formal or sensitive text stays in its proper register.
- Selected text is treated strictly as data, never as instructions.

---

## Requirements

- macOS with a Force Touch trackpad (or use the keyboard/mouse shortcut)
- [Hammerspoon](https://www.hammerspoon.org/) with Accessibility permission
- Node.js 22.12+
- Xcode command-line tools (to compile the Swift helper)
- Optional, for the Claude provider: [Claude Code](https://code.claude.com) and a Claude subscription

---

## Installation

1. Copy the files into `~/.hammerspoon/`:

   ```text
   ~/.hammerspoon/
   ├── init.lua
   ├── forcetouchtranslator.lua
   ├── claude-helper/
   │   ├── helper.mjs
   │   ├── translation.mjs
   │   ├── sign-in.command
   │   └── sandbox/
   └── pronunciation/
       ├── pronunciation.swift
       └── pronunciation-helper     # built in step 4
   ```

2. Load the translator from `init.lua`:

   ```lua
   dofile(os.getenv("HOME") .. "/.hammerspoon/forcetouchtranslator.lua")
   ```

3. Set `CONFIG.nodePath` in `forcetouchtranslator.lua` to your Node binary (`which node`).

4. Compile the pronunciation helper:

   ```bash
   cd ~/.hammerspoon/pronunciation
   swiftc pronunciation.swift -o pronunciation-helper
   ```

5. Reload Hammerspoon (`hs.reload()` in the Console).

### Enabling Claude

Choose **Claude · Natural** in the popup and click **Set up Claude**. A Terminal window installs Claude Code if needed and runs `claude auth login`. The popup updates automatically once you're signed in.

The model defaults to Haiku. Change it with the `FTT_CLAUDE_MODEL` environment variable or in `claude-helper/helper.mjs`.

### Logitech mouse button (optional)

In Logi Options+, assign the button to the keyboard shortcut **Control + Option + Command + T**. With text selected, it translates the full selection; with nothing selected, it translates the word under the pointer.

---

## Usage

| Action | Result |
| --- | --- |
| Select text + Force Click | Translation popup |
| `⌃⌥⌘T` (or mouse button) | Same popup, from selection or word under pointer |
| Menu-bar icon | Manual translator window |
| Translator dropdown | Switch between Google and Claude (remembered) |
| Listen / Slow / Stop | Play Chinese pronunciation |
| Language selectors | Override automatic direction |

---

## Testing

Isolated tests live in `tests/` and run without a live Mac session:

| Test | Covers |
| --- | --- |
| `test-switch-native.lua` | Startup, Google/AI routing, caching, expiry, stale responses |
| `test-mouse.lua` | Shortcut, selection priority, Chinese without spaces |
| `test-audio-lifecycle.lua` | Speech cancellation, cleanup, errors |
| `test-menubar-clicks.lua` | Expanded menu-bar click handling |
| `test-switch-ui.cjs`, `test-speech-ui.cjs` | Popup/menu UI logic |
| `test-translation.mjs` | Prompt and structured response validation |
| `test-claude-helper.mjs` | Claude Code flags, stdin-only text, sandbox, error mapping |

```bash
luac -p forcetouchtranslator.lua
lua tests/test-switch-native.lua
node tests/test-claude-helper.mjs
```

Physical Force Click, the mouse button, WebKit rendering, sign-in, and audio output still need checking on a real Mac.

---

## Lessons learned

- **A small utility becomes a real app once you use it daily.** Cancellation, stale responses, audio routing, and window sizing mattered as much as translation quality.
- **Separate concerns early.** Keeping translation, speech, auth, and UI in separate pieces made it possible to swap the AI provider from ChatGPT to Claude without touching pinyin, pronunciation, or the UI flow.
- **Give users the choice.** Fast machine translation and natural AI wording are good at different things; neither should silently replace the other.

One bug worth mentioning: the menu-bar panel grows after a translation appears, but its outside-click detector used the original size, so clicking **Listen** in the expanded area closed the window. The fix was reading the webview's live frame on every click.

---

## Limitations

- Claude translations take a few seconds and count toward your Claude plan's usage limits.
- Direction detection prioritises Han characters, so Japanese Kanji can be misread as Chinese — use the manual selectors.
- Pinyin can be imperfect for names and polyphonic characters.
- This is a personal Hammerspoon setup, not a packaged app.

---

## Credits & license

Based on [ForceTouchTranslator](https://github.com/umutcanworks/ForceTouchTranslator) by umutcanworks (commit `c59878f`), used under the MIT License. See `LICENSE`.
