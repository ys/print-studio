# Zine mode for Print Studio

Brief for Claude Code. Repo: `ys/print-studio` (Swift, SwiftUI, macOS 13+, SwiftPM, built with `build.sh`).
Work on a new branch `zine-mode`. Read `README.md`, `build.sh`, `Printer.swift`, `PDFDocument.swift`,
`PrintJob.swift`, `AppState.swift` and `ContentView.swift` before writing code.

## Goal

One app that prints both photos and zines. A build flag turns on a Zine mode. Without the flag the app
looks and behaves exactly as it does today.

```
./build.sh --printer et8550           # Print Studio as today
./build.sh --printer et8550 --zine    # same app, with a Photo | Zine switch at the top of the window
```

I lay out zines in Affinity and export a PDF with one page per page (A5 or A6, with bleed).
The app checks the PDF, imposes it onto A4 sheets, and prints it double-sided by hand on the ET-8550
(its automatic duplex is unreliable, so I print the fronts, flip the stack, then print the backs).

## Constraints

- The fork must stay easy to merge with upstream. Put all new code in `Sources/P900Print/Zine/`.
  Changes to existing files stay small: reading the mode flag, the Photo | Zine switch, `build.sh`.
- Reuse what exists. Do not write a second color pipeline, printer layer or paper list.
  - Color: the existing multi-page PDF path (`MultiPagePDF`, `PDFPrintJob`) already renders each page at
    360 ppi and converts it with the paper profile. Zine printing goes through it.
  - Papers, media type pairing, feed, borderless, queue and driver options: the same as photo mode,
    shared settings.
  - Page filter odd/even and reverse already exist in `PageSelection`. Use them for manual duplex.
- Same pattern as the printer variant: `build.sh --zine` writes a key `PrintStudioZine = true` into
  Info.plist (and an env var `PRINT_STUDIO_ZINE=1` overrides it, like `PRINT_STUDIO_PRINTER`).
  The app reads it at launch. Without it the switch is hidden.
- Imposition and validation are pure functions with no AppKit or SwiftUI, so they can be tested with
  `swift test` and in CI (`.github/workflows/test.yml`).
- UI text in English, short and plain, same tone as the rest of the app.

## How it works

1. Drop a PDF on the Zine view (or open it).
2. Validation runs at once and shows a short list: errors block printing, warnings do not.
3. Choose a format preset. Paper and feed come from the shared controls.
4. The app builds an imposed PDF in a temp folder: page 2k-1 is the front of sheet k, page 2k its back.
5. Print a test sheet (sheet 1, front then back) to check that both sides line up and which way to flip.
6. Print fronts (odd pages of the imposed PDF), then the app tells me how to put the stack back,
   then print backs (even pages, in the right order).

Building an imposed PDF first, then printing it through the existing PDF path, keeps zine printing on
the same color and driver code as everything else. Draw the source pages into the imposed PDF as vectors
(CGPDFContext, clip to each half, rotate as needed). Do not rasterize at this step.

## Formats, v1

### A5 saddle-stitched on A4 (Beach Days)

- Source pages: A5 (148 × 210 mm). Accept an A5 trim box with bleed (typically 3 mm) around it.
- Sheet: A4, fed portrait, each side holds two A5 pages side by side (the spread is landscape, so it is
  rotated 90° on the sheet).
- Page count must be a multiple of 4. Sheets = N / 4.
- Order, for sheet i (0-based), with pages numbered from 1:
  - front: left = N - 2i, right = 2i + 1
  - back: left = 2i + 2, right = N - 2i - 1
  - Example, 8 pages: sheet 1 front 8|1, back 2|7; sheet 2 front 6|3, back 4|5.
- Each A5 page fills exactly one half of the A4. No trim after printing.
- Bleed: with borderless on, the outer edges of the spread use the source bleed so the image runs off
  the sheet. The fold edge never uses bleed, the two pages meet at the fold. With borderless off,
  pages are scaled to fit inside the printer margins and the PDF's bleed is ignored.
- Back side orientation: a setting "Back side: same way / turned 180°", stored per paper and feed.
  The test sheet is how I find the right value. Default to the value that matches flipping the stack
  on its long edge with the rear feeder, and say in the UI that the test sheet confirms it.

### Later (v2, do not build now, keep the code open for it)

- A5 sewn in signatures on A4: a signature size in sheets (e.g. 4 sheets = 16 pages), each signature
  imposed as its own small saddle-stitched booklet, stacked in order.
- A6 on A4: two copies per A4 sheet, cut in half after printing, each half folds to A6
  (each A4 side carries the same A5 spread twice).
- Creep compensation in mm for thicker zines.

## Validation

Run on the source PDF. Each check returns ok, warning or error with a one-line message.

Errors:
- No pages, or the file can't be opened.
- Page count not a multiple of 4. Offer to add blank pages at the end (before the back cover), and show
  where they go.
- Pages of different sizes.
- Page size isn't the chosen format, with or without bleed (allow ±0.5 mm).

Warnings:
- No bleed found while borderless is on.
- An image below 240 effective ppi at print size (say which page). Under 300 is fine, no message.
- Images in CMYK or with no embedded profile (untagged DeviceRGB, DeviceCMYK). Tagged RGB is fine.
- Fonts not embedded.
- The PDF was made by the macOS print dialog ("Quartz PDFContext" in Producer) instead of an Affinity
  export. Message: export from Affinity with File > Export > PDF, with bleed, instead of printing to PDF.
- The PDF is already imposed (A4 pages, or two pages per page). Message: export single pages.

Keep the effective ppi check simple: for each image drawn on a page, image pixels divided by the size
it's drawn at. If that's hard to get from CGPDF content streams, parse image XObjects and the CTM
with `CGPDFScanner`; if a page can't be analysed, skip the check for that page and say so in the log.

## UI

- A segmented control `Photo | Zine` above the main area, only when the flag is on.
- Zine view: left, a preview of the imposed sheets (front and back of each sheet, with page numbers
  overlaid in the preview only, never printed); right, a panel with:
  - the file name and validation list
  - format preset (A5 saddle-stitched for v1)
  - the shared paper, feed and borderless controls (reuse the existing views, do not copy them)
  - back side orientation
  - copies (each copy is a full run of the zine)
  - buttons: Print test sheet, Print fronts, Print backs. Print backs stays disabled until fronts were
    sent in this session, with a short instruction about how to put the stack back in.
- Show the sheet count and the driver settings being used (media type, quality, feed) in one line.
- Log each step in the existing log, like photo prints, and count zine sheets in the existing stats.

## Tests

Add `Tests/PrintStudioTests/ZineImpositionTests.swift` and `ZineValidationTests.swift`:
- page order for 4, 8, 12, 24 and 44 pages
- blank page padding for 22 and 42 pages
- back side orientation
- bleed is used on outer edges only
- validation on small generated PDFs (wrong size, mixed sizes, no bleed, count not a multiple of 4,
  Quartz producer)

Generate test PDFs in the tests with CGPDFContext rather than committing binary fixtures.

## Done when

- `./build.sh --printer et8550` builds and the app has no visible change.
- `./build.sh --printer et8550 --zine` builds and shows the Photo | Zine switch.
- `swift test` passes, including the new tests.
- A 44-page A5 PDF exported from Affinity gives 11 A4 sheets, and the test sheet, fronts and backs
  print in the right order and orientation.
- README gets a short "Zine mode" section: the build flag, the export settings in Affinity
  (single pages, A5, 3 mm bleed), and the print steps.

Commit in small steps. Don't change color, driver or layout behaviour of photo mode.
