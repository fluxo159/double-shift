<p align="center">
  <img src="docs/images/icon.png" alt="Double Shift icon" width="128">
</p>

<h1 align="center">Double Shift</h1>

<p align="center">
  Fix the keyboard layout and typos in any app on your Mac — just press Shift twice.
</p>

<p align="center">
  <a href="https://github.com/fluxo159/double-shift/releases/latest"><strong>Download for Mac</strong></a>
  &nbsp; · &nbsp; <a href="README.ru.md">Русский</a>
  &nbsp; · &nbsp; <a href="#build-from-source">Build from source</a>
</p>

<p align="center">
  <img src="docs/images/demo.gif" alt="Demo: wrong-layout text and typos fixed with two presses of Shift" width="360">
  <br><sub><a href="https://github.com/fluxo159/double-shift/releases/download/v1.0.0/Double-Shift-demo.mp4">Watch the video with full quality (MP4, 25 s)</a></sub>
</p>

A tiny menu bar app for people who type in **Russian and English**.

| Press | What happens |
| :--- | :--- |
| **Right Shift twice** | Text typed in the wrong layout is converted: `ghbdtn vbh` → `привет мир`, `руддщ` → `hello`. The keyboard layout switches too. |
| **Left Shift twice** | Spelling is fixed: `завтро я пайду на роботу если ни забуду` → `Завтра я пойду на работу если не забуду`. |
| **The same again, right after** | Undo — the text goes back to how it was. |

### Which text is changed

**Spelling (left Shift):**
- cursor at the end of the text — the whole message;
- cursor moved back to a word (arrow keys or mouse) — only that word, using the words around it as context;
- a selection — just the selection.

**Layout (right Shift):** the last word you typed, plus the words before it if they are also in the wrong layout; or the selection; otherwise the word left of the cursor.

Works in most apps: Notes, Messages, Telegram, Safari, Chrome, Mail, and others. In apps that don't expose their text field to macOS, spelling works on what you just typed or on a selection. Password fields are always skipped.

## Install

1. Download **Double-Shift-1.0.0.dmg** from [Releases](https://github.com/fluxo159/double-shift/releases/latest).
2. Open it and drag **Double Shift** into **Applications**.
3. Open the app. macOS will say it can't verify the developer (the app is free and not notarized by Apple). Click **Done**, then open **System Settings → Privacy & Security**, scroll down and click **Open Anyway** next to Double Shift. You only need to do this once.
4. Allow keyboard access: **System Settings → Privacy & Security → Accessibility** → turn on **Double Shift**. The app shows a short guide and a button that opens this page.

A keyboard icon appears in the menu bar. Its menu has **How to use…**, **Open at login**, and **Quit**.

You need both a **Russian** and an **English** keyboard layout (System Settings → Keyboard → Input Sources).

## Privacy

- Layout conversion works **offline**.
- Spelling sends text over HTTPS to two free services — [Yandex.Speller](http://api.yandex.ru/speller/) and [LanguageTool](https://languagetool.org) — **only when you press left Shift twice**, and only the text being fixed (the current paragraph, the word with its paragraph, or your selection).
- The app does not save, log, or cache what you type. Recently typed characters are kept in memory until you click, press Enter, or switch apps, so the app knows what to fix. Nothing is kept in password fields.
- The app stores one setting (whether the welcome window was shown).

Spelling check: [Yandex.Speller](http://api.yandex.ru/speller/). Grammar: [LanguageTool](https://languagetool.org). Both are free public services with daily limits and no guarantees; if they are unreachable, the Mac plays a short alert sound.

## Requirements

- macOS 13 Ventura or later, Apple Silicon or Intel.
- Tested on macOS 27.2 (Apple Silicon); the Intel build was checked under Rosetta.

## Build from source

Needs the Xcode Command Line Tools (`xcode-select --install`).

```bash
./build.sh --test     # self-test (layout tables, word choice, spelling services)
./build.sh --release  # output/Double-Shift-<version>.dmg and SHA256SUMS.txt
./build.sh            # build and install into ~/Applications
```

Swift and AppKit only, no third-party packages. Main parts: `KeyWatcher` (double Shift and recently typed text), `Layouts` (layout tables from the system), `FocusedField` (reads the text field through Accessibility), `Corrector` (what to fix, undo), `Speller` (the two services).
