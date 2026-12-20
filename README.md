# Jot

Fast, minimal sticky notes for macOS. Lives in the menu bar. Everything stays on your Mac.

Requires macOS 14 or later. Runs natively on Apple Silicon and Intel. Website: [kaustubhrai.github.io/Jot](https://kaustubhrai.github.io/Jot/)

## Install

**Homebrew:**

```bash
brew tap kaustubhrai/jot https://github.com/KaustubhRai/Jot
brew install --cask kaustubhrai/jot/jot
```

**From a release:** download `Jot-x.y.dmg`, open it, and drag **Jot** into **Applications**.

The app isn't notarized by Apple, so macOS blocks it the first time you open it. To allow it, go to **System Settings → Privacy & Security** and click **Open Anyway**. Or run:

```bash
xattr -dr com.apple.quarantine /Applications/Jot.app
```

**From source** (needs Xcode or the Command Line Tools: `xcode-select --install`):

```bash
git clone <this-repo> && cd Jot
./install.sh
```

## Build & test

| Command | What it does |
|---|---|
| `./build.sh` | Builds `build/Jot.app` |
| `./build.sh --install` (or `./install.sh`) | Builds, installs to `/Applications`, launches |
| `./build.sh --dmg` | Builds `build/Jot-<version>.dmg` |
| `./test.sh` | Runs every feature test plus a performance check (uses a temporary folder, never your notes) |

## Release

Push a version tag:

```bash
git tag v2 && git push origin v2
```

GitHub Actions then:
- runs the tests
- builds `Jot-2.dmg` and attaches it to a new release
- updates `Casks/jot.rb` so Homebrew installs the new version

Every push also runs the tests (`.github/workflows/ci.yml`). The website is `docs/index.html`, served by GitHub Pages (Settings → Pages → `main` / `docs`).

## Features

### Notes
- Create a note with **⌘N**, or from the menu bar icon.
- **Quick capture:** **⌃⌥N** from any app opens a box at your cursor.
  - **⏎** saves it as a note.
  - **⌘⏎** saves and opens the note.
  - **⇧⏎** adds a new line; **Esc** closes the box.
- **Resize** a note by dragging any edge. **Move** it by dragging the top bar.
- **Snapping:** notes snap to screen edges and to other notes. Hold **⌥** while dragging to move freely.
- **Collapse to title:** double-click the top bar, or press **⌘M**.
- **Tuck away:** **⌘W** (or **×**) hides the note. Reopen it from the menu bar.
- **Keep on top:** **⌘T**, or the pin button.
- **Tidy up:** **⌥⌘T**, or menu bar → Tidy Up, arranges your notes in a grid.
- **Displays:** each note returns to the display it was on. If that display is unplugged, the note moves to one you have.
- **Show on All Desktops** (⋯ menu): the note appears on every Space.

Hover over the top edge of a note to show its toolbar.

### Search (command palette)
- **⌘K** in Jot, or **⌃⌥K** from any app.
- Type to fuzzy-search note titles and text, plus actions like New Note, Tidy Up, Show/Hide a group or Settings.
- **↑↓** to choose, **⏎** to open, **Esc** to close.

### Formatting
| Style | Shortcut | Or type |
|---|---|---|
| Bold | ⌘B | `**text**` |
| Italic | ⌘I | `*text*` |
| Strikethrough | ⌘⇧X | `~~text~~` |
| Code | ⌘E | `` `text` `` |
| Checkbox | ⌘⇧L | `[] ` (or `[x] ` for a ticked one) |
| Bullet | – | `- ` |
| Heading | – | `# `, `## `, `### ` |
| Bigger / smaller | ⌘+ / ⌘− | – |
| Clear formatting | ⌘\ | – |

- **⌘+ / ⌘−** resize the selected text. With nothing selected, they resize the whole note.
- **Checkboxes:** click to tick or untick. A ticked item stays on the list, crossed out.
- **Enter** continues a list. Enter on an empty item ends the list.
- **Links** are clickable.
- **Right-click** the text for the formatting options.

### Look
- **Colors** (🎨 button): background and text colors, or any custom color.
- **Fonts** (⋯ → Font): 20+ picked fonts, or any font installed on your Mac.
- **Background image or GIF** (🖼 button): fills the note at any size. **Fade** keeps the text readable.
- **Images in the text:** paste or drop images straight into a note.
- **Dark Mode:** the preset note colours switch to dark versions automatically. Custom colours stay as picked. You can turn this off in Settings.
- **Opacity** (⋯ menu): a slider.
- **Click-through overlay** (⋯ menu): clicks pass through the note to what's behind it. To make it clickable again, pick the note in the menu bar list.

### Organize
- **Groups** (⋯ → Group): add notes to groups such as Personal and Work.
  - In the menu bar menu, click a group to show or hide all its notes.
  - Hold **⌥** in that menu to delete a group. Its notes are kept.
- **All Notes** (**⌘O**, or the ▤ button): search, filter by group, open, or move notes to the Trash.
- **Trash** (**⌘⇧⌫**, or the 🗑 button): restore or delete forever. The Trash empties itself after 30 days.
- **Spotlight:** find notes with ⌘Space.

### Reminders
- **⋯ → Remind Me:** pick a preset, or choose **Custom…** and type a time like `5pm`, `tomorrow 9am`, `friday noon` or `in 20 min`.
- When it's due, the note pops up and shakes, plays a sound, and macOS shows a notification.

### Export
| | Shortcut |
|---|---|
| Markdown file (images saved alongside) | ⌘⇧E |
| PDF | ⌘P |
| Copy as Markdown | ⌥⌘C |

These are also under ⋯ → Export.

### Backups
- Once a day, if anything changed, Jot copies your notes, settings and images. It keeps the last 30.
- **Settings → Backups:** Restore, Back Up Now, or Show in Finder. Restoring backs up your current notes first, so it can be undone.

### Settings (⌘,)
| Tab | What's in it |
|---|---|
| General | Open at login, snapping, Dark Mode colours, colour for new notes, Spotlight, welcome tour |
| Shortcuts | Change Quick Capture and Search: click, then press the new keys. ⌫ turns a shortcut off. |
| Backups | Restore, back up now, show in Finder |

### Menu bar
- Quick Capture, Search, New Note, All Notes, Trash
- Groups, and your recent notes (hold **⌥** to move a note to the Trash)
- Show All, Hide All, Tidy Up, Settings

### Battery & speed
- **Nothing runs in the background.** Reminders use one timer set for the exact time; there's no checking every few seconds.
- **Tucked-away notes use no memory:** their windows are released and rebuilt when you open them, in under 10 ms.
- **Typing stays instant**, even in a 3,000-line note (about 0.2 ms per keystroke).
- **500 notes open in about 15 ms.**

## Privacy

Jot makes no network connections. Your data lives in `~/Library/Application Support/Jot/`:

| | |
|---|---|
| `notes.json` | Notes, including the Trash |
| `settings.json` | Groups and preferences |
| `images/` | Background and inline images |
| `Backups/` | Daily backups (last 30) |

## Project layout

```
Sources/
  main.swift             app entry
  App.swift              menu bar and app menus
  Store.swift            saving, trash, groups, snapping, displays, backups, reminders
  NoteController.swift   note window and editor
  Markdown.swift         markdown shortcuts and export
  Capture.swift          quick capture
  CommandPalette.swift   ⌘K search
  Library.swift          All Notes / Trash window
  SettingsWindow.swift   Settings
  Onboarding.swift       welcome tour
  HotKeys.swift          global shortcuts, open at login
  Model.swift            data types, colours, fonts
  Services.swift         settings, Spotlight, notifications
Tests/                   feature + performance tests (./test.sh)
tools/make-icon.swift    draws the app icon
docs/                    website (GitHub Pages)
Casks/jot.rb             Homebrew cask
.github/workflows/       CI and releases
build.sh, install.sh, test.sh
```
