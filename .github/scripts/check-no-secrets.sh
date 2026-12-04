#!/usr/bin/env bash
# check-no-secrets.sh
# A simple guard against committing credentials. It searches the working tree (not the git
# history) for common token and private-key formats, and fails the pipeline if any are found.
# Run it from the repository root.

# Stop at the first error and treat unset variables as errors.
set -euo pipefail

# Patterns for: GitHub personal/OAuth tokens, GitHub fine-grained tokens, AWS access key IDs,
# PEM private key headers, and Slack tokens. Each one is an extended regular expression.
PATTERNS='ghp_[A-Za-z0-9]{36}|gho_[A-Za-z0-9]{36}|github_pat_[A-Za-z0-9_]{20,}|AKIA[0-9A-Z]{16}|-----BEGIN ([A-Z]+ )?PRIVATE KEY-----|xox[abp]-[A-Za-z0-9-]{10,}'

# Search every file except the git metadata folder and this script itself (which names the patterns).
# `grep` exits 1 when nothing matches, so `|| true` keeps `set -e` from stopping the script early.
HITS=$(grep -rEn --exclude-dir=.git --exclude-dir=build --exclude=check-no-secrets.sh "$PATTERNS" . || true)

# Fail when anything matched, and print each match as a pipeline error annotation.
if [ -n "$HITS" ]; then
  echo "$HITS" | while IFS= read -r line; do echo "::error::Possible secret: $line"; done
  exit 1
fi
echo "OK: no token or private-key patterns in the working tree."
