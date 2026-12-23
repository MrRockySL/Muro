#!/bin/zsh
# Builds Muro in release mode and assembles a proper Muro.app bundle.
# Usage: ./build-app.sh [--install] [--dmg]
#   --install : also copy the bundle to /Applications (replacing any old one)
#   --dmg     : also build dist/Muro-<version>.dmg (drag-to-Applications layout)
set -e

# The one place Muro's version is written. The app bundle, the wallpaper
# extension and the DMG name are all derived from these two lines, and the
# build fails below if the app and the extension ever disagree.
VERSION="6.4"
BUILD="230"

DIR="$(cd "$(dirname "$0")" && pwd)"
APP="$DIR/dist/Muro.app"

# Universal, so every Mac that can run macOS 14 gets a native slice rather
# than only Apple Silicon. Both slices are the same source compiled twice,
# which is why nothing else in the project has to know about Intel: every
# later change reaches both without a second thought. The wallpaper
# extension carries the same two architectures, set in its Xcode project.
echo "==> swift build -c release (universal: arm64 + x86_64)"
# --disable-keychain: SwiftPM otherwise asks the keychain for github.com
# credentials while it fetches Sparkle, and macOS puts up a password box.
SWIFT_BUILD_FLAGS=(-c release --package-path "$DIR" --arch arm64 --arch x86_64 --disable-keychain)
swift build "${SWIFT_BUILD_FLAGS[@]}"

# Ask SwiftPM where it put the binary rather than assuming `.build/release`.
#
# That name is a symlink SwiftPM maintains, and a universal build does not
# write through it: it builds into `.build/apple/Products/Release` while the
# symlink can still point at a scratch path some earlier build used. On
# 2026-09-10 this shipped a two day old app on top of a freshly built
# extension, silently, with the build reporting success throughout. A stale
# binary is the one build failure that looks exactly like a working build, so
# the path is asked for and the copy is checked.
BIN_PATH="$(swift build "${SWIFT_BUILD_FLAGS[@]}" --show-bin-path)"
if [[ ! -f "$BIN_PATH/muro-app" ]]; then
    echo "ERROR: no muro-app in $BIN_PATH" >&2
    exit 1
fi

echo "==> assembling $APP"
rm -rf "$DIR/dist"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

cp "$BIN_PATH/muro-app" "$APP/Contents/MacOS/Muro"
# Mark the app with the SDK it was really compiled against. SwiftPM's
# universal build writes the deployment target (14.0) as the SDK as well, and
# macOS then runs Muro in the older design's compatibility mode: the grey
# window colour, the old greys, and none of macOS 26's Liquid Glass on its
# system parts (owner, 2026-11-20: Muro must look exactly like Apple's own
# apps). The minimum stays 14.0, so who can run Muro does not change.
SDK_VERSION="$(xcrun --sdk macosx --show-sdk-version)"
vtool -set-build-version macos 14.0 "$SDK_VERSION" -replace \
    -output "$APP/Contents/MacOS/Muro.stamped" "$APP/Contents/MacOS/Muro" 2>&1 \
    | grep -v "code signature will be invalid" || true
mv "$APP/Contents/MacOS/Muro.stamped" "$APP/Contents/MacOS/Muro"
if ! otool -l "$APP/Contents/MacOS/Muro" | grep -q "sdk $SDK_VERSION"; then
    echo "ERROR: the app is not marked with SDK $SDK_VERSION" >&2
    exit 1
fi
echo "==> marked as built with the macOS $SDK_VERSION SDK (runs on 14.0 and later)"
# Takes a picture of an imported screen saver that carries none of its own,
# in a process of its own so a broken screen saver cannot crash Muro.
if [[ ! -f "$BIN_PATH/muro-saver-picture" ]]; then
    echo "ERROR: no muro-saver-picture in $BIN_PATH" >&2
    exit 1
fi
cp "$BIN_PATH/muro-saver-picture" "$APP/Contents/MacOS/muro-saver-picture"

