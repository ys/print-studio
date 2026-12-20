# Kalina Print Studio

A small Mac app that replaces Photoshop's print dialog for the Epson SC-P900.
Only the controls you use: paper (profile + media type paired), sheet size, orientation,
fit in margins / fill (bordered or borderless) / custom size, rendering intent, black point compensation, copies.

Fixed on purpose: Max Quality, SuperPhoto 5760 dpi, High Speed, Finest Detail, driver color management Off.
The app does the color conversion itself (Little CMS), the same way Photoshop Manages Colors does.

## Install on a new Mac

There is no ready-made download. You build the app once on your own Mac, which takes a few minutes.

### What you need

- macOS 13 (Ventura) or newer.
- Apple's Command Line Tools. Run `xcode-select --install` in Terminal and follow the prompt. The full Xcode
  works too but is not needed.
- An Epson SC-P900 added with Epson's own driver (see below). The app is built for this printer only.
- ICC profiles for the papers you print on (see below). The paper list is built from the profiles it finds.
- Photoshop is optional.

### 1. Install the Epson driver and add the printer

1. Download and install the SC-P900 printer driver for macOS from Epson's support site.
2. In System Settings > Printers & Scanners, add the printer. Under Use, pick "EPSON SC-P900 Series", not AirPrint
   or Secure AirPrint. The app sends Epson's own print settings, and the AirPrint driver does not understand them.
3. The app prints to the queue named EPSON_SC_P900_Series. If yours has another name, it uses the first queue with
   "P900" in its name. Settings > Printer lists every queue with the driver it uses (Epson driver, AirPrint),
   so you can pick another.

### 2. Install paper profiles

The app looks for printer profiles in these folders:

- /Library/Printers/EPSON/InkjetPrinter2/ICCProfiles/EP2010HK2.profiles/Contents/Resources (Epson's own papers,
  installed with the driver)
- /Library/ColorSync/Profiles
- ~/Library/ColorSync/Profiles

For third-party paper (Canson, Hahnemühle, Moab, Red River and so on), download the SC-P900 profile from the paper
maker's website and copy the .icc or .icm file into ~/Library/ColorSync/Profiles. Restart the app to see new papers.
Each paper is paired with an Epson media type automatically. Check the pairing with the Edit… button next to the paper menu (Settings > Papers), where you
can also hide papers you never use.

### 3. Build and install the app

Download the code (Code > Download ZIP on GitHub, then unzip it, or `git clone` it), open Terminal in that folder
and run:

    ./build.sh --open

If Terminal says "permission denied", run `chmod +x build.sh` first. The first build takes a minute or two.
The app is installed to ~/Applications/Kalina Print Studio.app (the Applications folder inside your home folder)
and opens when the build finishes. Run the same command again after you download a newer version.

Because you built it on your own Mac, macOS does not show the "unidentified developer" warning.

#### Other printers and app names

The same code also builds for the Epson ET-8550. Pick the printer, and optionally the app's name, when you build:

    ./build.sh --printer et8550                     # ~/Applications/Print Studio ET-8550.app
    ./build.sh --printer et8550 --name "My Studio"  # ~/Applications/My Studio.app

Each name is its own app, with its own settings, papers, print history and Photoshop inbox, so a P900 build and an
ET-8550 build can sit side by side. A plain `./build.sh` builds Kalina Print Studio for the SC-P900, as always.
Each build comes with a Photoshop script made for that app: File > Install Photoshop Script… in the app copies it
into Photoshop, where it shows under File > Scripts after a restart.

The ET-8550 build:

- Uses the queue that runs Epson's "EPSON ET-8550 Series" driver, and refuses an AirPrint queue, which ignores the
  paper and quality settings.
- Reads Epson's ET-8550 profiles from `/Library/Printers/EPSON/InkjetPrinter2/ICCProfiles/EP2006PM1.profiles`, and
  starts with profiles made for other printers hidden.
- Adds a Feed menu (Auto, cassettes, rear feeder, rear slot), remembered per paper. The rear slot keeps a 20 mm
  bottom margin and has no borderless printing.
- Has 4 × 6, 5 × 7, 8 × 10, 8.5 × 11, 11 × 14, 12 × 18 and 13 × 19 sheets. 11 × 14 and 12 × 18 are custom sizes to the
  driver, so they can't print borderless.
- Prints at Best or High quality, 720 dpi. Extras are Thick paper and High speed.
- Matte Hahnemühle papers default to Velvet Fine Art and glossy ones to Premium Semigloss, as on Hahnemühle's
  ET-8550 charts.

On either printer, Sizes… next to the Sheet menu (Settings > Sheet Sizes) hides sheet sizes you never use. Sheet names follow the Units
setting (Settings > General; 4 × 6 is 10 × 15 cm), and until you change the list, a Mac set to metric starts with the metric sizes
(A4, A3, A3+, 10 × 15, 13 × 18) and new prints on A4.

