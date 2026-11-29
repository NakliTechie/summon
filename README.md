<h1 align="center">Summon</h1>

<p align="center"><b>A sovereign, native macOS launcher with on-device AI.<br>
Summon apps, files, your clipboard, and answers — from one keystroke, on your Mac.</b></p>

<p align="center"><i>One app. macOS Sonoma 14+. No account, no server, no telemetry.</i></p>

<p align="center">
<img alt="Latest release" src="https://img.shields.io/github/v/release/NakliTechie/summon?style=flat-square&color=0F1A1F">
<img alt="License AGPL-3.0" src="https://img.shields.io/badge/license-AGPL--3.0-0F1A1F?style=flat-square">
<img alt="Telemetry: none" src="https://img.shields.io/badge/telemetry-none-0F1A1F?style=flat-square">
<img alt="AI: on-device" src="https://img.shields.io/badge/AI-on--device-0F1A1F?style=flat-square">
</p>

<p align="center"><img alt="Summon — a sovereign, native macOS launcher with on-device AI" src="marketing/social.png" width="840"></p>

**[📖 Visual guide](https://naklitechie.github.io/summon/guide/)** — every screen, captioned and searchable.

## Install

| Platform | Command |
|---|---|
| macOS (Homebrew) | `brew install --cask naklitechie/tap/summon` |

The command taps `naklitechie/homebrew-tap` and installs the app in one step. Or grab the `.zip` from the [latest release](https://github.com/NakliTechie/summon/releases/latest) and drag `Summon.app` to `/Applications`.

Requires **macOS Sonoma 14+** to run; **on-device AI needs macOS 26+ with Apple Intelligence** (without it, the launcher, clipboard, and search work and the AI rung degrades cleanly). Releases from 0.9.5 are signed with a Developer ID and notarized by Apple, so macOS opens them without a warning.

Smart Paste and window arrangement need the **Accessibility** permission, and voice input needs the microphone. From 0.9.5 these grants carry over to later upgrades. Moving from 0.9.4 or earlier to 0.9.5 changes the signature once: open System Settings → Privacy & Security → Accessibility, select Summon, remove it with **−**, then add `/Applications/Summon.app` again with **+**.

Summon can keep a local debug log of what you ask and what it does, in `~/Library/Logs/Summon/usage.jsonl`. It is off by default, never holds clipboard text, and never leaves your Mac. Turn it on with `defaults write tech.nakli.Summon UsageLog -bool true` and restart Summon. Summon deletes lines older than 30 days, and you can delete the file whenever you like.

Press **⌥Space** to open the launcher; it lives in the menu bar and captures your clipboard in the background. The first launch offers **Keep Ready at Login** (on by default). No config file, no account, no restart. Point another tool at it over the local agent socket:

```bash
summon agent version          # the CLI face; the UNIX socket is default-off
```

## Why

You reach for a launcher a hundred times a day, and it either respects that your Mac is yours or it doesn't. Summon keeps everything local: the index, the clipboard, the AI. No account to make, no server of ours to trust, nothing phoning home — not even opt-in telemetry.

**Use something else if:** you want the deepest third-party extension ecosystem — [Raycast](https://raycast.com) (proprietary, cloud AI, account) is far richer. You want a mature, scriptable workflow engine — [Alfred](https://www.alfredapp.com) (proprietary, paid Powerpack) is the standard. You just want app search and nothing more — Spotlight ships with macOS. Summon is for wanting a launcher *and* on-device AI *and* sovereignty in one tool.

## On-device AI, and Smart Paste

Answers come from **Apple Foundation Models**, on your Mac. Ask a question and it answers inline; ask for a safe action ("set the volume to 30") and it runs; ask for a destructive one ("empty the trash") and it stages in amber for one-click Accept. The model never claims an action it didn't run — [how the harness guarantees that](docs/harness.md).

**Smart Paste (⌥⌘V)** reads what you copied — a contact block, a signature — and fills a form's fields by meaning: email into Email, phone into Phone, name into the name field. Clean fields route instantly on-device; anything unclear is decided by a small local model. Every fill is reversible from the toast, and secure fields are never touched.

## File search

Files come from Spotlight by default. An opt-in Swift index searches file and folder names with typo tolerance (`mian` finds `main.rs`), matches words against the folders above a file (`summon pending`), and stays current through FSEvents:

```bash
summon files enable && summon files index    # build once; the app keeps it live
summon files status                          # entries, snapshot size, everything excluded
```

It indexes your home folder and skips, by design: `.git`, `.DS_Store`; Chromium and Electron HTTP caches (`Cache_Data`); `~/.Trash`, `~/Library/Caches`; other apps' sandbox data (`~/Library/Containers`, `Group Containers`, `Daemon Containers`); anything a repository's `.gitignore`, `.ignore` or `.git/info/exclude` excludes. Symlinks are listed, never followed. Folders macOS protects stay out unless Summon has Full Disk Access. Names only; file contents are not indexed.

## Web search and the agent face

Web search is off until you ask for it: a keyless Wikipedia floor by default, opt-in **SearXNG** for full search on Apple's `container` runtime (no Docker Desktop; Docker is a fallback). The first search asks permission; SearXNG may forward the query to its configured upstream engines.

Every capability is reachable by machine: a local CLI and a default-off UNIX socket, each call journaled with `actor=`. Two doors, one core.

## Keys and commands

```
⌥Space                          open the launcher; hold it to speak (macOS 26)
⌥⇧C                             clipboard history (text · image · HTML · RTF)
⌥⌘V                             Smart Paste into the frontmost form
Tab  or  ⌘K                     act on the selected result
⌃⌥ + arrows / U I J K / ⏎ C     arrange the focused window
```

Settings › General changes the launcher, clipboard and Smart Paste shortcuts, how voice starts, and the language it listens in (English, Hindi and the other languages Apple's dictation offers; macOS fetches a language's speech files on first use). Voice uses Apple's on-device speech recognition; audio stays on your Mac, and the microphone is open only while you hold the key.

## Verify it yourself

```bash
make verify    # merge gate: tests, lint, CLI e2e, sovereignty, no-model launcher, latency
```

The gate refuses a network primitive outside the two declared egress files, refuses an AI action that reports success without running, and refuses a launcher that dead-ends when no model is present. Sovereignty and no-model degradation are first-class test gates, run on every merge.

## License

[AGPL-3.0](LICENSE). Founding docs and specs in [`docs/`](docs/) · what shipped in the [CHANGELOG](CHANGELOG.md).
