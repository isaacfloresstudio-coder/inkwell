# InkWell

A desktop lyric notebook in the PocketLog suite's 8-bit style. Books sit on a shelf and pages are plain Markdown files in `Documents\InkWell`. It has syllable counts, rhyme-scheme letters and a rhyme panel.

## Download and install
Free downloads for Windows, macOS and Linux are on the [Releases page](https://github.com/isaacfloresstudio-coder/inkwell/releases/latest). There's no installer; each download has a README.txt with these steps. Your library is plain Markdown in `Documents/InkWell` on every system.
- **Windows 10/11 (64-bit):** `InkWell-<version>-Windows-x86_64.zip`. Unzip it anywhere and double-click `InkWell.exe`. The app isn't code-signed yet, so Windows may say "Windows protected your PC": click **More info**, then **Run anyway** (once).
- **macOS (Apple Silicon and Intel):** `InkWell-<version>-macOS-universal-adhoc.zip`. Unzip it and drag `InkWell.app` into Applications, then double-click it once; macOS says it can't open or check it. Open **System Settings > Privacy & Security**, scroll down to **Security**, click **Open Anyway** next to "InkWell was blocked...", and confirm with your password. After that it opens normally. (InkWell is free and isn't signed with a paid Apple developer certificate, which is why macOS asks.) If macOS asks to let InkWell use your Documents folder, click **Allow**.
- **Linux (x86-64):** `InkWell-<version>-Linux-x86_64.tar.gz`. Extract it (`tar -xzf InkWell-<version>-Linux-x86_64.tar.gz`) and run `./InkWell/InkWell`. Your library is in `~/Documents/InkWell`.
- **Updates:** turn on SETTINGS > ABOUT > UPDATES (off by default) to be told about new versions, then replace the app with the new download; your files stay put.
- Release notes: [`docs/releases/`](docs/releases/).