### 4. Try it without paper

Open a photo with Cmd-O and press "Preview PDF". It shows exactly what would be sent to the printer, and nothing
is printed.

## Layout options

- Fit / Fill / Custom / Half sheet (top, bottom, left or right, leaves the other half free, 0.5 in gap)
- Fill covers the area inside the border and crops the rest. Turn on Borderless for full bleed, to the paper's edge.
  Drag the photo in the preview, or use the alignment buttons, to choose which part is kept.
- Border: in Fit and Fill, the white edge from the paper's edge to the photo (at least the printer's 3 mm margin,
  up to 5 cm). With crop marks, the white around the photo up to the marks.
- In Half sheet, the photo fills the half by default. Type W or H, or drag a corner, for an exact size; Fill half resets it
- Position buttons for Fit, Fill and Custom
- Crop marks (not available borderless)
- Under the preview, orange notes flag low resolution (under 180 ppi) and a Fill that cuts off more than a quarter of
  the photo. Below 150 ppi, or past a quarter cut off, Print asks first (Settings > Printer)

## Zine mode

Build with `--zine` to add a Photo | Zine switch above the print area. Without it the app is unchanged.

    ./build.sh --printer et8550 --zine

`PRINT_STUDIO_ZINE=1` turns it on without a rebuild (and `0` turns it off), like `PRINT_STUDIO_PRINTER`.

Zine mode prints A5 saddle-stitched zines on A4, two pages per side, folded in the middle. Paper, feed, quality,
color and the print queue are the same settings as photo mode, and pages go through the same color conversion.
Prints and zines each have their own paper list (Settings > Papers, Prints and Zines columns), and each mode
remembers the paper last picked in it. Until a paper's Zines box is changed, it follows the Prints box.

**Export from Affinity:** File > Export > PDF, single pages (not spreads), A5, with 3 mm bleed. Don't print to PDF
from the print dialog. The page count should be a multiple of 4; if it isn't, the app offers to add blank pages
before the back cover.

**Print:**

1. Drop the PDF on the Zine view. The checks run at once: errors (wrong size, mixed sizes, page count) block
   printing, warnings (no bleed, images under 240 ppi, CMYK or untagged images, fonts not embedded) don't.
2. Check the sheets in the preview. Page numbers are on screen only.
3. Test sheet prints the back of sheet 1. Turn it over as the app says, then Test front. If one side is upside
   down, switch Back side between Same way (the default) and Turned 180° in Settings > Printer. The app's
   instruction follows it.
4. Print backs. Take the stack out without changing its order, turn it over as the app says, and load it in
   the same feed with the blank side where the printed side was.
5. Print fronts.

Backs print first and fronts last. Each pass goes to the printer as one job, last sheet first, so the last sheet
ends at the bottom of the stack and, after the fronts, the cover is on top. The ET-8550 driver prints a job last
page first, so the app writes the pages the other way round for it. Sheets A to B prints part of a run: to finish
one, or to redo a single sheet (the same number twice); both passes go from B down to A.

**Color:** the zine prints in color with the paper profile and intent from photo mode. Photo mode's black and white
never carries over. When every page of the PDF is black and white, Black and white becomes available and prints
with Epson's black and white photo mode, using photo mode's toning and tone.

With Borderless on, pages run off the outer edges using the PDF's bleed; the fold edge never uses bleed. With it
off, pages are scaled to fit inside the printer's margins and the bleed is ignored. A PDF exported with crop marks
works too: the app uses its TrimBox and BleedBox, so the marks never print.

**Formats:**

- A5 saddle-stitched on A4: one booklet, the sheets nested and stapled in the fold.
- A5 sewn in signatures on A4: the zine is split into small booklets of a few sheets each (Sheets per signature,
  4 by default, so 16 pages). Each one folds on its own; stack them in order and sew through the folds. The last
  signature takes the sheets left over. The preview names the signature and outside sheet of each.
- A6, two per A4: each sheet carries the same A6 spread twice, one above the other. Cut along the middle, then
  fold each half. Each run makes two zines.
- A6, one zine, cut and stacked: two sheets of the same zine on each A4, one above the other, so a 44-page zine
  takes 6 A4 sheets instead of 11. Cut the whole printed stack along the middle, put the top pile on the bottom
  pile, fold each sheet and nest them, sheet 1 outside. With an odd number of zine sheets, the bottom half of the
  last A4 is left empty.

Pages larger than the format with the same proportions are scaled down to it: an A5 PDF prints as an A6 zine at
71%, its bleed shrinking with it. Smaller pages, or pages with other proportions, are refused.

