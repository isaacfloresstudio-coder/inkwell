# InkWell

A desktop lyric notebook in the PocketLog suite's 8-bit style. Books sit on a shelf and pages are plain Markdown files in `Documents\InkWell`. It has syllable counts, rhyme-scheme letters and a rhyme panel.

- Run: open the project in Godot 4.7, or double-click `build_exe.bat`, which produces `build\windows\InkWell.exe`.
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

## Privacy
InkWell has no accounts and no network code. Your writing stays in plain Markdown files in the folder you choose; the optional PocketLog hand-off is a local file (`Documents\PocketLog Inbox`).

## Licence
InkWell is free and open source under the [MIT licence](LICENSE.txt), copyright (c) 2026 Isaac Flores. It is built with the [Godot Engine](https://godotengine.org) (MIT) and bundles the Press Start 2P, Atkinson Hyperlegible, Lora and Courier Prime fonts (SIL Open Font License), plus word data from the CMU Pronouncing Dictionary (BSD-style) and SCOWL (permissive). Every third-party licence is listed in [THIRD_PARTY_NOTICES.txt](THIRD_PARTY_NOTICES.txt), and in the app under **Settings > ABOUT > LICENSES**.
