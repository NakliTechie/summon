# READY-cask — Homebrew cask park wall

**Status:** shipped. The public cask in `naklitechie/homebrew-tap` has installed Summon since 0.6.x, ad-hoc signed. From 0.9.5, `make release` signs with a Developer ID, notarizes and staples the zip, and the cask no longer clears the download quarantine. The steps below are kept as the record of the park wall.

## What exists now

| Artifact | Path |
|---|---|
| Cask template | `packaging/homebrew/Casks/summon.rb` |
| Local install test | `make cask-local` → `packaging/homebrew/test-local-cask.sh` |
| App packager (ad-hoc sign) | `packaging/macos/build-app.sh` → `dist/Summon.app` |
| Bundle id | `tech.nakli.Summon` |

## Unblocked by

1. **Developer ID Application** cert + notary credentials (kept last in the queue by the 2026-08-03 decision; done in 0.9.5, signed locally rather than in CI).
2. `make release` producing `Summon-<version>.zip`, notarized + stapled.
3. GitHub Release `vX.Y.Z` with that zip.
4. Real `sha256` written into the cask; PR to `NakliTechie/homebrew-tap` (or `naklitechie/homebrew-tap`).

## Local verify (no signing keys)

```bash
make cask-local
# installs ad-hoc Summon.app via a file:// cask into Homebrew
brew uninstall --cask summon   # cleanup
```

## Install line

```bash
brew install --cask naklitechie/tap/summon
```