**Creep:** for thicker zines, the inner sheets stick out at the open edge once folded. Creep moves the pages of
each inner sheet toward the fold, from nothing on the outside sheet up to the amount you set on the centre sheet
(of each signature). Roughly the paper thickness times the number of sheets; 0.1 mm per sheet is a start.

## Settings

Settings (Cmd-,) holds what you set once: Papers (which profiles show and their media types), Sheet Sizes, Printer
(the print queue, the checks before printing, PDF options) and General (units, date taken). The Edit… and Sizes…
buttons next to the Paper and Sheet menus open it on their tab. File > Load Test Chart opens the test chart.

## Gamut warning and intent suggestion

- Under Color, "Show colors the paper can't print" paints the colors the chosen paper cannot reproduce magenta on the
  page preview, using the intent and black point setting you have selected. The line under the preview says how much
  of the photo that is.
- The app also checks every photo against the selected paper with Relative Colorimetric. When a lot of it is out of
  gamut it suggests Perceptual, but only if that paper's Perceptual table really renders those colors differently from
  Relative. If it doesn't, it says so instead of suggesting a switch that would change nothing. It also nudges you off
  Saturation and Absolute for photos, and off Perceptual when almost everything fits.
- The check runs on a reduced copy of the preview, so it is quick. It follows the Brightness slider.

## Brightness, contrast and saturation

Three sliders under Color, each -50 to +50, all applied to the print and the preview (and so to the soft proof).
Brightness lifts or darkens the midtones. Contrast adds (or removes) an S-curve. Brightness and contrast keep pure
black and white where they are, so nothing clips. Saturation scales color strength, +50 doubling it and -50 halving it.
They are saved with each print, so Print again restores them, and each photo starts at 0.

Under the gamut note, "Fit colors to paper" looks for the gentlest Saturation setting (never lower than -35) that
leaves 5% or less of the photo outside what the paper can print, then moves the slider there. It is a global change,
so for a photo with a few very vivid colors, easing just those in Photoshop will look better.

## Soft proof

Under Color, "Soft proof: show how it will print" shows the page preview as the chosen paper and intent will render
it. It runs the same photo-to-paper conversion the print uses, then shows those paper values on your screen, so it
follows the intent, black point compensation, brightness and paper you have selected.

"Simulate paper white and black" also keeps the paper's own white and black. Without it, paper white is shown as
screen white. With it, a matte paper looks flatter and slightly warmer, closer to the real print. A screen still can't
show everything about a print (surface, texture, light), so treat it as a guide and not a proof.

The gamut overlay works on top of the soft proof.

## Paper-free color check

    python3 check_color_pipeline.py
    python3 check_color_pipeline.py --app "~/Applications/Print Studio ET-8550.app"

Pushes a patch chart through the same print filters a real job uses, writes the result to a file instead of
the printer, and compares the colors. Uses no ink or paper. It works with any build: it asks the app which
printer it is for and which driver options it sends, and uses that printer's Epson driver. Report goes to
color-check.txt (color-check-et8550.txt for the ET-8550). Add a profile file name to check another paper.

## Tests

    swift test

Checks what the app sends to the printer (every sheet, feed, borderless and quality, against each printer's PPD
and a saved copy in Tests/PrintStudioTests/Fixtures), where the photo lands on the page, the paper media guesses
and names, the sizes a new install starts with, and the resolution and crop warnings. Needs Xcode; build.sh
does not. GitHub runs them on every push. After a deliberate change to the driver options, run
`RECORD_FIXTURES=1 swift test` once and review the fixture diff before committing it.

## Test without wasting paper

"Preview PDF" renders exactly what would be sent and opens it in Preview. Nothing is printed.

## Version numbers

The About box shows "Version 0.2 (57)". The first number is the version, the one in parentheses is the build.

- Build: set by build.sh to the number of commits, so it goes up on its own with every change.
- Version: set by hand in Info.plist (`CFBundleShortVersionString`). Change it when you announce something new.

To put out a new version:

1. Change `CFBundleShortVersionString` in Info.plist (for example 0.1 to 0.2) and commit it to main.
2. On GitHub, open Releases > Draft a new release, create the tag `v0.2` on main, and write a few lines on
   what changed. People who fork or download the app can then tell which version they have.

## Files

- Sources/P900Print: the app (SwiftUI)
- Sources/CLcms2: Little CMS (MIT license) plus a small shim
- EPSON_SC_P900_Series.ppd: reference dump from the installed Epson driver

## Support

Print Studio is free. If you enjoy it, consider collecting a print from [shop.noahkalina.com](https://shop.noahkalina.com).

## License

MIT, see [LICENSE](LICENSE). Little CMS in Sources/CLcms2 keeps its own MIT license (LICENSE-lcms2.txt), and
EPSON_SC_P900_Series.ppd is Epson's file, included for reference only.
