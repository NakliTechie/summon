# Changelog

Notable changes to Summon. Versions follow semver. Releases up to 0.9.4 shipped
ad-hoc signed; from 0.9.5 they are Developer ID signed and notarized by Apple.

## Unreleased

### Fixed

- Web answers to "when is the next …" questions. The prompt now carries today's date, and Summon reads the dates in the results itself: each one with a year, from today on, earliest first, goes to the model with its source. When the model refuses or fails, the card shows the earliest of those dates, said to be found on this Mac, with the words around it. On "when is the next metallica concert?" all 5 runs named 28 January 2027 (4 from the model, 1 from the Mac); before, the model said it could not answer. A refusal worded "I cannot answer this question" no longer gets the "No result above states this answer" line. Dates the page gives about itself or its tickets ("Updated 20 December 2026", "on sale", "published") are left out, a date keeps the day its source wrote, and an answer that names a date is never replaced.

## 0.9.9 — 2026-12-18

### Changed

- Screenshots of documents are named by their heading line, as written ("gift letter", "form w-2 wage and tax statement 2025", "tax invoice"). The heading must sit in the top three lines, name a kind of document, and share a word with the model's own proposal; a negation on that line or just across its line breaks rules it out. On 12 drawn sample documents, 12 names now carry the document type, up from 4.

### Fixed

- Web answers no longer list sources whose link cannot open. Local SearXNG results with a link
  that has no host (such as `http:///go/v1/…`) or is not http or https are dropped before the
  result limit, so the answer still gets its full set of sources.

## 0.9.8 — 2026-12-08

### Changed

- Screenshots get a name far more often: on 8 screenshots that 0.9.7 left unnamed, 17 of 21
  proposed names are now kept, up from 3. A name is words that stand together on one line of
  the screenshot's text, optionally followed by "screenshot" ("whatsapp screenshot").
- A name is stricter about meaning: it never joins words from two places in the text, and any
  "not", "never", "no", "false", "n't" word or "≠" elsewhere on its line, or just across a line
  break, rejects it.
- A screenshot with no text gets its tags without asking the model for a name.

## 0.9.7 — 2026-12-08

### Added

- Web answers to list and ordinal questions ("who was the third prime minister of India") read the
  Wikipedia list article and count the entry on this Mac. The answer card shows the count and the
  page it came from; where the page leaves out acting holders by number, both counts are shown.
  Pages that mark acting holders by colour alone get no count.

### Changed

- Launcher on dark: a lighter blue for the focus ring, chips and selected row; the answer text is a
  step larger than its sources.

## 0.9.6 — 2026-11-29

### Added
- **Screenshots name and tag themselves.** Each new screenshot is read on this Mac with Apple
  Vision (its text and image labels), the local AI proposes a short title, and Summon renames the
  file, keeping the capture time ("indigo flight confirmation 2026-11-29 at 18.40.12.png"), and
  adds Finder tags that Spotlight and Summon search. A name uses only words in the screenshot's
  own text and never drops a "not" between them; Vision's image labels become tags, never names.
  On by default; Settings › General turns it off, and the notice after each rename offers Undo.
  Summon follows each screenshot by its file identity, waits until macOS has finished writing it,
  and never overwrites another file or another app's tags. The last 30 days of renames (at most
  300) are logged in Summon's data folder (`screenshot-renames.jsonl`); screenshot text never
  goes into the usage log. macOS asks once for access to the folder screenshots are saved to.

## 0.9.5 — 2026-11-29

### Added
- **Exa as an opt-in web search provider.** Settings › Search › Web search provider offers
  "On this Mac (private)", the default (your own SearXNG, or Wikipedia when none is set up),
  and "Exa (sends your queries to Exa)". Exa searches the whole web and returns page text, so
  answers have more to work from; its privacy policy says it uses queries to train its models,
  and Settings and the consent prompt say so. Exa asks its own permission: an earlier "Always
  Allow" for the local provider never covers it. Exa works with no key at a free rate limit; an
  optional Exa API key, kept only in Keychain, raises the limit. When Exa fails, the answer
  stops with Exa's error; the query never moves on to Wikipedia, which has its own permission.
  `summon web search` and `summon web answer` follow the same choice, say when a query goes to
  Exa, and need Exa's permission or `--allow-exa` for one query.
- Web requests (SearXNG, Wikipedia, Exa) follow a redirect only to the host the journal
  authorized, and refuse a response from any other host.

