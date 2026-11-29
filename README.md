<h1 align="center">Summon</h1>

<p align="center"><b>Summon opens apps, files and your clipboard history from one keystroke,<br>
and answers questions with the AI built into your Mac.</b></p>

<p align="center"><i>One app for macOS 14 or later. No account, no server, no telemetry.</i></p>

<p align="center">
<a href="https://github.com/NakliTechie/summon/releases/latest"><img alt="Latest release" src="https://img.shields.io/github/v/release/NakliTechie/summon?style=flat-square&color=0F1A1F"></a>
<a href="LICENSE"><img alt="Licence AGPL-3.0" src="https://img.shields.io/badge/license-AGPL--3.0-0F1A1F?style=flat-square"></a>
<img alt="Telemetry: none" src="https://img.shields.io/badge/telemetry-none-0F1A1F?style=flat-square">
<img alt="AI: on-device" src="https://img.shields.io/badge/AI-on--device-0F1A1F?style=flat-square">
</p>

<p align="center"><img alt="The Summon card: a native macOS launcher with on-device AI, with no account, no server and no telemetry" src="marketing/social.png" width="840"></p>

## Install

| | |
|---|---|
| **Homebrew** | `brew install --cask naklitechie/tap/summon` |
| **Download** | `Summon-<version>.zip` from the [latest release](https://github.com/NakliTechie/summon/releases/latest). Unzip it and drag `Summon.app` to Applications. |
| **Source** | `git clone https://github.com/NakliTechie/summon && cd summon && make app` builds `dist/Summon.app`. |

Press **⌥Space** to open the launcher. Summon lives in the menu bar and keeps your clipboard history in the background. The first launch asks whether to start Summon at login, with Keep Ready at Login selected. There is no config file and no account to create.

Answers and voice input need macOS 26 on a Mac with Apple Intelligence. On an older Mac the launcher, clipboard and search still work, and the launcher says that the AI is unavailable. Apple notarises every release from 0.9.5, so macOS trusts the developer; it asks once, as for any downloaded app, before the first launch.

Smart Paste and window arrangement need the Accessibility permission, and voice input needs the microphone. These grants carry over to later upgrades. An upgrade from 0.9.4 or earlier changes the app's signature once, so remove Summon under System Settings › Privacy & Security › Accessibility with **−** and add `/Applications/Summon.app` again with **+**.

Every screen, with a caption: **[the visual guide](https://summon.naklitechie.com/guide/)**.

## Why

You open apps, find files and paste the same text many times a day. Launchers that add AI usually send your words to a cloud service and ask you to sign in first. Summon keeps the index, the clipboard history and the AI on your Mac. It has no account, no server of ours and no telemetry, not even an opt-in one.

The AI answers questions and runs safe actions such as "set the volume to 30". A destructive action such as "empty the trash" waits in amber until you click Accept. The success message comes from the code that ran the action, never from the model, so Summon never reports an action it did not perform. [The action harness](docs/harness.md) explains how, and names the tests that hold it.

Use [Raycast](https://raycast.com) if you want a large extension store and accept cloud AI with an account. Use [Alfred](https://www.alfredapp.com) for its mature workflow engine. Spotlight is enough if you only want app search.

## Ask, calculate and speak

Type a question and Apple Foundation Models answers it on your Mac. Date questions such as "what day is 25 dec" or "how many days until 1 jan" get a calculator row worked out on your Mac, with no model and no web search. The calculator also handles sums and unit conversion.

Hold ⌥Space to speak instead of typing. Apple's on-device speech recognition fills the search field as you talk, and nothing runs until you press Enter. Audio stays on your Mac, and the microphone is open only while you hold the key (or, in toggle mode, until you press it again), for at most 60 seconds. Settings › General picks the language: English, Hindi, or any other language Apple's dictation offers. macOS fetches a language's speech files the first time you use it.

## Smart Paste

Copy a contact block or an email signature, click into a form, and press **⌥⌘V**. The on-device model reads what you copied and fills each field by meaning: the email into Email, the phone number into Phone. Summon keeps a value only when the copied text states it, so the model cannot add a made-up title or handle. Secure fields such as passwords stay empty, and Undo on the notice reverses the fill.

## Search the web and your files

Nothing goes to the web until you allow the first search. By default Summon searches Wikipedia, which needs no key. For full web search, Set up full web search, under Settings › Search, installs a private SearXNG, a search engine that runs on your Mac in Apple's `container` runtime, with Docker as a fallback. SearXNG then forwards your query to the search engines it is set up to use. Each web answer names the page that states it, or says that no result states it. If you prefer reach over privacy, Settings › Search can send queries to Exa, a search company, instead; Exa asks its own permission, and its privacy policy says it trains its models on queries.

Files come from Spotlight. An opt-in file-name index adds typo tolerance (`mian` finds `main.rs`) and matches words against the folders above a file. It reads names only, never file contents, and skips `.git`, caches, other apps' sandbox data and anything a repository's `.gitignore` excludes.

## Screenshots name themselves

Take a screenshot and Summon reads it on your Mac with Apple Vision, then renames it from what it shows, keeping the capture time: `indigo flight confirmation 2026-11-29 at 18.40.12.png`. A name keeps only words the screenshot shows. Summon also adds Finder tags such as `receipt`, so Spotlight and Summon find it. Undo on the notice puts the old name back, and Settings › General turns it off.

## Keys and commands

```
⌥Space                        open the launcher; hold it to speak (macOS 26)
⌥⇧C                           clipboard history: text, images, HTML and RTF
⌥⌘V                           Smart Paste into the form in front
Tab  or  ⌘K                   act on the selected result
⌃⌥ + arrows, U I J K, ⏎, C    arrange the focused window
```

Settings › General changes the launcher, clipboard and Smart Paste shortcuts and how voice starts. The command-line tool builds from source; the app does not install it:

```
swift build -c release --product summon-cli     # builds .build/release/summon-cli
summon-cli files enable && summon-cli files index   # turn on the file-name index
summon-cli files status                         # entries, size and every excluded folder
summon-cli ai status                            # which AI model is available
summon-cli ai list-staged                       # actions waiting for your Accept
summon-cli web status                           # which search backend answers
defaults write tech.nakli.Summon UsageLog -bool true   # local usage log; restart Summon
```

The usage log is off by default. It writes to `~/Library/Logs/Summon/usage.jsonl`, never holds clipboard text, never leaves your Mac and drops lines older than 30 days. Settings also has a default-off local socket, so other programs on your Mac can drive Summon. Every action from the tool or the socket goes into a local journal with the name of who asked, and an agent's changes wait for your Accept.

## Verify it yourself

```
make verify    # tests, lint, CLI end to end, network check, no-model launcher, latency
```

The gate fails when Swift code opens a network connection outside the three files that declare it (`LocalModelClient`, `VerdictClient` and `WebSearch`). It also fails when an AI action reports success without running, or when the launcher reaches a dead end on a Mac with no AI model. GitHub Actions runs `make verify` on every push to `main` and every pull request.

## Licence

[AGPL-3.0](LICENSE).

[The visual guide](https://summon.naklitechie.com/guide/) · spec and roadmap: [`docs/`](docs/) · the action harness: [docs/harness.md](docs/harness.md) · changes: [CHANGELOG.md](CHANGELOG.md)