# Muro's actions in the Shortcuts app (ShortcutsActions.swift). macOS reads
# them from a list inside the app, never from the code, and Xcode writes that
# list for its own apps but `swift build` does not. This is the same tool Xcode
# runs, on what the compiler noted about each slice. Without the list Muro
# works and its actions are simply not there, so each one is checked for.
echo "==> listing the Shortcuts actions"
ACTIONS_WORK="$DIR/.build/shortcuts-actions"
ACTIONS="$APP/Contents/Resources/Metadata.appintents/extract.actionsdata"
rm -rf "$ACTIONS_WORK"
mkdir -p "$ACTIONS_WORK"
find "$DIR/Sources/MuroApp" -name '*.swift' > "$ACTIONS_WORK/sources"
ACTIONS_FLAGS=()
for arch in arm64 x86_64; do
    find "${BIN_PATH%/Products/*}/Intermediates.noindex/Muro.build/Release" \
        -path "*/muro-app*/$arch/*.swiftconstvalues" > "$ACTIONS_WORK/$arch" || true
    if [[ ! -s "$ACTIONS_WORK/$arch" ]]; then
        echo "ERROR: swift build left no .swiftconstvalues for $arch, so there are no Shortcuts actions" >&2
        exit 1
    fi
    ACTIONS_FLAGS+=(--target-triple "$arch-apple-macos14.0" --swift-const-vals-list "$ACTIONS_WORK/$arch")
done
xcrun appintentsmetadataprocessor --force \
    --output "$APP/Contents/Resources" --module-name muro_app \
    --source-file-list "$ACTIONS_WORK/sources" "${ACTIONS_FLAGS[@]}" \
    --platform-family macOS --deployment-target 14.0 \
    --sdk-root "$(xcrun --sdk macosx --show-sdk-path)" \
    --toolchain-dir "$(xcode-select -p)/Toolchains/XcodeDefault.xctoolchain" \
    --xcode-version "$(xcodebuild -version | awk '/^Build version/ {print $3}')"
for action in SetWallpaperAction PauseAction ResumeAction; do
    if ! plutil -extract "actions.$action.identifier" raw "$ACTIONS" > /dev/null; then
        echo "ERROR: the app has no Shortcuts action $action" >&2
        exit 1
    fi
done

# Sparkle (MIT, THIRD_PARTY_NOTICES.md), which puts a new version of Muro in
# place when Update is pressed (6.4, Updater.swift). The framework goes in
# Contents/Frameworks, where the app looks for it. Its two XPC services are
# for sandboxed apps only and Muro is not one, so they stay out. It is signed
# again below, from the inside out, after the files are final.
FW="$APP/Contents/Frameworks/Sparkle.framework"
SPARKLE_SRC="$BIN_PATH/Sparkle.framework"
if [[ ! -d "$SPARKLE_SRC" ]]; then
    SPARKLE_SRC="$DIR/.build/artifacts/sparkle/Sparkle/Sparkle.xcframework/macos-arm64_x86_64/Sparkle.framework"
fi
if [[ ! -d "$SPARKLE_SRC" ]]; then
    echo "ERROR: no Sparkle.framework in $BIN_PATH or the package's artifacts" >&2
    exit 1
fi
mkdir -p "$APP/Contents/Frameworks"
ditto "$SPARKLE_SRC" "$FW"
rm -rf "$FW/Versions/B/XPCServices" "$FW/XPCServices"
# Its headers are for compiling against it, not for running it; Xcode leaves
# them out of an app the same way.
rm -rf "$FW/Versions/B/Headers" "$FW/Versions/B/PrivateHeaders" "$FW/Versions/B/Modules" \
       "$FW/Headers" "$FW/PrivateHeaders" "$FW/Modules"
if ! otool -l "$APP/Contents/MacOS/Muro" | grep -q "@executable_path/../Frameworks"; then
    install_name_tool -add_rpath "@executable_path/../Frameworks" "$APP/Contents/MacOS/Muro" 2>&1 \
        | grep -v "invalidate the code signature" || true
fi
if ! otool -L "$APP/Contents/MacOS/Muro" | grep -q "@rpath/Sparkle.framework"; then
    echo "ERROR: the app does not link Sparkle" >&2
    exit 1
fi

