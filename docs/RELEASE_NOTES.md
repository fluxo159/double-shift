# Double Shift 1.0.1

**Safer and more accurate, after a full QA pass.**

- If you switch to another app or field while a spelling check is running, nothing is typed there.
- The keyboard is never slowed down: keystrokes are handled on a separate thread, even when another app hangs.
- Spelling after an emoji no longer adds extra spaces.
- Layout conversion handles one-letter words (`z gjqle ljvjq` → `я пойду домой`) and words in capitals, never mixes directions in one phrase, and undo restores exactly the original text.
- In code editors (VS Code and others), right Shift with no selection no longer duplicates the line.
- The clipboard is restored right after copying, and something you copy yourself in the meantime is kept.
- Size limits for text sent to the services; LanguageTool requests are rate-limited.
- If only part of the fixes could be applied, that part can still be undone.
- Shift+click no longer counts as a Shift tap; remembered typing is forgotten after two minutes of inactivity.
- Clearer privacy notes and install steps for macOS 13–14.

**Updating from 1.0.0:** replace the app in Applications, then in System Settings → Privacy & Security → Accessibility remove Double Shift with **−** and turn the new one on (the app is not notarized, so macOS asks again).

Download **Double-Shift-1.0.1.dmg**, open it, and drag Double Shift into Applications. First launch: System Settings → Privacy & Security → **Open Anyway**, then allow **Accessibility**. Details in the README.

Requires macOS 13+, Apple Silicon or Intel (universal). Tested on macOS 27.2 (Apple Silicon); the Intel build passed its self-test under Rosetta. The DMG checksum is in `SHA256SUMS.txt`.

Проверка правописания: Яндекс.Спеллер (http://api.yandex.ru/speller/). Grammar: LanguageTool (https://languagetool.org).
