#!/usr/bin/env bash
# check-apple-only-imports.sh
# Enforces the project rule "zero external dependencies" (CLAUDE.md, core pillar 2).
# It reads every `import` line in the Swift sources and fails if any module is not
# one of Apple's own frameworks. Run it from the repository root.

# Stop at the first error, treat unset variables as errors, and fail a pipeline on a failed pipe stage.
set -euo pipefail

# The only modules the app and its tests may import. All ship with Xcode and the iOS SDK.
ALLOWED=" Foundation SwiftUI UIKit UniformTypeIdentifiers CryptoKit Observation Compression XCTest Darwin "

# Collect the unique top-level module names from every Swift file in the three source folders.
# `grep -h` hides file names, `awk` keeps the module name after `import`, `sort -u` removes repeats.
MODULES=$(find BinaryBino BinaryBinoTests BinaryBinoUITests -name '*.swift' -print0 \
  | xargs -0 grep -h '^import ' \
  | awk '{print $2}' \
  | sort -u)

# Count the modules that are not on the allow list.
BAD=0
# Check each module name against the allow list, surrounded by spaces so partial names do not match.
for module in $MODULES; do
  case "$ALLOWED" in
    *" $module "*) ;;                                   # allowed: an Apple framework
    *) echo "::error::Non-Apple import found: $module"; BAD=$((BAD + 1)) ;;
  esac
done

# Report the result and exit with a failure code when any disallowed module was found.
if [ "$BAD" -gt 0 ]; then
  echo "Found $BAD import(s) outside Apple's frameworks. Remove them or get approval first."
  exit 1
fi
echo "OK: every import is an Apple framework."
echo "Modules seen: $(echo $MODULES)"