# What Match the Song hears a browser's songs with (6.4): a small library that
# macOS's own /usr/bin/perl loads, since macOS tells only its own programs what
# plays (NowPlaying/MuroNowPlaying.m, NowPlayingHelper.swift). perl runs as
# arm64e on Apple Silicon, and as arm64e.x1 on the newest macOS, so the library
# has those too. A slice an older macOS does not know is passed over.
echo "==> building the now playing helper"
HELPER="$APP/Contents/Frameworks/MuroNowPlaying.dylib"
HELPER_ARCHS=(x86_64 arm64 arm64e arm64e.x1)
HELPER_FLAGS=()
for arch in $HELPER_ARCHS; do HELPER_FLAGS+=(-arch "$arch"); done
xcrun clang -fobjc-arc -Os -Wall -Wextra -Werror -Wno-unused-parameter -dynamiclib \
    -mmacosx-version-min=14.0 "${HELPER_FLAGS[@]}" \
    -framework Foundation -install_name "@rpath/MuroNowPlaying.dylib" \
    -o "$HELPER" "$DIR/NowPlaying/MuroNowPlaying.m"
for arch in $HELPER_ARCHS; do
    if ! lipo "$HELPER" -verify_arch "$arch"; then
        echo "ERROR: the now playing helper has no $arch" >&2
        exit 1
    fi
done

# macOS 26+ lock-screen renderer. Build it as a real ExtensionKit target so
# ExtensionFoundation installs the correct entry point and actor isolation.
# The private wallpaper framework is loaded only at runtime.
EXT="$APP/Contents/Extensions/MuroWallpaperExtension.appex"
echo "==> building macOS 26+ wallpaper extension"
EXT_DERIVED="$DIR/.build/muro-wallpaper-extension"
xcodebuild \
    -project "$DIR/MuroWallpaperExtension.xcodeproj" \
    -scheme MuroWallpaperExtension \
    -configuration Release \
    -destination 'generic/platform=macOS' \
    -derivedDataPath "$EXT_DERIVED" \
    MARKETING_VERSION="$VERSION" \
    CURRENT_PROJECT_VERSION="$BUILD" \
    build
mkdir -p "$APP/Contents/Extensions"
cp -R "$EXT_DERIVED/Build/Products/Release/MuroWallpaperExtension.appex" "$EXT"

# App icon: the Glass Moon (owner, 2026-10-03), an Icon Composer file with a
# light picture and, for the dark icon, the art alone on macOS's own dark tile
# (system-dark), the same tile Apple's dark icons sit on; a black tile of our
# own looked too black beside them (owner, 2026-10-04). actool turns it into
# Assets.car, from which macOS 26 and later draws the light or the dark icon in
# the Dock and Finder, following System Settings > Appearance > Icon & widget
# style like every other app, and MuroIcon.icns, the light one, for older
# macOS. Inside the app the icon follows Muro's own Appearance setting instead:
# the three pictures in Icon/InApp, read by MuroAppIcon.swift.
echo "==> compiling the app icon"
ICON_OUT="$DIR/.build/app-icon"
rm -rf "$ICON_OUT"
mkdir -p "$ICON_OUT"
xcrun actool --compile "$ICON_OUT" --platform macosx --minimum-deployment-target 14.0 \
    --app-icon MuroIcon --output-partial-info-plist "$ICON_OUT/partial.plist" \
    --target-device mac "$DIR/Icon/MuroIcon.icon" > /dev/null
# actool once dropped dark artwork without a word, so the dark icon is
# checked for rather than assumed.
if ! xcrun assetutil --info "$ICON_OUT/Assets.car" | grep -q NSAppearanceNameDarkAqua; then
    echo "ERROR: the compiled app icon has no dark version" >&2
    exit 1
fi
cp "$ICON_OUT/Assets.car" "$ICON_OUT/MuroIcon.icns" "$APP/Contents/Resources/"
cp "$DIR/Icon/InApp/MuroIcon-Light.png" "$DIR/Icon/InApp/MuroIcon-Dark.png" "$APP/Contents/Resources/"
cp "$DIR/THIRD_PARTY_NOTICES.md" "$APP/Contents/Resources/THIRD_PARTY_NOTICES.md"

