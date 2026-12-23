# InkWell — design

A desktop notebook for lyrics, poems, and journal writing, built as part of the PocketLog suite. It fills the writing role in the suite, as TapeDeck does for recording and PocketLog Fit does for training.

**Status:** phase 4 done on the InkWell + TapeDeck side (Dec 5). PocketLog still has to import and score `writing_session` records (see 6e). Phase 3 done (Dec 5): history and restore, search, journal books, `.inkbook`. Phase 2 done (Dec 5): section shortcuts, repeats, spellcheck, writing fonts and better near rhymes. Phase 1 done (Dec 5). Shelf, books and pages, autosave to `.md`, and reopening where you left off all work. Scraps, Ctrl+K and Ctrl+J are in. The syllable and rhyme gutters and the rhyme panel came over from the spike already. Next is phase 2.
**Build:** double-click `build_exe.bat`, which produces `build\windows\InkWell.exe`. **Tests:** `bash tools/run_tests.sh <godot>`, covering the store round trip and the real-input app flow.
**Defaults chosen:** Atkinson Hyperlegible as the writing and UI font; Settings (Ctrl+,) switches it to Courier Prime or Lora and sets the size to 18–24. The paper is a fixed 800 px and narrows to 480 px when the window is small.
**Platform:** Windows desktop first (most writing happens at a PC with a keyboard). The same project also builds for Android (6i).
**Main use:** lyrics. Poems and journal are secondary book kinds.

## 1. Principles

