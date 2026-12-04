#!/bin/bash
# Builds build/Kelvin.app with the camera extension embedded, then signs it.
#
#   scripts/build-app.sh                       ad-hoc signed: everything but the virtual camera
#   TEAM_ID=ABCDE12345 APP_ID=com.you.kelvin \
#   APP_PROFILE=Kelvin.provisionprofile \
#   EXT_PROFILE=KelvinCamera.provisionprofile \
#   scripts/build-app.sh                       team signed: the virtual camera works too
#
# Optional: SIGN_IDENTITY (default: your team's Developer ID Application or Apple Development
# certificate), VERSION, BUILD_NUMBER, CONFIGURATION (release|debug), OUT (default: build).
set -euo pipefail
cd "$(dirname "$0")/.."

APP_ID="${APP_ID:-com.willneve.kelvin}"
EXT_ID="$APP_ID.camera-extension"
TEAM_ID="${TEAM_ID:-}"
VERSION="${VERSION:-$(cat VERSION)}"
BUILD_NUMBER="${BUILD_NUMBER:-$(git rev-list --count HEAD 2>/dev/null || echo 1)}"
CONFIGURATION="${CONFIGURATION:-release}"
OUT="${OUT:-build}"

step() { printf '\033[1m==> %s\033[0m\n' "$*"; }
die() { printf '\033[31merror:\033[0m %s\n' "$*" >&2; exit 1; }

# --- Signing mode -----------------------------------------------------------------------------
if [[ -n "$TEAM_ID" ]]; then
    [[ "$TEAM_ID" =~ ^[A-Z0-9]{10}$ ]] || die "TEAM_ID should be your 10-character Apple team ID."
    [[ -n "${APP_PROFILE:-}" && -f "$APP_PROFILE" ]] \
        || die "Set APP_PROFILE to the provisioning profile for $APP_ID (System Extension capability). See README › Virtual camera."
    if [[ -n "${EXT_PROFILE:-}" && ! -f "$EXT_PROFILE" ]]; then die "EXT_PROFILE not found: $EXT_PROFILE"; fi
    if [[ -z "${SIGN_IDENTITY:-}" ]]; then
        identities="$(security find-identity -v -p codesigning)"
        SIGN_IDENTITY="$(grep "Developer ID Application:.*($TEAM_ID)" <<<"$identities" | head -1 | sed -E 's/.*"(.*)"/\1/' || true)"
        [[ -n "$SIGN_IDENTITY" ]] || SIGN_IDENTITY="$(grep "Apple Development:.*" <<<"$identities" | head -1 | sed -E 's/.*"(.*)"/\1/' || true)"
        [[ -n "$SIGN_IDENTITY" ]] || die "No signing certificate for team $TEAM_ID in your keychain. Set SIGN_IDENTITY."
    fi
    APP_GROUP="$TEAM_ID.$APP_ID"
    APP_ENTITLEMENTS=Packaging/App.entitlements
    EXT_ENTITLEMENTS=Packaging/Extension.entitlements
    SIGN_FLAGS=(--options runtime)
    [[ "$SIGN_IDENTITY" == Developer\ ID* ]] && SIGN_FLAGS+=(--timestamp)
    step "Signing as \"$SIGN_IDENTITY\" for team $TEAM_ID"
else
    SIGN_IDENTITY="-"
    APP_GROUP="$APP_ID"
    APP_ENTITLEMENTS=Packaging/App-AdHoc.entitlements
    EXT_ENTITLEMENTS=Packaging/Extension-AdHoc.entitlements
    SIGN_FLAGS=(--options runtime)
    step "Ad-hoc signing (set TEAM_ID to enable the virtual camera)"
fi

# --- Compile ----------------------------------------------------------------------------------
step "Compiling ($CONFIGURATION)"
swift build -c "$CONFIGURATION" --product Kelvin
swift build -c "$CONFIGURATION" --product KelvinCameraExtension
BIN="$(swift build -c "$CONFIGURATION" --show-bin-path)"

# --- Assemble ---------------------------------------------------------------------------------
step "Assembling $OUT/Kelvin.app"
APP="$OUT/Kelvin.app"
EXT="$APP/Contents/Library/SystemExtensions/$EXT_ID.systemextension"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$EXT/Contents/MacOS"

render() { # template -> output, filling in placeholders
    sed -e "s|__APP_ID__|$APP_ID|g" -e "s|__EXT_ID__|$EXT_ID|g" -e "s|__TEAM_ID__|$TEAM_ID|g" \
        -e "s|__APP_GROUP__|$APP_GROUP|g" -e "s|__VERSION__|$VERSION|g" -e "s|__BUILD__|$BUILD_NUMBER|g" "$1" > "$2"
}

cp "$BIN/Kelvin" "$APP/Contents/MacOS/Kelvin"
cp Packaging/AppIcon.icns "$APP/Contents/Resources/"
render Packaging/App-Info.plist "$APP/Contents/Info.plist"
cp "$BIN/KelvinCameraExtension" "$EXT/Contents/MacOS/KelvinCameraExtension"
render Packaging/Extension-Info.plist "$EXT/Contents/Info.plist"
plutil -lint -s "$APP/Contents/Info.plist" "$EXT/Contents/Info.plist"

if [[ -n "$TEAM_ID" ]]; then
    cp "$APP_PROFILE" "$APP/Contents/embedded.provisionprofile"
    [[ -n "${EXT_PROFILE:-}" ]] && cp "$EXT_PROFILE" "$EXT/Contents/embedded.provisionprofile"
fi

# --- Sign: inside out, never --deep -----------------------------------------------------------
step "Signing"
ENTITLEMENTS_DIR="$(mktemp -d)"
trap 'rm -rf "$ENTITLEMENTS_DIR"' EXIT
render "$EXT_ENTITLEMENTS" "$ENTITLEMENTS_DIR/extension.entitlements"
render "$APP_ENTITLEMENTS" "$ENTITLEMENTS_DIR/app.entitlements"
codesign --force --sign "$SIGN_IDENTITY" "${SIGN_FLAGS[@]}" --entitlements "$ENTITLEMENTS_DIR/extension.entitlements" "$EXT"
codesign --force --sign "$SIGN_IDENTITY" "${SIGN_FLAGS[@]}" --entitlements "$ENTITLEMENTS_DIR/app.entitlements" "$APP"
codesign --verify --strict --deep "$APP"

step "Built $APP ($VERSION, build $BUILD_NUMBER)"