# The first-launch welcome's two films (WelcomeView.swift): the Muro moon
# turning, with a see-through background, and the 8 second intro. A build
# without them still works; the welcome falls back to the icon and skips the
# intro.
for film in WelcomeMoon WelcomeIntro; do
    if [ -f "$DIR/Welcome/$film.mov" ]; then
        cp "$DIR/Welcome/$film.mov" "$APP/Contents/Resources/$film.mov"
    else
        echo "warning: Welcome/$film.mov missing, the welcome will do without it" >&2
    fi
done
# The intro's music (WelcomeMusic in WelcomeView.swift). A build without it
# plays the intro silent.
if [ -f "$DIR/Welcome/WelcomeSound.mp3" ]; then
    cp "$DIR/Welcome/WelcomeSound.mp3" "$APP/Contents/Resources/WelcomeSound.mp3"
else
    echo "warning: Welcome/WelcomeSound.mp3 missing, the intro will play silent" >&2
fi
# One frame of the moon, still, for the community step's website card
# (CommunityLinks.swift). Without it the card shows the app icon.
cp "$DIR/Welcome/WelcomeMoonStill.png" "$APP/Contents/Resources/WelcomeMoonStill.png"

# What's New's scenes are drawn on these pictures (WhatsNewScenes.swift),
# 1.3 MB of JPEGs. A build without them draws grey where they go.
if [ -d "$DIR/WhatsNew" ]; then
    cp -R "$DIR/WhatsNew" "$APP/Contents/Resources/WhatsNew"
else
    echo "warning: WhatsNew/ missing, What's New will show grey scenes" >&2
fi

# Muro's languages (issue #62): one folder per language, read by
# Localization.swift, and named in Info.plist below so macOS offers them in
# System Settings > General > Language & Region > Applications. The extension
# carries its own two lines, the names System Settings shows for Muro in its
# Wallpaper pane, which follow the Mac's language.
cp -R "$DIR/Localization/"*.lproj "$APP/Contents/Resources/"
mkdir -p "$EXT/Contents/Resources"
cp -R "$DIR/Localization/Extension/"*.lproj "$EXT/Contents/Resources/"
LOCALIZATIONS=""
for lproj in "$DIR/Localization/"*.lproj; do
    LOCALIZATIONS="$LOCALIZATIONS<string>$(basename "$lproj" .lproj)</string>"
done

# Bundled wallpaper: "Snowfall in Forest" full 4K master + thumb, so a fresh
# install always has one wallpaper playing in the hero (owner decision — 4K
# over DMG size). Sourced from the local library; the id must match
# BundledWallpaper.id in Sources/MuroApp/BundledWallpaper.swift.
BUNDLED_ID="c0b0484f-80b9-40f3-bf02-03cd0886ba82"
# Overridable, because tying the build to the developer's personal library
# means the DMG cannot be built whenever that library is wiped or partial —
# e.g. right after a fresh-install test. Point MURO_LIB at any folder holding
# Masters/<id>.mov + Thumbnails/<id>.jpg.
MURO_LIB="${MURO_LIB:-$HOME/Library/Application Support/Muro}"
if [[ -f "$MURO_LIB/Masters/$BUNDLED_ID.mov" && -f "$MURO_LIB/Thumbnails/$BUNDLED_ID.jpg" ]]; then
    cp "$MURO_LIB/Masters/$BUNDLED_ID.mov"    "$APP/Contents/Resources/BundledWallpaper.mov"
    cp "$MURO_LIB/Thumbnails/$BUNDLED_ID.jpg" "$APP/Contents/Resources/BundledWallpaper.jpg"
else
    echo "ERROR: bundled wallpaper $BUNDLED_ID not found in $MURO_LIB" >&2
    echo "       (Snowfall in Forest must be in the local library — a DMG without" >&2
    echo "       it ships a blank hero on fresh installs)" >&2
    exit 1
fi

