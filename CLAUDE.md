# AGENT

- Reply to the user using their current natural language
- After changing code, run only the tests related to the change. The full test suite is slow and bogs down the machine, so don't run it casually.
- Relay desktop prereleases are published only by pushing a `relay-v<marketing-version>` tag matching `pubspec.yaml` (for example, `relay-v2.0.13`; use a new `-rc.N` suffix for another candidate of the same version rather than moving a pushed tag). `.github/workflows/relay-release.yml` builds and launches macOS, Windows, and Linux installers on native runners, then publishes them as a GitHub prerelease with `latest=false`; never use this tag workflow for the BaoCode stable release or repoint its update manifest.