1. **Open and write.** The app opens where you left off. **N** starts a new page in the current book. A new book takes one dialog. Nothing ever asks you to save.
2. **The words are the interface.** The page is paper with ruled lines and the writing is in a readable font. Pixel art frames the page and never covers the text. Tools sit in the margin, such as syllable counts and rhyme letters, or in a side panel you can close.
3. **Your files, plain text.** Every page is a Markdown file in a normal folder. If InkWell disappeared tomorrow, the lyrics would still be there, readable in Notepad or Obsidian.
4. **Lyric tools that are actually useful:**
   - syllables per line, as a range for sung contractions (*ev'ry*);
   - the rhyme scheme of line endings;
   - perfect and near (slant) rhymes for the word at the caret;
   - section tags.

   There is no AI writing and no "suggested lines". The words are yours.
5. **Suite look:** PocketLog tokens (ink `#211810`, wood, paper, gold), Press Start 2P for display text (8/16/24 px), a 2 px ink outline with a hard bevel, gold for selected, and no radius or gradients. Body text uses a clean readable face at 18–20 px.

## 2. Spike results (Godot 4.7, desktop) — `scenes/spike.tscn`

| Question | Result |
|---|---|
| Is TextEdit good enough to write in? | Yes on desktop: selection, undo/redo, IME, word-wrap, and current-line highlight all work. |
| Syllables per line beside the text | `add_gutter` + `GUTTER_TYPE_STRING`. Recomputed on every keystroke with no lag. |
| Rhyme-scheme letters (A/B/C per section) | A second gutter. Letters restart at each `[Section]` tag. |
| Section tags highlighted | A 10-line `SyntaxHighlighter` subclass. |
| Ruled paper and margin line | A `TextEdit._draw` override, aligned to `get_line_height()`. |
| Dictionary load | 50,808 words in 0.16 s, synchronous at start. This can move to a thread if needed. |
| Spellcheck | **Not built into Godot.** Planned in phase 2: red underlines drawn in `_draw` using the SCOWL list we already ship. |

### Word data — `data/words.txt` (1.8 MB)
- **Pronunciations:** CMUdict, BSD-style licence (`data/LICENSE.cmudict.txt`).
- **Filtering and ordering:** SCOWL sizes 10–70, permissive licence (`data/LICENSE.scowl.txt`). This keeps only real common words (no surnames) and sorts them most common first.
- **Per word:** syllables, the fewest syllables of any pronunciation, a perfect-rhyme key, and a near-rhyme key.
  - The perfect-rhyme key covers the phones from the main stressed vowel to the end.
  - The near-rhyme key is the stressed vowels plus the kind of final consonant (stop, fricative, nasal, liquid or open).
- **Examples:**
  - *fire* → perfect *desire, higher, choir*; near *writer, driver*.
  - *alone* → perfect *known, stone, phone*; near *home, chrome*.
- **Unknown words** (slang, names): the syllable count is estimated from vowel groups. For rhymes, two unknown words count as rhyming if they share their last three letters.
- **Regenerate:** `python tools/build_words.py` (to be written in phase 2 from the spike notebook).

## 3. What's in v1

### Shelf (start screen)
- **Books as spines on a wooden shelf**, like TapeDeck's Library. Each spine shows its title, kind badge (LYRICS / POEMS / JOURNAL), colour, and page count.
- **SCRATCH** (called Scraps before Dec 6; old libraries are renamed on open unless the user renamed it) is always the first book: scratch paper, a single running page for loose lines and hooks. Its id stays `scraps`.
- **Recent pages:** a short list of the last 5 pages edited.
- **Keys:** **N** = new page in the last book, **Ctrl+K** = jump to any page by title, **Ctrl+Shift+F** = search all books.

### Book
- **Page list** with a title, the first line as a preview, a status chip (IDEA / DRAFT / DONE), the last-edited date and a word count.
- **Reorder** by dragging. The order matters for an album tracklist.
- **EDIT BOOK** (card EDIT / F2): title, kind, colour, and an optional note (e.g. "EP, summer 2027"). Deleting is on the card, its right-click menu and the Delete key only.

### Page (the editor)
- **Title, then the text.**
  - **Left margin:** a syllable count and a rhyme letter for each line.
  - **Section tags:** `[Verse]`, `[Chorus]`, `[Bridge]`, `[Pre]`, `[Outro]` (typed, or inserted with **Ctrl+1…5**).
  - **Repeating a chorus:** a line `[Chorus]` with nothing under it repeats the last chorus, shown greyed. Phase 2.
- **Rhyme panel** on the right; **Ctrl+R** toggles it.
  - It shows the word at the caret, or the line's last word when the caret is at the end of the line.
  - It lists perfect rhymes, then near rhymes, most common first.
  - Clicking a rhyme inserts it.
- **Status bar:** words, lines, sections and the status chip, plus a "saved" tick. Saving is automatic about 400 ms after the last keystroke and when you leave the page.
- **Focus mode (F11):** only the page, centred, with the margin tools kept.
- **History:** a snapshot is kept on page close and every 10 minutes while editing. The last 30 are kept in `.history/`. HISTORY lists them; you can view one and restore it, which makes a new snapshot first.

### Journal books (phase 3)
- One page per day, titled with its date, plus a month calendar like PocketLog Fit's LOG tab. Lyric tools are off by default in journal books.

## 4. On disk

```
Documents/InkWell/                       (root; Settings > LIBRARY FOLDER > CHANGE FOLDER..., recent ones in user://libraries.json)
  Scratch/book.json, Scratch/Scratch.md
  Night Drive/
    book.json                            {"id", "title", "kind", "colour", "note", "pages":[{"id","file"}], "created", "modified"}
    Streetlights.md
    Night Drive.md
    .history/<page id>/2026-12-05 1432.md
```

- A page file is Markdown with a short front-matter block:
  ```
  ---
  id: 6f1c...            (UUID, so renames and moves keep identity)
  status: draft
  created: 2026-12-05T14:02
  updated: 2026-12-05T14:32
  tapedeck: <song id>    (optional, phase 4)
  ---
  # Streetlights
  [Verse 1]
  ...
  ```
- File names follow titles, so the folder reads well in Explorer or Obsidian. Renaming a page renames its file, and `book.json` holds the order and the id → file map.
- Writes go to a temp file, which is then renamed, so a crash mid-save never leaves half a lyric. External edits, for example in Obsidian, are detected by mtime when the page is opened and reloaded.
- **Moving between computers:** a book is just a folder, so copying it or syncing it with OneDrive works. A `.inkbook` zip (same idea as `.tdbook`) gives one-file transfer and backups.

## 5. Suite links (phase 4)
- **TapeDeck:** a page can link to a TapeDeck song by its song id. TapeDeck then shows the lyrics in a read-only side sheet while you record, read straight from the `.md` file, so no sync is needed.
- **PocketLog:** InkWell exports a `pocketlog.activity` pack with `kind: writing`.
  - The payload holds the date, minutes writing, words added and pages touched. It **never** holds the text.
  - PocketLog awards XP and streaks.
  - Words added count the net new words per day, so pasting the same verse twice doesn't farm XP.

## 6. Phases (each ends with tests green and a desktop check)

| Phase | Done when |
|---|---|
| 1. Shelf, books, pages | Create, rename and reorder books and pages; autosave to `.md`; reopen where you left off; SCRAPS; Ctrl+K; tests for the storage round trip and the atomic save |
| 2. Lyric tools | Section shortcuts (Ctrl+1-5), spellcheck underline, chorus repeat, a writing-font setting, finer near-rhyme ranking (exact final consonant and voicing first: *fades* -> *days, grades* before *age*), `tools/build_words.py`. The gutters and rhyme panel are already in phase 1. |
| 3. History, search, journal | Snapshots and restore, search across all books, journal books with a calendar, `.inkbook` export/import, Windows build script. **Done.** |
| 4. Suite | TapeDeck lyric sheet (**done**), InkWell writing activity pack (**done**), the importer and scoring in PocketLog (**open**: needs the hobby/scoring decision) |

## 6b. Phase 1 notes
- On an empty line, the rhyme panel shows rhymes for the line above, because you've just pressed Enter after it.
- Delete moves pages and books to `<root>/.trash`; nothing is erased. Scratch can't be deleted.
- The caret position per page is kept in `.inkwell/state.json` and restored on reopen.
- External edits to the open page (e.g. from Obsidian) are reloaded when InkWell regains focus, if there are no unsaved changes.

## 6c. Phase 2 notes
- **Sections:** Ctrl+1–5 insert Verse (auto-numbered), Pre-Chorus, Chorus, Bridge and Outro. They go on their own line, after a blank line. The **+ SECTION** button lists the same tags.
- **Repeats:** a tag with no lines under it repeats the last section of the same name, shown greyed on the tag line. Verses never repeat. Right-click → "Write out this chorus" inserts the lines so you can vary them.
- **Spellcheck:**
  - Uses SCOWL ≤ 70 (136k forms) plus song slang. `data/spell.txt` is built by `tools/build_words.py`.
  - Capitalised words (names), words with digits and `[tags]` are never flagged. *singin'* is checked as *singing*. The word still being typed isn't underlined.
  - Right-click shows suggestions one edit away first (most common first), then two edits away, plus "Add to dictionary". Added words go to `<root>/.inkwell/dictionary.txt`.
- **Near rhymes:** ranked by the ending sound. An identical consonant ending comes first, then the same last consonant, its voiced/voiceless twin, and the same kind of consonant; the most common words come first within each group.
- **Load time:** about 0.24 s for both word lists at start.

## 6d. Phase 3 notes
- **History:**
  - A snapshot is taken when a page opens (the text before this session), when you leave it or close the app (the text after), and every 10 minutes while saving. Identical snapshots are skipped.
  - The last 30 per page are kept in `<book>/.history/<page id>/`, and they move with the page between books.
  - The HISTORY view (Ctrl+H) diffs the chosen version against now: green lines come back on restore, struck lines go. Restore snapshots the current text first.
- **Search (Ctrl+Shift+F):** case-insensitive across every page and title, up to 60 hits. Enter opens the first hit with the match selected.
- **Journal books:**
  - A month calendar marks days with writing in gold and outlines today; future days are disabled. The entries are listed newest first.
  - TODAY or Ctrl+N opens today's page. Pages are `yyyy-mm-dd.md` with a fixed date title.
  - A day you open but don't write in leaves no file behind.
- **`.inkbook`:**
  - A zip of `inkbook.json` (`format: inkwell.book/1`), `book.json`, `pages/*.md` and `history/<id>/*.md`. **SEND** (shelf top bar, or a book's right-click menu) writes `Documents/InkWell Exports/<Book>.inkbook` and opens that folder; a phone writes `Download/<Book>.inkbook` and says so. Sending the same book again replaces its file. IMPORT on the shelf (its picker starts in Downloads when there is one), or opening the file with InkWell, brings it in.
  - Importing a book that's already on the shelf backs it up to `<root>/.backups`. Each page is replaced only when the pack's copy is newer (`updated`); local-only pages are kept, new ones added. Re-importing the same pack changes nothing.

## 6e. Phase 4 notes: suite links
- **TapeDeck lyric sheet:**
  - On a lyric page, **TAPEDECK** lists the songs in TapeDeck's library. That's the library folder set in TapeDeck (read from `%APPDATA%\TapeDeck\TapeDeck.settings`), else `Documents\TapeDeck Library`.
  - Picking a song writes `tapedeck: <song id>` and `tapedeck_song: <book> / <song>` into the page's front matter; UNLINK removes them.
  - In TapeDeck, View → **Lyrics from InkWell** (Ctrl+Shift+L) shows a read-only sheet beside the tracks. It shows the linked page, else a page with the same title as the song.
  - The sheet follows song changes, reloads within 1 s of a save in InkWell while keeping its scroll position, and writes out empty repeated choruses. Its open/closed state is remembered.
  - Code: `daw/Source/LyricsSheet.h`.
- **PocketLog activity pack:** `Documents\PocketLog Inbox\InkWell.plpack`, written when you go back to the shelf and when InkWell closes. It can be turned off in Settings.
  - Format: `pocketlog.activity` v1. There's one record per day and book kind: `{id (stable UUID), kind: "writing_session", discipline: lyrics|poems|journal, date, updated_at, deleted: false, payload: {date, minutes, words_added, pages, books, app: "inkwell"}}`.
  - **Never contains text.**
  - `words_added` counts the words in today's lines that weren't on the page when you first touched it today (unique lines, tags ignored). Pasting a verse twice counts once, and deleting lines lowers the count.
  - `minutes` is typing time; gaps over 60 s don't count.
  - Kept in `<root>/.inkwell/activity.json`, which stores line hashes, not lines.
  - Test or sample libraries (any non-default root) write to `<root>/.pocketlog-inbox` instead, never to the real inbox.
- **Open: PocketLog side.** PocketLog needs to read `Documents\PocketLog Inbox\*.plpack` (the same inbox Fit should use), merge with `PocketActivityPack.import_pack` rules, and score `writing_session` records. Decisions needed:
  - which hobby writing belongs to: a new "Songwriting" hobby, which needs a station and art, or an existing one such as Music Production;
  - the XP formula, e.g. minutes-based like other hobby sessions, with a word bonus.

## 6f. Display and window sizing (polish, Dec 6)
- The whole UI is scaled with `Window.content_scale_factor`. AUTO is the screen's DPI / 96, rounded to 0.25: 2.0 on a 200% laptop, re-checked on `NOTIFICATION_WM_DPI_CHANGE`. Settings and Ctrl+= / Ctrl+- / Ctrl+0 pick 100 to 300%, saved as `settings.ui_scale` (0 = auto). Layout sizes are logical (1280x800 at 100%).
- First start: 1280x800 at the scale, capped at 90% of the screen and centred. After that, the last size, position and maximised state come from `state.json` `window`, but only for the default library, not for tests.
- Minimum window is 640x480 logical, so InkWell can be snapped to half of a 200% screen beside TapeDeck. Narrow layouts:
  - top-bar buttons move into MORE, leftmost first (then the book crumb goes);
  - the rhyme panel and the shelf side panel hide;
  - history and journal columns shrink;
  - book spines shrink with the window height;
  - dialogs scroll inside the window.
- Widths come from the window (`InkUI.on_width`), never from the container being sized: a container is never narrower than its contents, so the layout would never shrink back.
- Paper width is about 40 characters of the writing size (800 at 20 px, 960 at 24 px). The rhyme panel is about 24% of the width (300 to 400).
- Popup menus and tooltips use the paper/ink look. Small sans text is at least 14 px.
- Screenshot flags: `--ui-scale=<f> --size=<w>x<h>` (logical) `--press=<button name>`.

## 6g. Minimal navigation (option A from `docs/mockup/Minimal Navigation Options.html`, Dec 6)
- **Sidebar** (`scripts/ui/sidebar.gd`) on the book and page screens.
  - Contents: Scratch is pinned at the top, then BOOKS, with the open book's pages folded out under it. Journal pages are listed newest first, and each page has a status square.
  - Clicking a page opens it in place; clicking a book opens it.
  - The footer has + PAGE and + BOOK.
  - Ctrl+\ toggles it, saved as `settings.sidebar`.
  - It hides below a 900 px window. On a lyric page with rhymes showing, it hides when paper, rhymes and sidebar don't all fit, because the rhyme panel wins.
  - It's attached after the screen is built (`_attach_sidebar`), so the screens themselves don't change. Skip children that are queued for deletion, because the old screen is still in the tree that frame.
- **Find box** (Ctrl+K, and Ctrl+Shift+F) replaces both Jump and Search.
  - An empty box shows RECENT pages and ACTIONS.
  - Typing shows PAGES (title matches), IN YOUR WORDS (`store.search` hits, which open with the match selected) and ACTIONS.
  - Up/Down moves the selection and Enter runs it.
- **Quiet page bar:** FIND, RHYMES (lyric pages only) and `...` (`PageMenu`). The menu holds:
  - + Section, as a submenu;
  - TapeDeck (showing the linked song);
  - History and Focus;
  - Status radio items;
  - Move to book, as a submenu;
  - Delete page..., which asks for confirmation in a dialog.
- **Paper:** the status is a square before the title (`StatusDot`; click cycles it). The footer shows only "N words", with lines and sections in its tooltip, plus SAVED.
- **Lyric tools per book:** `book.json` `lyric_tools` (default true; set in EDIT BOOK). `InkApp.lyric_tools_on(book)` is false for journals and for books with the tools off: a plain page with no gutters and no rhyme panel.
- The shelf's side panel is RECENT plus QUICK (Find anything, Jot in Scratch, New page).
- Tests: `tests/navigation_smoke_test.gd` covers the sidebar, Ctrl+\, Ctrl+K words/actions/arrows, Move to book and the plain-page book.

## 6h. Shelf matches TapeDeck's library; Tab finishes section tags (Dec 9)
- The start screen was simplified so that InkWell and TapeDeck look alike. Both now share one layout:
  - a quiet top bar (IMPORT, SETTINGS);
  - a bookcase of planks where books wrap to the next shelf, with a dashed **+** slot after the last book (`scripts/ui/bookcase.gd`, `InkBookcase` + `AddSlot`);
  - spines 56 x ~160 in a 2 px ink frame, with gold bands and the title up the spine in Press Start 8 (`spine.gd`);
  - a paper card for the selected book: colour strip, title, note or word count, a kind/pages badge, page rows, then OPEN / + PAGE (TODAY in a journal) / EDIT and a red DELETE set apart;
  - a SAVED IN footer with OPEN FOLDER.
- Click selects (`app.shelf_select`); double-click, Enter or OPEN calls `app.shelf_open`. That opens the page last opened in that book (`last_page_in`, from `state.recent`), or today in a journal, or the first page, or the page list if the book is empty.
- Below a 700 px content width the card hides and a click opens the book.
- RECENT and QUICK left the shelf; Ctrl+K's empty state lists recent pages.
- Tab in `InkLyricEdit` completes `[`-tags. `tag_suggestion()` uses `TAG_NAMES`, plus any other tag already on the page, and guesses the next section for a bare `[`. `accept_tag()` rewrites the line, adds a blank line above, and moves the caret below.
- The ghost is drawn at `get_caret_draw_pos()`, because column rects lag by one character at the end of a line.
- Tab anywhere else still types a tab.
- Tests: `tests/shelf_tags_smoke_test.gd`.

## 6i. Phone (Android, Dec 13, checked on the S25)
`org.pocketlog.inkwell`; same project and files as the desktop.
- **Storage:** first launch asks where the library lives. **USE DOCUMENTS/InkWell** asks for Android's "All files access" and keeps the same folder layout as the PC (`Documents/InkWell`, visible in the Files app; copy it or use the export pack to move pages). **KEEP IT IN THE APP** needs no permission but is removed on uninstall. The choice is in `user://phone.json`; `scripts/app_phone.gd` (`AppPhone`) holds all phone-only code.
- **Layout:** the UI is scaled so the screen is ~400 logical px wide (S25: 2.7x; the desktop display-size setting is hidden, TEXT SIZE still works), portrait only. Top-bar buttons fold into MORE, two-column screens stack, dialogs wrap their choices, buttons are taller, and nothing runs off the right edge (`tests/phone_smoke_test.gd` checks every screen at 400 x 860 with `AppPhone.simulate`; `--phone` does the same for screenshots).
- **Keyboard:** everything sits above the on-screen keyboard; a key bar under the page has the keys the phone keyboard hides.
- **Back gesture** steps back (page -> book -> shelf); on the shelf it saves and leaves. The app saves when it goes to the background.
- **Build:** `build_apk.bat` (or `tools\build.bat apk|all [install]`) -> `build/android/InkWell.apk`, debug-signed, arm64.
- **Key bar:** `[` `]` (section tags), TAB (finish a tag) and RHYMES, which opens the rhyme panel as a sheet under the page (tap a rhyme to insert it).
- Import/export uses Godot's own file dialog on Android (the system picker returns content links, not files).

## 6j. Sync with your phone over Wi-Fi (Dec 22, branch feature/sync)
The suite's Wi-Fi sync (spec and engine notes: `docs/SYNC.md`), the same engine as TrainLog's: `scripts/sync/` is byte-identical to TrainLog's (manifest, plan, merge, pairing, host, client); InkWell's rules live in `scripts/sync/sync_adapter_inkwell.gd`, the UI in `scripts/app_sync.gd` (`InkSync`).
- **What travels:** every book folder, `book.json`, the pages, `.inkwell/state.json` (shelf order, spellcheck) and `.inkwell/dictionary.txt`. **Per device, never synced:** page history (`.history/`), `.trash/`, `.backups/`, `.sync/`, the PocketLog activity log (`.inkwell/activity.json`, it carries this install's id; each device sends its own writing days) and the PocketLog inbox; in `state.json` the last book/page, recent pages, carets, window, and the font / text size / display size / sidebar / update check / PocketLog sharing settings.
- **Merges:** `book.json` = pages united by id (journals stay newest first); `state.json` per key; the dictionary as a set of words. **Every page edited on both sides** - lyric, poem, journal day, Scratch - merges its front matter per key and its text line by line (diff3): a verse rewritten on the phone and a chorus line added on the PC both land, silently. Overlapping edits keep both: the other device's text becomes `<page> (conflict PC <date>).md`, a page of the same book listed right after the original, labelled *PC's version* in the shelf card, book list, sidebar and journal, with **KEEP THIS ONE** (its text goes into the original; the replaced text stays in that page's history) / **DELETE THIS ONE** (to `.trash`).
- **Journal days written on both devices** meet at one file (`Journal/2026-12-20.md`), so a day is never listed twice: an entry that's still empty on one device (today opened, nothing written) takes the other's text; one that only adds lines to the other's merges once; two different entries keep both - the day in the calendar once, the other device's entry under it as *PC'S VERSION*. COMBINE BOTH matches books before merging: Scratch (id `scraps`) on every device, a journal by title or as the only journal on each side (`Diary` meets `Journal`), any book by id.
- **PC:** SETTINGS > SYNC WITH PHONE: PAIR A PHONE shows the 6-digit code and this PC's addresses (192.168.* first), paired phones with FORGET, *Keep sync on while InkWell is open* (`user://sync_prefs.json`, on after the first pairing) and the firewall note. The shelf footer says `phone synced 2 min ago`. Before the phone reads or writes anything the open page is saved; after a sync changed books are reloaded (the open page only if it changed); an incoming version of a page with unsaved edits becomes a conflict copy.
- **Phone:** SYNC on the shelf's top bar (44 px, pinned: IMPORT / SEND / SETTINGS fold into MORE first). Not paired: the PCs found on the Wi-Fi, or the PC's address typed in, then the code; the first sync asks which library to keep; then one tap: progress, `SYNCED: 3 up, 5 down`, or a dialog with OPEN buttons for conflict copies / the error in plain words with TRY AGAIN. The footer says `last synced ...`.
- Android export has `permissions/internet=true`. ABOUT says sync stays on your own Wi-Fi.
- Tests: `sync_core_smoke_test` (shared vectors + the adapter: a lyric edited on both merging line-wise, journal days started on both, COMBINE matching), `sync_loopback_smoke_test` (host + client on 127.0.0.1, libraries compared byte for byte), `sync_ui_smoke_test` (PC + phone apps with real taps); `phone_smoke_test` fits every sync dialog in 400 px. Screens: `tools/sync_shots.gd` (temp APPDATA).

## 7. Open questions
- **Writing font:** the clean sans as in the spike, a typewriter face (Courier Prime, OFL), or a serif? The mockup has a toggle.
- **Page width:** fixed paper width (around 70 characters), or fill the window? The mockup uses a fixed page with the rhyme panel beside it.
- **Book kinds:** should an album book carry a tracklist order that TapeDeck books can mirror? Possibly in phase 4.