# Muro's own interactive wallpapers (issue #59): one folder each, with the
# page, its picture for the cards, its still for the desktop and its name.
# Read by InteractiveWallpapers.builtInEntries. A build without them simply
# has none.
if [ -d "$DIR/Interactive" ]; then
    mkdir -p "$APP/Contents/Resources/Interactive"
    for wallpaper in "$DIR/Interactive/"*/; do
        name="$(basename "$wallpaper")"
        for needed in index.html wallpaper.json thumb.jpg still.jpg; do
            if [ ! -f "$wallpaper$needed" ]; then
                echo "ERROR: Interactive/$name has no $needed" >&2
                exit 1
            fi
        done
        cp -R "$wallpaper" "$APP/Contents/Resources/Interactive/$name"
    done
fi

# What macOS shows if it asks whether Muro may read one of the folders it
# guards. Muro reads a file there in two cases: the desktop picture of somebody
# who uses Muro only for the lock screen, wherever they keep it, and the live
# wallpapers of somebody who moved their download folder there. Each language
# has the same sentence in its InfoPlist.strings.
FOLDER_USE="Muro reads your desktop picture here to keep it on the desktop while a live wallpaper is on the lock screen, and plays the live wallpapers you keep here."
# What macOS shows when it asks whether Muro may listen to the sound the Mac
# plays, which it asks the first time an interactive wallpaper that moves with
# sound is shown. Each language has the same sentence in its InfoPlist.strings.
SOUND_USE="Muro listens to the sound your Mac is playing so an interactive wallpaper can move with it. The sound is never recorded, kept or sent anywhere."
# What macOS shows when it asks whether Muro may use a folder in iCloud Drive,
# Google Drive or Dropbox. It only asks after the person turns on Sync with
# Your Cloud in Settings and picks a folder there, never at install. Each
# language has the same sentence in its InfoPlist.strings.
CLOUD_USE="Muro keeps your likes, playlists, automations, settings and your own live wallpapers in the folder you picked, so all your Macs stay the same."
# What macOS shows when it asks whether Muro may control Apple Music or
# Spotify: only after Match the Song is turned on in Settings, never at
# install. Each language has the same sentence in its InfoPlist.strings.
MUSIC_USE="Muro asks Apple Music and Spotify which song is playing so your live wallpaper can take its colors, and its menu bar buttons can play, pause and change the song."

# Updates inside Muro (6.4, Updater.swift). Sparkle reads the list of
# versions from Muro's own server, beside the catalog, and installs one only
# when its signature matches this public key. The private half is a file on
# the owner's Mac (~/.config/muro/sparkle-private-key) and nowhere else; it
# signs each release's DMG (muro-publish appcast). Muro decides when to look
# (about once an hour) and downloads nothing before Update is pressed, so
# Sparkle's own checking and downloading stay off, and nothing about the Mac
# is sent.
SPARKLE_FEED="https://cdn.murowallpaper.com/appcast.xml"
SPARKLE_PUBLIC_KEY="joU9GfLWJhngpWXAzObHtfqLAyfl4NZl6J3wknCbQwo="

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key>            <string>Muro</string>
    <key>CFBundleDisplayName</key>     <string>Muro</string>
    <key>CFBundleExecutable</key>      <string>Muro</string>
    <key>CFBundleIconFile</key>        <string>MuroIcon</string>
    <key>CFBundleIconName</key>        <string>MuroIcon</string>
    <key>CFBundleIdentifier</key>      <string>com.mrrockysl.muro</string>
    <key>CFBundleVersion</key>         <string>$BUILD</string>
    <key>CFBundleShortVersionString</key> <string>$VERSION</string>
    <key>CFBundlePackageType</key>     <string>APPL</string>
    <key>CFBundleInfoDictionaryVersion</key> <string>6.0</string>
    <key>LSMinimumSystemVersion</key>  <string>14.0</string>
    <key>NSHighResolutionCapable</key> <true/>
    <key>LSApplicationCategoryType</key> <string>public.app-category.entertainment</string>
    <key>NSHumanReadableCopyright</key> <string>Designed &amp; developed by MrRockySL</string>
    <key>CFBundleDevelopmentRegion</key> <string>en</string>
    <key>CFBundleLocalizations</key>   <array>$LOCALIZATIONS</array>
    <key>NSDesktopFolderUsageDescription</key>    <string>$FOLDER_USE</string>
    <key>NSDocumentsFolderUsageDescription</key>  <string>$FOLDER_USE</string>
    <key>NSDownloadsFolderUsageDescription</key>  <string>$FOLDER_USE</string>
    <key>NSRemovableVolumesUsageDescription</key> <string>$FOLDER_USE</string>
    <key>NSNetworkVolumesUsageDescription</key>   <string>$FOLDER_USE</string>
    <key>NSAudioCaptureUsageDescription</key>     <string>$SOUND_USE</string>
    <key>NSFileProviderDomainUsageDescription</key> <string>$CLOUD_USE</string>
    <key>NSAppleEventsUsageDescription</key>      <string>$MUSIC_USE</string>
    <key>CFBundleURLTypes</key>
    <array>
        <dict>
            <key>CFBundleURLName</key>    <string>com.mrrockysl.muro</string>
            <key>CFBundleURLSchemes</key> <array><string>muro</string></array>
        </dict>
    </array>
    <key>SUFeedURL</key>                      <string>$SPARKLE_FEED</string>
    <key>SUPublicEDKey</key>                  <string>$SPARKLE_PUBLIC_KEY</string>
    <key>SUEnableAutomaticChecks</key>        <false/>
    <key>SUAutomaticallyUpdate</key>          <false/>
    <key>SUAllowsAutomaticUpdates</key>       <false/>
    <key>SUEnableSystemProfiling</key>        <false/>
    <key>SUVerifyUpdateBeforeExtraction</key> <true/>