### Changed
- **Signed and notarized.** Summon is signed with a Developer ID (Chirag Patnaik, team
  ZLDMS5J4CF) under the hardened runtime and notarized by Apple, so macOS trusts the developer
  and asks only its usual once-only question before the first launch; the Homebrew cask no longer
  clears the download quarantine. Accessibility and microphone grants now carry over to later
  upgrades. The move from 0.9.4 changes the signature once, so re-add Summon under Accessibility
  after this one upgrade.
- The app declares only the two hardened-runtime entitlements it uses: the microphone (voice
  input) and Apple Events (window focus, Get Info, dark mode and Empty Trash run `osascript`).
  The microphone and Apple Events permission texts now describe toggle mode and the 60-second
  limit, and name those actions.

## 0.9.4 — 2026-11-15

### Added
- **Voice in Hindi and other languages.** Settings › General › Listen in picks the language voice
  listens in: Automatic (as before), or any language Apple's recognizers offer, Hindi among them.
  English uses Apple's speech transcriber; other languages use Apple's dictation transcriber. The
  first use of a language shows "Getting the … speech files from Apple" while macOS fetches them,
  and the 60 s listening limit starts only after that. Letting go during that download ends the
  session at once; the download finishes in the background for next time.
- At macOS's limit of 5 reserved speech languages, installing a new one first releases a spare
  reservation (never the chosen or the automatic language), so a sixth language still works.
  First-time language installs take turns, so two voice sessions never compete for that slot; an
  installed language never waits. A new language waits at most 2 minutes behind a download that
  has not finished, then says another download is still running instead of starting beside it.
- Automatic now also covers a Mac set to a language only Apple's dictation recognizer offers
  (Hindi, for example), instead of falling back to US English.

## 0.9.3 — 2026-11-15

Voice and shortcut fixes from four rounds of code review, and test runs that tidy up after themselves.

### Fixed
- **Voice always closes the microphone.** Letting go of the key while voice was starting, or a
  speech error after the microphone opened, could leave it open with nothing left to close it.
  Start and stop now take turns, and every way a session ends goes through the same stop.
- A stopping voice session no longer clears or overwrites a newer one (press-to-start mode).
- The 60 s listening limit counts from when the microphone opens, not from the key press, so the
  first-use permission prompt does not use up recording time.
- Holding ⌥Space while the launcher is already open now starts voice; a tap still closes it.
- Closing Settings while a shortcut was being recorded left every global shortcut off until restart.
- Recording a shortcut while holding the voice key stops voice first, and a key press queued for a
  shortcut that was just turned off is dropped.
- `summon settings set` and imports refuse a shortcut key without ⌘, ⌥ or ⌃, a window-layout
  key, a malformed value or an unknown voice mode; a bad stored value falls back to the default.
  Two Summon shortcuts on one key keep the first and say so in the other's Settings row. Reset (and
  `summon settings delete shortcut.<name>`) is refused when the default key is taken, and swapping
  two shortcuts' keys registers both.
- Summon claims its shortcuts exclusively, so a key another app already holds is reported in its
  Settings row instead of both apps answering. Startup registration errors now show when Settings
  opens, including "Another app uses ⌥Space, so Summon uses ⌃⌥Space".
- Opening and closing the microphone no longer holds a lock across the audio driver, so a slow
  start never delays letting go. Stopping voice waits for setup to end, so nothing of the session
  is left running, and a failed start cancels its speech analysis. A key press macOS queued for an
  old registration is ignored.
- Rebuilding the store from the action journal skips the new shortcut checks, so a history that
  was valid when it was written always rebuilds.
- Test runs no longer leave an empty `summon-fts-*` folder in the temp directory per run.

## 0.9.2 — 2026-11-15

Voice into the launcher, shortcuts you can change, and web answers that name their source.

### Added
- **Voice into the launcher (macOS 26).** Hold ⌥Space past a moment to speak; the search field
  fills as you talk, and nothing runs until you press Enter. A tap still just opens the launcher.
  Settings › General can give voice a key of its own (held, or pressed to start and stop) or turn
  it off. Apple's on-device speech recognition does the transcription: audio stays on this Mac, the
  microphone is open only while you listen, and listening stops after 60 s.
- **Shortcuts you can change.** Settings › General records new keys for the launcher, clipboard
  history and Smart Paste. A key without ⌘, ⌥ or ⌃, a clash with another Summon shortcut, or a
  window-layout key is refused, and a key another app holds is reported in its row.
- **Web answers name their source.** Summon checks which result states the answer and adds
  "From: <title> (<site>)", or says that no result states it. The model is not trusted to cite.

### Changed
- The usage log deletes lines older than 30 days, keeps its files owner-only, and never joins two
  lines. Test runs no longer write to it.

