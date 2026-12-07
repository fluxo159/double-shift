# Double Shift 1.0.0

**Press Shift twice to fix the keyboard layout or typos — in any app.**

- **Right Shift twice:** text typed in the wrong layout is converted (Russian ↔ English) and the layout switches.
- **Left Shift twice:** spelling is fixed — the whole text when the cursor is at the end, one word (with context) when you move back to it, or a selection.
- **Again right after:** undo.
- Welcome window with a step-by-step permission guide, in English and Russian.
- Password fields are skipped. Nothing you type is stored.

Download **Double-Shift-1.0.0.dmg**, open it, and drag Double Shift into Applications. The app is signed ad hoc and not notarized by Apple: on first launch use **System Settings → Privacy & Security → Open Anyway**, then allow **Accessibility** access. Details in the README.

Requires macOS 13+, Apple Silicon or Intel (universal). Tested on macOS 27.2 on Apple Silicon; the Intel build passed its self-test under Rosetta. Spelling uses the free Yandex.Speller and LanguageTool services and needs internet; layout conversion works offline. The DMG checksum is in `SHA256SUMS.txt`.

Spelling check: Yandex.Speller (http://api.yandex.ru/speller/). Grammar: LanguageTool (https://languagetool.org).
