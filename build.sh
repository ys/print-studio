#!/bin/bash
# Builds Print Studio and installs it to ~/Applications.
# The build folder lives outside Dropbox so Dropbox does not sync thousands of build files.
#
#   ./build.sh                                  Kalina Print Studio for the Epson SC-P900
#   ./build.sh --printer et8550                 Print Studio ET-8550 for the Epson ET-8550
#   ./build.sh --printer et8550 --name "Studio" any name; it becomes ~/Applications/Studio.app
#   add --zine for the Photo | Zine switch (imposes and prints A5 zines on A4)
#   add --open to launch it when done
#
# Each name is a separate app with its own settings, papers, print history and Photoshop inbox,
# so builds for different printers can be installed side by side.
set -euo pipefail
cd "$(dirname "$0")"

PRINTER="p900"
NAME=""
OPEN=0
ZINE=0
while [ $# -gt 0 ]; do
    case "$1" in
        --printer) PRINTER="${2:-}"; shift 2 ;;
        --printer=*) PRINTER="${1#*=}"; shift ;;
        --name) NAME="${2:-}"; shift 2 ;;
        --name=*) NAME="${1#*=}"; shift ;;
        --open) OPEN=1; shift ;;
        --zine) ZINE=1; shift ;;
        -h|--help) sed -n '2,12p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
        *) echo "Unknown option: $1 (try --help)" >&2; exit 1 ;;
    esac
done

case "$PRINTER" in
    p900) DEFAULT_NAME="Kalina Print Studio" ;;
    et8550) DEFAULT_NAME="Print Studio ET-8550" ;;
    *) echo "Unknown printer: $PRINTER. Use p900 or et8550." >&2; exit 1 ;;
esac
NAME="${NAME:-$DEFAULT_NAME}"

if [ "$PRINTER" = "p900" ] && [ "$NAME" = "Kalina Print Studio" ]; then
    # The original app: same bundle id and folders as always, so existing settings and history carry on.
    BUNDLE_ID="com.noahkalina.p900print"
    DATA_FOLDER="P900Print"
    HISTORY_FOLDER="P900 Print History"
else
    SLUG="$(printf '%s' "$NAME" | tr -cd 'A-Za-z0-9')"
    [ -n "$SLUG" ] || { echo "The name needs at least one letter or digit." >&2; exit 1; }
    BUNDLE_ID="com.noahkalina.printstudio.$(printf '%s' "$SLUG" | tr 'A-Z' 'a-z')"
    DATA_FOLDER="$SLUG"
    HISTORY_FOLDER="$NAME History"
fi

SCRATCH="$HOME/Library/Caches/P900Print-build"
APP="$HOME/Applications/$NAME.app"
OLD_APP="$HOME/Applications/P900Print.app"

echo "Building $NAME for the $PRINTER (the first build compiles the color engine, give it a minute)..."
swift build -c release --build-system native --scratch-path "$SCRATCH"
BIN="$(swift build -c release --build-system native --scratch-path "$SCRATCH" --show-bin-path)/P900Print"

mkdir -p "$HOME/Applications"
rm -rf "$APP"
[ "$BUNDLE_ID" = "com.noahkalina.p900print" ] && rm -rf "$OLD_APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/P900Print"
cp Info.plist "$APP/Contents/Info.plist"
PLIST="$APP/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleName $NAME" "$PLIST"
/usr/libexec/PlistBuddy -c "Set :CFBundleDisplayName $NAME" "$PLIST"
/usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier $BUNDLE_ID" "$PLIST"
/usr/libexec/PlistBuddy -c "Set :PrintStudioPrinter $PRINTER" "$PLIST"
/usr/libexec/PlistBuddy -c "Set :PrintStudioDataFolder $DATA_FOLDER" "$PLIST"
/usr/libexec/PlistBuddy -c "Set :PrintStudioHistoryFolder $HISTORY_FOLDER" "$PLIST"
if [ "$ZINE" = 1 ]; then
    /usr/libexec/PlistBuddy -c "Add :PrintStudioZine bool true" "$PLIST"
fi
# The version (0.1, 0.2...) is set by hand in Info.plist. The build number is the commit count,
# so it goes up with every change. A copy without git history (a downloaded zip) keeps the number in Info.plist.
if BUILD_NUMBER="$(git rev-list --count HEAD 2>/dev/null)"; then
    /usr/libexec/PlistBuddy -c "Set :CFBundleVersion $BUILD_NUMBER" "$PLIST"
fi
VERSION="$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$PLIST")"
BUILD="$(/usr/libexec/PlistBuddy -c "Print :CFBundleVersion" "$PLIST")"
cp AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"

# A Photoshop script that sends to this app's inbox and opens this app.
SCRIPT="$APP/Contents/Resources/Send to $NAME.jsx"
sed -e "s|\"/P900Print\"|\"/$DATA_FOLDER\"|" -e "s|Kalina Print Studio|$NAME|g" \
    Photoshop/SendToP900Print.jsx > "$SCRIPT"

codesign --force --deep --sign - "$APP"

echo ""
ZINE_NOTE=""
[ "$ZINE" = 1 ] && ZINE_NOTE=", zine mode"
echo "Installed: $APP (version $VERSION, build $BUILD, printer $PRINTER$ZINE_NOTE)"
echo "Photoshop script: $SCRIPT"
if [ "$OPEN" = 1 ]; then open "$APP"; fi
