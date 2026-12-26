# Changelog

## 1.1.8
- A click to stay says nothing: no "Staying." The wren stops at once.

## 1.1.7
- Mac: when focus is outside, the Musician Wren (number 1 in BIG SCREEN Birds of the World) sings for 2 seconds instead of a voice.

## 1.1.6
- Shorter voice: "Out. Click." (was "Outside. Click to stay.")
- Mac: the keyboard no longer waits on another app. The check for a text box moved off the key path; it could make typing hang.
- Click to stay waits up to 6 seconds for the text box you clicked (Chrome, Facebook), then types what you typed into it.

## 1.1.5
- Click to stay keeps what you typed: it is typed into the text box you clicked, or put on the clipboard (Command V / Control V) if you clicked no text box.

## 1.1.4
- Shorter voice: "Outside. Click to stay." (was "Claude Code doesn't have focus. Click to stay here.") and "Staying."
- The on/off key stands out: the menu bar reads Focus: ON ⌃⌥F, and the README starts with it.

## 1.1.3
- On/off switch (Mac): Control+Option+F, or click Focus: ON in the menu bar. It says "Focus Guard off" / "Focus Guard on".

## 1.1.2
- Click to stay: Focus Guard now stays quiet everywhere until you go back to VS Code yourself (no more prompts in the meantime).

## 1.1.1
- Several VS Code windows open: Focus Guard brings back the one you last typed into, not just the one macOS used last.

## 1.1.0
- First VS Code extension release: starts Focus Guard on macOS (built on your Mac) and Windows (new helper).
- macOS: waits for the Accessibility switch instead of quitting, and says so out loud.
