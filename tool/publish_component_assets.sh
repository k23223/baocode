#!/usr/bin/env bash
# Called by release workflows after the component build succeeds. All component
# releases are prereleases so GitHub's latest release stays the desktop app.
set -euo pipefail
tag=$1
shift
if gh release view "$tag" --repo "$GITHUB_REPOSITORY" >/dev/null 2>&1; then
  gh release upload "$tag" "$@" --repo "$GITHUB_REPOSITORY" --clobber
else
  gh release create "$tag" "$@" --repo "$GITHUB_REPOSITORY" --target "$GITHUB_SHA" \
    --prerelease --latest=false --title "$tag" --notes "Downloads for $tag."
fi