## Using and building it
- Run: open the project in Godot 4.7, or double-click `build_exe.bat`, which produces `build\windows\InkWell.exe`.
- Desktop packages: `python tools/build_desktop.py` (Linux tar.gz + macOS zip) and `python tools/desktop_ci.py windows` (Windows zip) write to `build/desktop/`, each with LICENSE.txt, THIRD_PARTY_NOTICES.txt and the README.txt from `tools/release/`; see `DESKTOP_BUILDS.md`. GitHub Actions (`.github/workflows/desktop.yml`) builds them and launches them on Windows, Ubuntu and both Mac architectures.
- Phone: `build_apk.bat` produces `build\android\InkWell.apk`; `build_apk.bat install` puts it on a USB-connected Android phone. See DESIGN 6i.
- Shelf (laid out like TapeDeck's library): click a book to see its pages in the card on the right, then click a page to open it. **Double-click**, **Enter** or **OPEN** opens the book where you left off; the dashed **+** after the last book makes a new one. The card also has **+ PAGE**, **EDIT** and **DELETE** (asks first). Keys: arrows pick a book, 1-9 open that page, F2 edits the book, Delete deletes it. Right-click a book for the same actions.
- Section tags autofill: type `[` and a few letters (`[ch`, `[pre`, `[v`) and press **Tab** - it becomes `[Chorus]`, `[Pre-Chorus]`, `[Verse 2]` (verses number themselves), with the caret on the line below. `[` alone suggests what usually comes next (Verse -> Chorus -> Verse -> Bridge...). The suggestion shows greyed after the caret.
- Navigate: the sidebar (book and page screens) lists Scratch, your books and the open book's pages - click to go straight there; Ctrl+\ hides it. Ctrl+K finds anything: page titles, lines you wrote, actions. Everything else about a page is in its `...` menu (sections, TapeDeck, history, focus, status, move, delete); the square by the title is its status (click to cycle).
- Keys: Ctrl+N new page, Ctrl+K find, Ctrl+\ sidebar, Ctrl+J Scratch, Ctrl+R rhymes, Ctrl+1-5 sections, Ctrl+, settings, Ctrl+H history, Ctrl+Shift+F search, F11 focus, Esc back, Ctrl+S save now, Ctrl+= / Ctrl+- / Ctrl+0 display size. Right-click a red word for suggestions.
- Display: InkWell follows Windows' display scaling (e.g. 200% on a QHD+/4K laptop) and the monitor it's on; Settings > DISPLAY SIZE overrides it. It remembers its window size/position, and narrow windows (down to 640x480, e.g. snapped to half the screen) move top-bar buttons into MORE and hide side panels.
- Suite: TAPEDECK on a page links it to a TapeDeck song (TapeDeck: View > Lyrics from InkWell). Writing days go to PocketLog via `Documents\PocketLog Inbox\InkWell.plpack` (numbers only).
- Tests: `bash tools/run_tests.sh <path to Godot console exe>`.
- Design: `docs/DESIGN.md`; mockup: `docs/mockup/InkWell Mockup.html`.
- Word data: CMUdict + SCOWL (see `data/LICENSE.*`), rebuilt with `python tools/build_words.py`. Fonts: Press Start 2P, Atkinson Hyperlegible, Courier Prime, Lora (all OFL, `assets/fonts/*OFL.txt`).
- Third-party notices: `godot --headless --path . -s res://tools/make_notices.gd` rewrites `THIRD_PARTY_NOTICES.txt` from the running Godot (its engine libraries) plus the bundled fonts and word lists. Run it after updating Godot or adding a font or data file.

## Sync with your phone (Wi-Fi)
Keeps the library on the PC and the one on your phone the same, over your own Wi-Fi: no cloud, no account, no other app. The same sync as TrainLog's.
- **Pair once.** On the PC: **SETTINGS > SYNC WITH PHONE > PAIR A PHONE** shows a 6-digit code (and this PC's address). On the phone: tap **SYNC** on the shelf; it lists the PCs running InkWell on the Wi-Fi (or type the PC's address), tap yours and type the code. The first time, Windows may ask to allow InkWell on private networks: allow it.
- **First sync** asks once which library to keep: **USE THE PC'S LIBRARY ON THIS PHONE** (suggested for a new phone), **USE THIS PHONE'S LIBRARY ON THE PC**, or **COMBINE BOTH** (Scratch and your journal become one book). Whatever is replaced is copied to `.backups/before-first-sync <time>` first (COMBINE BOTH backs up both).
- **After that, one tap:** SYNC copies what changed, both ways, and says `SYNCED: 3 up, 5 down`. The PC only needs InkWell open (with **Keep sync on while InkWell is open**, on by default once a phone is paired); a page open on the PC reloads by itself, and its unsaved edits are saved first.
- **Changed on both:** a lyric, poem or journal day edited on both is merged line by line - a verse changed on the phone and a line added on the PC both stay. When both changed the same lines, both versions are kept: the copy is a page named `<page> (conflict PC <date>)`, labelled *PC's version* in the lists and the journal, with **KEEP THIS ONE** / **DELETE THIS ONE** on it. A journal day written on both devices still shows once in the calendar.
- Deleted pages travel too (the other side keeps them in `.backups/sync-deleted <date>`). Page history, `.trash`, your display settings and the PocketLog hand-off stay on each device. **FORGET** (in SETTINGS on either side) unpairs. The shelf footer shows `phone synced 2 min ago` (PC) / `last synced ...` (phone).

## Privacy
InkWell has no accounts and no tracking. Your writing stays in plain Markdown files in the folder you choose. The only network use is the optional update check and, if you pair a phone, SYNC WITH PHONE, which talks only to your own devices on your own Wi-Fi (signed with a secret made at pairing); the optional PocketLog hand-off is a local file (`Documents\PocketLog Inbox`).

## Licence
InkWell is free and open source under the [MIT licence](LICENSE.txt), copyright (c) 2026 Isaac Flores. It is built with the [Godot Engine](https://godotengine.org) (MIT) and bundles the Press Start 2P, Atkinson Hyperlegible, Lora and Courier Prime fonts (SIL Open Font License), plus word data from the CMU Pronouncing Dictionary (BSD-style) and SCOWL (permissive). Every third-party licence is listed in [THIRD_PARTY_NOTICES.txt](THIRD_PARTY_NOTICES.txt), and in the app under **Settings > ABOUT > LICENSES**.