### Fixed
- Smart Paste's check of copied numbers is stricter: a fraction, range, negative, decimal or
  currency the copied text does not state is no longer filled, while phones in dotted, bracketed
  and UK "(0)" forms still match.
- A test or scratch run of Summon can no longer start, stop or remove your real SearXNG.

## 0.9.1 — 2026-11-15

Date questions answered on the Mac, and web search that restarts its own SearXNG.

### Added
- **Calendar questions answered on this Mac.** "What day is 20th nov?", "what day was
  1 jan 2000", "how many days until 25 dec" and "days since 4 july" show a calculator row
  such as "Friday, 20 November 2026 · in 5 days", with no model and no web search. A date
  with no year takes its next occurrence (or its last one for "was" and "since"); a stated
  year is used as written; 29 February goes to a leap year; a date that does not exist gets
  no answer. Apple FM had called 20 November 2026 a Saturday.

### Fixed
- When a web query finds Summon's own SearXNG down or failing, Summon restarts it, at most
  once a minute, and only when the web-search preference is on. A custom search URL you set
  yourself is never restarted.

## 0.9.0 — 2026-11-02

Smart Paste fills forms with Apple Foundation Models, and a round of launcher fixes found by daily use.

### Added
- **Smart Paste with Apple Foundation Models.** On ⌥⌘V the on-device model reads the copied
  text and fills every non-secure field of the form in one pass. A grounding check keeps a
  value only when the copied text states it (case, spacing, lists, URLs, number separators
  and date formats are tolerated), so a made-up talk title or handle is dropped, not filled.
  Fields the model leaves empty go to the verdict service, then the deterministic floor, and
  the whole paste falls back when the model is off, fails or takes over 15 s. Fields now carry
  their row text and position, which Contacts needs: its email and phone rows are both labelled
  "home". On a 9-form resume test set: 86/99 fields right, against 36/99 for the floor.
- The answer card shows web sources as quiet rows: the page title, the site in grey, and a
  small › that opens it. Copy and Insert keep the plain title and address lines.
- An opt-in local usage log, `~/Library/Logs/Summon/usage.jsonl`, for debugging: every action
  with its timing, launcher queries, AI and web steps, and Smart Paste field names. It never
  holds clipboard text or a value no field accepted, and never leaves your Mac. Off by default;
  turn it on with `defaults write tech.nakli.Summon UsageLog -bool true` and restart Summon.
- Opt-in Swift file-name index (`summon files enable|index|status|search|bench`). It crawls
  the home folder with `getattrlistbulk` and stores each distinct name once. Search is
  substring, subsequence and typo-tolerant (Damerau, bit-parallel), and words can match
  folders above a file. It honours `.gitignore`/`.ignore` inside repositories, and every
  other exclusion is listed by `summon files status`. FSEvents keeps it live in the app,
  and a restart replays only what changed. Spotlight stays the default file source.
- Questions about the assistant itself (its instructions, its identity, or attempts
  to replace its role) get a fixed, true answer naming the model in use, without
  calling the model. A small model used to invent a persona for these.

- File-index events (load, replay, autosave, save failures) go to the system log
  under `tech.nakli.Summon`, category `fileindex`; a failed save is logged, not swallowed.

### Changed
- Smart Paste's notice now drops down from the notch on a Mac with one, and shows
  as a pill below the menu bar on other screens. Hovering it keeps Undo on screen.
- Apple Foundation Models now answers first; a running Ollama or LM Studio server is
  the fallback. A cold local server could take over a minute to load its model.
- Model rungs have readable names: `apple-fm`, `local-server`, `mlx` (were `L1`,
  `L2`, `L0`). Existing staged proposals are renamed on first launch.
- Every write an agent makes now waits for your review, over the CLI and the
  socket: any settings key, snippet and quicklink adds, clipboard ingest and pin,
  aliases and favorites. Before, only listed keys and destructive actions staged,
  and aliases and favorites were refused outright.

### Fixed
- The answer card drew blank: its text view had zero width, so the answer was laid out and
  never painted. The width is now set on every layout.
- Pressing Enter while a search for a longer query was still running confirmed a row for an
  older query (typing "How to get to Mars" and Enter opened the Home app). Searches that a
  later keystroke supersedes are skipped, and Enter waits for the results of what is in the
  field; a keystroke after Enter withdraws it.
- The staged-action card's Accept and Reject buttons were cut to "Acc…" and "Rej…", and its
  action box could draw empty.
- Apple Foundation Models answers are no longer awaited forever: after 25 s the web answer
  falls back to the result list. A busy Mac had left the spinner turning for 46 s.
