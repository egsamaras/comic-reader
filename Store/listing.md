# App Store page

Text to paste into App Store Connect. Limits are Apple's.

**Name** (30): Nerd Reader

**Subtitle** (30): Comics, one panel at a time

**Category:** Entertainment. Second category: Books.

**Promotional text** (170):
Read comics on your Mac page by page or panel by panel, with a trackpad that does what you expect. No account, nothing to import, and nothing leaves your Mac.

**Keywords** (100):
cbz,cbr,cb7,manga,viewer,panel,graphic novel,rar,zip,pdf,bande dessinée,guided,webcomic

**Description** (4000):
Nerd Reader opens a comic and gets out of the way. Double-click a file, and you are on the page where you stopped.

PANEL BY PANEL
Turn on panel mode and the app finds the panels on each page and takes you through them in reading order, large enough to read, with the rest of the page dimmed. It works on ordinary comic files that carry no panel information. If it gets a page wrong, you can redraw the panels yourself, and it remembers. Pages with lettering but no clear panels can be read in two halves.

MADE FOR THE TRACKPAD
Swipe to turn pages, pinch to zoom, and scroll with two fingers. Everything also has a key; press ? to see them all.

THE WAY YOU READ
• One page or two side by side, with covers and double-page spreads kept in their place
• Left to right, or right to left for manga
• Fit the page, the height or the width, or see it at actual size
• Rotate pages, and they stay rotated
• A magnifier for small lettering
• Click a speech balloon to enlarge it
• Select and copy the text on a page
• A strip of small pages to jump around in
• A bookshelf with the comics you read last, the next one of each series you are reading, and all those in the folders you choose, grouped by title; type to find one
• The next comic in the folder, ready when you finish this one
• Thumbnails and previews of comics in Finder

FILES
CBZ, CBR, CB7, ZIP and PDF files, and folders of pictures. Nerd Reader does not convert, change or move your files, and it does not unpack them to disk.

PRIVATE
No account, no advertising, no tracking. The app never connects to the internet, and finding panels happens on your Mac.

Nerd Reader does not come with comics and does not offer any to download. It cannot open files with copy protection.

**What's new** (first version): First version.

**Support page:** https://github.com/egsamaras/comic-reader/issues

**Privacy page:** https://github.com/egsamaras/comic-reader/blob/main/docs/privacy.md

**Copyright:** 2026 Stratos Samaras

**App privacy question:** Data Not Collected.

**Pictures:** the four in `pictures/`, 2880 × 1800, in order. They show *The Lamp Keeper*, a sample comic drawn by `scripts/make-sample.swift`, so there are no rights to clear.

**Notes for the reviewer:**
No account is needed. A sample comic made for this app is attached. Open it with File > Open, then press P for panel mode; the first time, the panel detector can take up to a minute to get ready. Press ? for all keys. The app asks once for access to a folder when you ask for the next comic in it, because in the sandbox it cannot otherwise see which file comes next. The app has no network access. Panel detection uses a Core ML model included in the app (Apache License 2.0), and archives are read with libarchive (BSD licence) and liblzma (BSD Zero Clause licence); see the About window.
