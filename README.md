# Jot

Fast, minimal sticky notes for macOS. Lives in the menu bar. Everything stays on your Mac.

macOS 14+ · Apple Silicon & Intel · [Website](https://kaustubhrai.github.io/Jot/)

## Install

```bash
brew tap kaustubhrai/jot https://github.com/KaustubhRai/Jot
brew install --cask kaustubhrai/jot/jot
```

Or download `Jot.dmg` from [Releases](https://github.com/KaustubhRai/Jot/releases/latest) and drag Jot to Applications. The first time you open it, macOS blocks it (it isn't notarized): go to **System Settings → Privacy & Security** and click **Open Anyway**.

## Features

- **Quick capture** from any app (⌃⌥N)
- **Search** every note and action (⌘K, or ⌃⌥K from anywhere)
- **Checklists** that stay: ticked items are crossed out, not removed
- **Markdown as you type**: `[]` `-` `#` `**bold**` `*italic*` `~~strike~~` `` `code` ``
- **Reminders**: type “5pm” or “tomorrow 9am”
- **Collapse** a note to its title (⌘M or double-click the top)
- **Images and GIFs**, as the background or inside the text
- **Groups**, snapping, Tidy Up, keep on top, opacity, click-through
- **Any font and colour**; preset colours follow Dark Mode
- **Export** to Markdown or PDF
- **Trash** and **daily backups**
- No network, no account, no background work

## Shortcuts

| | |
|---|---|
| ⌃⌥N | Quick capture |
| ⌘K / ⌃⌥K | Search |
| ⌘N | New note |
| ⌘W | Tuck away |
| ⌘M | Collapse |
| ⌘T | Keep on top |
| ⌥⌘T | Tidy up |
| ⌘B ⌘I ⌘E ⌘⇧X | Bold, italic, code, strikethrough |
| ⌘⇧L | Checkbox |
| ⌘+ ⌘− | Bigger / smaller |
| ⌘O | All Notes & Trash |
| ⌘, | Settings |

The global shortcuts can be changed in Settings.

## Build from source

Needs the Xcode Command Line Tools (`xcode-select --install`).

```bash
./install.sh   # build and install to /Applications
./test.sh      # run the tests
```

Notes are stored in `~/Library/Application Support/Jot/`.