- Link text on the dark panel uses a lighter blue (the brand blue was about 2:1 there).
- `build-app.sh` refuses an output folder that holds an installed Summon.app, and
  every script deletion is limited to the path it created.
- Web search setup on Apple `container` no longer re-downloads the ~700 MB guest
  kernel on every cold start of the runtime; it fetches one only when none is
  installed. With a kernel and the image present, setup takes about 20 seconds.
- `summon settings delete` on a key that does not exist is an error, not "ok deleted".
- `summon clipboard ingest` reports a staged or rejected outcome instead of "ok ingested".

## 0.8.2 — 2026-10-22

Rebuilt with the macOS 26.7.1 SDK and patched certificate stores after the eMudhra CA compromise. No source change from 0.8.1 apart from the version string.

## 0.8.1 — 2026-09-22

Smart Paste that actually fills — verified live on real forms.

### Fixed
- Smart Paste's Accessibility write now lands on real form fields (web forms and
  native cards). 0.8.0 staged a proposal but the write failed; it re-activates and
  refocuses the target, sets the value without an over-strict settable pre-check,
  and verifies focus before any keystroke fallback.

### Changed
- Smart Paste fills directly on ⌥⌘V — no confirmation dialog — then a non-blocking
  toast with Undo. A focus-change guard cancels the fill if focus left the app you
  invoked it on, so a fill never lands in the wrong place.
- The verdict decision call is bounded (3 s); a slow backend falls back to the
  deterministic router instead of stalling the fill.

### Added
- Name and organization extraction (on-device, via NaturalLanguage), so a copied
  contact routes its name and company into the matching fields, not just email/phone.

## 0.8.0 — 2026-09-22

Smart Paste, and Apple's `container` as the default web-search runtime.

### Added
- **Smart Paste (⌥⌘V).** Reads the clipboard, enumerates the frontmost app's
  fields through Accessibility, and routes each value to a field — staged as an
  amber proposal that fills nothing until you confirm. Routing is verdict-first
  (a local, on-device typed-decision service reached over loopback, its egress
  journaled) with a deterministic `NSDataDetector` floor as the fallback, so it
  still works with no model present (removable AI). Secure fields are never
  filled. Measured lift on ambiguously-labelled fields: verdict 8/8 vs the
  deterministic floor 3/8.

### Changed
- Web search now prefers Apple's native `container` runtime and falls back to
  Docker, coherent across setup, teardown, and reconcile. Only takes effect where
  `container` is installed; unchanged on Docker-only hosts.

### Known gaps (documented, not yet closed)
- The Accessibility read/write path and the ⌥⌘V flow are unit- and fake-target
  tested but not yet exercised end-to-end on a real app (a gate-host live check).
- Name/organization extraction is not wired into the live flow yet, so today it
  routes the deterministic entity kinds (email, phone, URL, date, address); the
  verdict lift on names/orgs is proven in the benchmark, not the shipped path.
- The review is a confirmation dialog, not the drawn review surface.

## 0.7.0 — 2026-09-12

The web-search backend lifecycle, hardened against a two-day adversarial run
(`plan/harden-2026-09-10.md`): every claim the surface makes about the
app-owned SearXNG container is now verified before it is said.

### Added
- `summon web remove [--purge-image]` and `summon web status`. Disable now stops
  the app-owned container and keeps its data; Remove deletes the container (and
  its volumes on Docker) and the recorded URL; the image is purged only on request.
- Launch-time reconcile: a backend the user left enabled is restored after a
  crash, reboot, or runtime restart — bounded (3 attempts, 2 s / 5 s backoff),
  cancellable, and only for a container this profile set up.
- Preferences → Search shows the backend state and offers "Remove local backend…"
  with an explicit confirmation and an opt-in image purge.
- Ownership evidence: the container name is global to the runtime, so the
  recorded URL written by Summon's own setup is what lets enable / disable /
  remove act. Another profile sees `owned=no` and is refused.

### Changed
- "Restored at <url>" is said only after the container publishes a live port and
  answers a journaled loopback probe; a port taken by another process is reported
  as unpublished and never recorded.
- A search uses the recorded backend only while it is verifiably running on that
  port right now; otherwise the keyless floor answers with a note. A fallback
  answer from `web answer` names the provider that failed.
- `searxng-up.sh`: inspect → reuse → unpause / start → recreate only after a
  failed start or `SUMMON_SEARXNG_RECREATE=1`; plain `docker run` (no compose
  plugin needed); two racing bring-ups resolve to one container; log tail on failure.
