#!/bin/sh
# patch-runner-icon.sh
# Gives the UI test runner app (BinaryBinoUITests-Runner.app) the faded dev icon (AppIconDev).
# Xcode generates the runner's Info.plist without icon keys, so the home-screen tile falls back
# to the grey placeholder. This script runs as a build post-action of the BinaryBino scheme, which
# starts only after every target is built, so Xcode's own Info.plist copy has already finished.
# It does two things:
#   1. copies the compiled asset catalog (which contains AppIconDev) from the test bundle into
#      the runner's root folder, where iOS looks for icon resources;
#   2. adds the CFBundleIcons / CFBundleIconName keys to the runner's Info.plist.

# Stop at the first error and treat unset variables as errors.
set -eu

# Path to the runner app that Xcode builds for this UI test target.
RUNNER="${BUILT_PRODUCTS_DIR}/BinaryBinoUITests-Runner.app"
# Path to the UI test bundle inside the runner. Its Assets.car holds the compiled AppIconDev set.
XCTEST="${RUNNER}/PlugIns/BinaryBinoUITests.xctest"

# Skip quietly when the runner or its asset catalog does not exist yet (for example during indexing).
if [ ! -d "$RUNNER" ] || [ ! -f "$XCTEST/Assets.car" ]; then
  echo "patch-runner-icon: runner or asset catalog not found yet, skipping"
  exit 0
fi

# Copy the compiled asset catalog into the runner's root folder, where iOS reads icon assets.
cp "$XCTEST/Assets.car" "$RUNNER/Assets.car"

# Path to the runner's Info.plist, which iOS reads at launch and for the home-screen icon.
PLIST="$RUNNER/Info.plist"

# Remove any icon keys from an earlier build so repeated builds give the same result.
/usr/libexec/PlistBuddy -c "Delete :CFBundleIcons" "$PLIST" 2>/dev/null || true
/usr/libexec/PlistBuddy -c "Delete :CFBundleIconName" "$PLIST" 2>/dev/null || true

# Name the icon set at the top level. It must match the .appiconset name (AppIconDev).
/usr/libexec/PlistBuddy -c "Add :CFBundleIconName string AppIconDev" "$PLIST"

# Add the iPhone primary icon dictionary that iOS 11+ uses for the home-screen tile.
/usr/libexec/PlistBuddy -c "Add :CFBundleIcons dict" "$PLIST"
/usr/libexec/PlistBuddy -c "Add :CFBundleIcons:CFBundlePrimaryIcon dict" "$PLIST"
/usr/libexec/PlistBuddy -c "Add :CFBundleIcons:CFBundlePrimaryIcon:CFBundleIconName string AppIconDev" "$PLIST"

# Log the result so the build log shows the patch ran.
echo "patch-runner-icon: added AppIconDev to ${RUNNER}"