</dict>
</plist>
PLIST

# A mismatched app and appex is the kind of thing nobody notices until an
# install refuses to load the extension, so check it here rather than hope.
EXT_VERSION=$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$EXT/Contents/Info.plist")
EXT_BUILD=$(/usr/libexec/PlistBuddy -c 'Print CFBundleVersion' "$EXT/Contents/Info.plist")
if [[ "$EXT_VERSION" != "$VERSION" || "$EXT_BUILD" != "$BUILD" ]]; then
    echo "ERROR: extension is $EXT_VERSION ($EXT_BUILD), app is $VERSION ($BUILD)" >&2
    exit 1
fi
echo "==> version $VERSION ($BUILD), app and extension agree"

# Nothing in the bundle keeps the marks of where a file came from. The
# welcome music carried the quarantine and where-from marks of its Pixabay
# download, copied straight from the repo, into every build.
xattr -cr "$APP" 2>/dev/null || true

echo "==> ad-hoc codesign"
codesign --force --sign - \
    --entitlements "$DIR/Sources/MuroWallpaperExtension/MuroWallpaperExtension.entitlements" \
    "$EXT"
codesign --force --sign - "$APP/Contents/MacOS/muro-saver-picture"
codesign --force --sign - "$APP/Contents/Frameworks/MuroNowPlaying.dylib"
# Sparkle from the inside out: its installer tool, its helper app, then the
# framework that holds them.
codesign --force --sign - "$FW/Versions/B/Autoupdate"
codesign --force --sign - "$FW/Versions/B/Updater.app"
codesign --force --sign - "$FW"
codesign --force --sign - "$APP"
if ! codesign --verify --deep --strict "$APP" 2>&1; then
    echo "ERROR: the signed app does not verify" >&2
    exit 1
fi
echo "==> signature verified"

for arg in "$@"; do
    case "$arg" in
    --install)
        echo "==> installing to /Applications"
        rm -rf /Applications/Muro.app
        cp -R "$APP" /Applications/Muro.app
        echo "==> installed: /Applications/Muro.app"
        ;;
    --dmg)
        DMG="$DIR/dist/Muro-$VERSION.dmg"
        STAGING="$DIR/dist/dmg-staging"
        echo "==> building $DMG"
        rm -rf "$STAGING" "$DMG"
        mkdir -p "$STAGING"
        cp -R "$APP" "$STAGING/Muro.app"
        ln -s /Applications "$STAGING/Applications"
        hdiutil create -volname "Muro" -srcfolder "$STAGING" -format UDZO -quiet "$DMG"
        rm -rf "$STAGING"
        echo "==> dmg: $DMG"
        ;;
    esac
done
if [[ $# -eq 0 ]]; then
    echo "==> done: $APP  (--install copies to /Applications, --dmg builds the disk image)"
fi