- Paused and crash-looping containers are named as such instead of "stopped".
- The recorded URL and the default store both follow `$HOME`, so an isolated HOME
  can no longer read or delete the real user's state.
- Web verbs reject unknown flags and extra tokens instead of ignoring them.

### Fixed
- `web enable` exits 1 when the backend could not be restored; `web search` no
  longer demands `web.search.baseURL` when a recorded backend exists.
- A subprocess whose helper kept the output pipe open, or whose exit Foundation
  never observed, could park the lifecycle indefinitely; completion now rides on
  the termination handler with a bounded drain and a kill escalation.
- `searxng-down.sh --help` no longer prints a shell directive, and works from any
  directory.

### Removed
- `packaging/searxng/docker-compose.yml` — the Docker path no longer depends on
  the compose CLI plugin.

## 0.6.8 — 2026-08-19

### Added
- Local-first answers that refine against the web. A question is answered
  on-device instantly; once you've granted "Always Allow" web consent, Summon
  then quietly runs a web search in parallel and upgrades the card to a current,
  web-grounded answer with sources — no waiting on the network to see something,
  and no egress before that one-time opt-in.

## 0.6.7 — 2026-08-19

### Fixed
- Web search no longer "does nothing" on first use: the consent dialog took key
  focus, which tripped the launcher's dismiss-on-blur and ordered the panel out
  mid-dialog — so the spinner and answer rendered into an already-hidden window.
  The launcher now stays put across the consent and destructive-confirm dialogs.

## 0.6.6 — 2026-08-09

### Fixed
- Focus returns to the app you were using when the launcher or clipboard-history
  window dismisses — so a copied emoji or clipboard item is ready to paste without
  clicking back into your app.

## 0.6.5 — 2026-08-09

### Added
- Tier-1 local model: Summon silently detects and uses a running **Ollama / LM
  Studio** server (loopback, OpenAI-compatible), preferred over Apple Foundation
  Models — so "Ask local AI" and web-search answers work **without Apple
  Intelligence**, entirely on-machine.

### Fixed
- Web search no longer dead-ends ("could not connect") when a configured SearXNG
  is unreachable — it falls back to the keyless **Wikipedia floor**. Fresh
  installs no longer preset a phantom SearXNG endpoint.

### Changed
- AI is core, not a removable sidecar; Apple Silicon only.

## 0.6.4 — 2026-08-09

### Fixed
- Web search no longer dead-ends on Macs without Apple Intelligence: when no
  on-device model is available to synthesize an answer, it returns the fetched
  web results (links) instead of failing silently. With Apple Intelligence on,
  answers are still synthesized on-device.

## 0.6.3 — 2026-08-09

### Added
- First-run onboarding: four skippable native intro screens (⌥Space · ask
  anything · do things safely · get set up), with the "keep ready at login"
  choice folded into the last screen.
- One-consent full web search: a single opt-in — the onboarding checkbox or a
  Preferences "Set up full web search" button — sets up SearXNG in the background
  (reusing Docker if present, else installing Apple's `container` runtime) and
  turns it on. Non-blocking progress shows in the launcher footer.

## 0.6.2 — 2026-08-09

### Changed
- Action classifier is more robust: strips polite lead-ins ("please", "can you",
  "hey summon", …), recognizes keyword volume levels (mute/silence/max/full) and
  the two-word "screen shot", and honestly declines messaging beyond Mail/Messages
  (WhatsApp/iMessage, dm/reply) instead of guessing.

### Added
- `RoutingBattery1000Tests` — a 1000+-probe routing battery (search vs safe-run vs
  destructive-stage vs honest-decline). Run all batteries with `make battery`.
- Product page: brand sigil and a one-click copy button on the install command.

## 0.6.1 — 2026-08-09

### Changed
- Opt-in SearXNG web search now runs on **Apple's `container` runtime** by
  default (Apple silicon + macOS 26) — Apple-native, no Docker Desktop, no
  license. Docker/colima remains a fallback for Intel or older macOS; force
  either with `SUMMON_SEARXNG_RUNTIME=container|docker`. The loopback-only bind
  (and the sovereignty guard that enforces it) is preserved on both runtimes.
- `searxng-down.sh` on the `container` path removes the instance and reclaims
  its VM disk immediately.
- Docs and product copy updated to reflect the "do the safe thing, confirm the
  destructive thing" action model.

## 0.6.0 — 2026-08-07

- First public cask release: compact ⌥Space launcher, ⌥⇧C clipboard history,
  on-device AI (answers + staged actions), opt-in web search, and a default-off
  agent socket. Fully local — no account, no server, no telemetry.
