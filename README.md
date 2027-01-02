<img src="docs/icon.png" width="128" alt="">

# Comic Reader

A native macOS reader for `.cbz`, `.cbr`, `.cb7` and PDF comics that can take you through a page panel by panel. It finds the panels itself, on your Mac; nothing is sent anywhere.

![Panel mode: one panel fills the window and the rest of the page is dimmed](docs/panel-mode.png)

- **Panel mode** (P) steps through the panels in reading order. Pages without clear panels are read in two halves, and covers are shown whole. Any page can be corrected by hand (E).
- **Play** (C) and it reads itself: each panel opens on the whole scene, then the view goes from balloon to balloon in reading order and stays on each as long as it takes to read. Characters come a little forward from the background, and the space around it glows in the picture's colours. Any key, click or swipe pauses; `,` and `.` set the pace.
- **Click a speech balloon** or caption and it grows in place, large and sharp; click again and it goes back.
- **Bookshelf** (B): the last ten comics you started, which is also where the app opens, and below them every comic in the folders you choose. Type to find one: "ferry 12" finds "Night Ferry 012". Finish a comic, and the next of its series comes up first. Comics of the same title stand together in a pile; open it to see them, series by series. Files stay where they are.
- **Trackpad first:** swipe to turn, pinch to zoom, two pages side by side (D), rotate (R).
- **Right to left** (M), for manga: panels, facing pages, arrow keys, swipes and the page strip all follow. Remembered for each comic.
- **A bar at the bottom** for the mouse: point at a button to see what it does and its key.
- **Quick to open:** pages are read straight from the archive, and nothing is unpacked to disk.
- **Text on the page** can be selected and copied.
- **Finder** shows covers as thumbnails and in the space-bar preview.

| Two pages side by side | The panel editor |
|---|---|
| ![Two facing pages](docs/two-pages.png) | ![A page with its four panels outlined and numbered](docs/panel-editor.png) |

The comic in these pictures, *The Lamp Keeper*, is drawn by `scripts/make-sample.swift`.

This is a personal project, made for one Mac. It comes with no comics.

## Install

Needs macOS 27 and a Mac with Apple silicon (M1 or later).

1. Download `Comic-Reader-1.11.zip` from the [latest release](https://github.com/egsamaras/comic-reader/releases/latest) and open it.
2. Drag Comic Reader into Applications and open it. macOS will refuse the first time, because the app is not checked by Apple (that needs a paid developer account).
3. Go to System Settings > Privacy & Security, scroll down to the message about Comic Reader and click Open Anyway. This is needed once for each version.

If you would rather not trust a ready-made app, build it yourself as below.

## Build and test

Needs macOS 27 and Xcode 27. Everything runs from the command line. To start:

    scripts/build-app.sh

| Command | What it does |
|---|---|
| `scripts/build-app.sh` | Builds and signs `build/Comic Reader.app` |
| `scripts/test.sh` | Runs every unit test |
| `swift scripts/make-icon.swift Resources/AppIcon.icns` | Draws the app icon again, after changing the script |
| `swift scripts/make-sample.swift <folder>` | Draws the sample comic again |
| `scripts/get-model.sh` | Checks the panel detector, and downloads it again if it is missing or damaged |
| `scripts/launch-test.sh <data folder> [comic]` | Opens the built app with throwaway data |
| `swift run -c release comictool` | Lists the developer tool's commands |

To install your own build, drag `build/Comic Reader.app` into Applications and open it once. However you installed it:

- **Default app:** macOS normally picks Comic Reader for `.cbz`, `.cbr` and `.cb7` by itself. If another app still opens them, use Comic Reader > Settings > Open Comics With Comic Reader; macOS asks you to confirm. PDFs keep opening in the app you use for them now; to read one here, use Open With, File > Open, or drop it on the window.
- **Thumbnails and space-bar preview:** these come with the app. If another comic app has its own, macOS may keep using that one. Turn the other one off in System Settings > General > Login Items & Extensions > Quick Look, then log out and in.

The panel detector (58 MB) is in `Models/rfdetr/`, unchanged from [its own page](https://huggingface.co/forkger/manga-panel-rfdetr).

With an "Apple Development" certificate in the keychain the build is signed with it and macOS remembers the Downloads permission. Without one, macOS may ask again after each rebuild.

Whole real comics can be read through as a test. Use an optimised build, or detection looks far slower than it is:

    REAL_COMICS="/path/one.cbr" swift test -c release -Xswiftc -enable-testing --filter RealComicTests

## How it fits together

| Part | Job |
|---|---|
| `ComicCore` | All logic, no interface |
| `ComicReader` | The app |
| `ComicQuickLook` | Finder thumbnails and preview; one program packed as two extensions |
| `comictool` | Developer tool: checks archives, measures pages, runs panel detection on one image |
| `ComicFixtures` | Makes test comics |
| `CArchive`, `CLZMA` | The parts of libarchive and liblzma that read RAR, 7-Zip and ZIP, unchanged |

**Opening a page.** `Comic` recognises an archive by its contents, not its name, and lists the pages in natural order. ZIP and RAR pages are read directly from their place in the file. 7-Zip and solid RAR have to be read front to back (`SequentialArchive`). PDF pages are drawn by macOS (`PDFPages`); a PDF page has no size in pixels, so it gets one from the sharpest picture on it, and at least 3,300 pixels of height. Nothing is unpacked to disk. `PageLoader` decodes the pages on screen and about two either side, at the size the screen needs, and drops the rest.

**Showing it.** `ReaderModel` holds the state; keys, menus and buttons change it. `PageView` (AppKit) draws it and handles the trackpad. `Viewport` is the geometry: fit, zoom, and the part to focus on. What is on screen is a `Sheet`, one page or two. `PagePairs` decides the pairs: the cover and wide pages stand alone, and a run that ends at a wide page is paired back from it, because a wide page always starts on the side a pair starts on.

**Turning.** `Rotation` is how far the pages are turned on screen: one setting for the whole comic, which stays until it is changed. It is passed on to each `Sheet`, so drawing, text and panels all follow it. A pair turns as one, like a book.

**Right to left.** One setting for the whole comic. `Sheet` puts the first page of a pair on the right, and `PanelOrder` sorts the page as if seen in a mirror. Detected panels are stored in left-to-right order and sorted again when read, so changing direction never means detecting again. An order set by hand is kept as it is.

**Panels.** `PanelFinder` looks at the current page and the next few in the background. `ModelDetector` runs the detector, `PanelCleanup` tidies its boxes, and `PanelOrder` sorts them. If fewer than two panels are found, or any is doubtful, the whole page is one step. Before giving up on a page, `PanelCleanup` looks for one clear, box-shaped gap full of art between the panels it found, and takes that as the missing panel if it completes the page. Pages are always looked at as they are in the file, so a turned comic has the same panels in the same order. Where two panels overlap, the one whose own frame shows on the page lies on top and is kept whole; the other gives way. Space with nothing in it never becomes a step, and a space with no border to the picture beside it is taken as part of that picture. Last of all, a panel whose edge cuts a balloon or caption is widened to show it whole. Small pictures lying together on a big one are read one after another, before the big one if they start in its top left corner. Corrections made in the editor always win. After changing detection or clean-up, change `PanelFinder.version` so that old results are not reused.

**Pages without panels.** In panel mode, `CloseUp` cuts such a page into a top and a bottom half, so that its lettering is large enough to read. It cuts in a gutter where it can, shows a balloon on the cut in both halves, and leaves out blank margins. Covers, splash pages and drawings with little lettering stay whole, and so does any page the halves would not make at least a quarter bigger in the window: wide pages, pages turned on their side, narrow windows. "Whole Page" in the editor keeps a page whole; Settings turns the halves off.

**Playing.** `Cinema` holds the arithmetic: how long a step stays, how the view moves, and the glow. A panel with lettering gets two seconds for the scene; then the view goes to one balloon after another and stands still on each for its words, at about 170 a minute. A panel without any is moved in on slowly, or, if it is much longer than the window, shown larger and followed along its length. `Balloon.speech` puts the lettering together into balloons by their outlines, takes balloons that touch apart where their shape narrows or the space between the lines is wider, and leaves out sounds drawn into the picture and whatever macOS was not sure is lettering; `Cinema.inOrder` puts them in reading order, from the right for manga. A page without panels is gone through the same way if it has balloons; covers and credits are only looked at. `ReaderModel+Play` keeps the time and reads the lettering with macOS's text recognition, on this page and the next two: the page in one go and again in three bands, as small lettering is easily missed. The clock waits for a page that is still loading, and a window that cannot be seen stops playing. `PageView` moves one layer, `camera`, that holds the page, the dimming and the glow, so panel mode underneath is the same as ever. Reduce Motion in System Settings stops the drift.

**Depth.** While a panel plays, `Depth` takes the next one apart: what stands in front, found by the subject recognition built into macOS (`Subject`); the picture behind it, painted in from what is around the gap; and the balloons and captions, which stay on the page. `Relief` lays these over the panel, where they look exactly like it, and then moves the front a little more than the rest, makes it larger from its own middle, and lets it cast a soft shadow. How much larger is worked out for each panel: less where it would hide lettering or show too much of what was painted in. Before the view goes to a balloon the front is back in its place, so what is read is exactly the page. The drawn frame stays put. A panel is played flat when it is not clear what is in front, when that is very little or nearly everything, when lettering covers much of it, or when it fills the page. Nothing is saved, and the setting under Panels turns it off.

**Bookshelf.** `ShelfScan` lists the comics in the chosen folders by name alone; a file is opened once, for its cover and page count, which `ShelfStore` keeps until the file changes or leaves the shelf. Files that are only in iCloud are not opened, as that would download them. `Shelf` joins this to the saved reading places and `ShelfView` shows it. `ShelfTitle` puts comics together by what their file names say before a number or a dash: "Night Ferry - Low Water 012 (2012)" is of the title "Night Ferry" and the series "Night Ferry - Low Water". `ShelfSearch` finds comics by the words of their names, and `UpNext` goes by the numbers in them. Comics read last are shown even when they are in none of the folders. The folders are read again each time the shelf is shown or the app comes to the front.

**Enlarging a balloon.** `Balloon` starts from the lettering that macOS's text recognition found nearest the click and spreads through the colour it is printed on until the balloon's outline stops it. A shape that is mostly empty, or has drawing between its words, is art and not a balloon; lettering with no outline is cut out in a plain box, and only enlarged if it is small. If nothing good is found, the part of the page round the click is read again, larger, because small lettering is often missed on a whole page. `Enlarger` shows the cut-out over the page, from a picture decoded for that size. The page itself is read when the mouse first moves over it, so reading with the keys alone costs nothing.

**Text.** `PageText` lays macOS's own text recognition over the page once it has been on screen for half a second.

**What is saved.** Small JSON files in `~/Library/Application Support/ComicReader`, named after each comic's contents, so renaming or moving a comic loses nothing:

| Folder | Holds | Safe to delete |
|---|---|---|
| `comics` | Page, fit, zoom, modes, rotation, reading direction | Loses your place |
| `corrections` | Panels you drew or changed | No, it cannot be worked out again |
| `panels`, `sizes`, `covers` | Detected panels, page sizes, small covers for the bookshelf | Yes |

Comic files are only ever read.

## App Store version

The same source also builds as Nerd Reader, for the Mac App Store. See [Store/README.md](Store/README.md).

## Third-party parts

- **Panel detection model:** [Manga Panel Detector](https://huggingface.co/forkger/manga-panel-rfdetr), a version of RF-DETR trained on manga pages. Apache-2.0.
- **Reading RAR, 7-Zip and ZIP:** [libarchive](https://www.libarchive.org) 3.8.12, BSD licence, with the decoding half of liblzma from [XZ Utils](https://tukaani.org/xz/) 5.8.5, BSD Zero Clause licence. Only the files needed for reading, with nothing changed in them. macOS has its own copies, but does not offer them to other apps.

Their licences are inside the app. Everything else is part of macOS.

## Known limitations

- Not supported: EPUB, password-protected files, continuous vertical scroll, `ComicInfo.xml`, image adjustments. A `.zip` of images or a PDF opens, but is never offered as the next comic.
- The reading direction is not detected; press M once. The next comic in the folder keeps it.
- Panel detection was right on 95 of 100 unseen pages, showed 4 whole and got 1 wrong. Covers, sketch pages and borderless layouts are usually shown whole. Adverts may be stepped through.
- A panel the detector is only half sure of (50 to 70%) is believed when at least four panels fit together and cover the whole page. In about 3,700 real pages this gave panels to roughly 95 more; a few read slightly oddly, such as two rows shown as one step, and sketch pages may be stepped through.
- Filling a gap gave panels to 46 of 803 real pages that had been shown whole. 41 read correctly; five had a small flaw, such as one picture shown in two steps. None left a panel out.
- Panels of a comic that was scanned sideways may come in the wrong order, even once it is turned upright.
- A drawing that runs across two separate page files is shown as two halves in panel mode.
- The first use of double pages can take about 4 seconds on a large, tightly packed RAR.
- The first time the app runs, macOS takes up to a minute to get text recognition ready. Until then every panel plays for the same time.
- Text recognition makes occasional mistakes with hand lettering, and usually misses sound effects.
- The Quick Look preview shows the cover only.

## Licence

The code is under the [MIT licence](LICENSE). The panel detector in `Models/rfdetr/` is somebody else's work, under Apache-2.0; its [licence](Models/rfdetr/LICENSE) and [notice](Models/rfdetr/NOTICE) must stay with it.
