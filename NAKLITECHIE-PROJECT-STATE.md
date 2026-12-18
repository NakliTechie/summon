# NAKLITECHIE-PROJECT-STATE — Summon

## Status

**2026-12-18, morning** — **0.9.9 released** (tag `v0.9.9`, notarized submission 665798c3 accepted, tap `266abd8`, downloaded asset hash matches the cask `5305d770…`) and installed here from the tap; `spctl` says Notarized Developer ID. Holds document heading mode for screenshot naming (`4c095b9`: `make verify` green, two Codex rounds, 4 findings fixed; 12 of 12 drawn documents named with their type, one run) and the hostless web-source fix (`6718b5b`). Not yet tried on real scans.

**2026-12-17, morning** — On `main`, unreleased: web sources whose link has no host or is not http(s) are dropped before the result limit (`6718b5b`); the mdfind timeout test's helper waits idle. `make verify` exit 0; Codex cold review found no bugs and its four URL cases were added (WebSearchTests 13/13 after). Which SearXNG engine emits hostless links is unknown (Docker was off). Document-type check through screenshot naming: the model named the type in 11 of 12 drawn documents, the grounding check kept 4; details in `plan/pending.md`. File-index timing skipped: load average 7–8.

**2026-12-08, evening** — **0.9.8 released** (tag `v0.9.8`, notarized submission 7e5246a0 accepted, tap `fcde9ae`, downloaded asset hash matches the cask `f8215321…`) and installed here from the tap; `spctl` says Notarized Developer ID and `app.launch` logs 0.9.8 at 16:13 IST. Holds the screenshot naming fix below; code unchanged from `567c768` apart from the version string.

**2026-12-08, later** — Screenshot naming diagnosed and fixed (`2d7b34b..567c768`, shipped in 0.9.8). The usage log showed the model answering and the grounding check rejecting: 24 Apple FM titles on 8 unnamed screenshots, 3 kept; 14 rejections were an added word (mostly "screenshot"), 7 were words from separate places. Fix: a title is one run of one line plus an optional trailing "screenshot", the prompt asks for that shape, no model call without text; joins from two places were removed after review rounds kept finding joins that misstated a screenshot. Same 8 screenshots after: 17 of 21 kept. Nine Codex review rounds; rounds 6 to 9 found only missing negation words or symbols, each added with a test. Known limit: the negation list is fixed (English, some Hindi, words ending n't, ≠ != <>). `make verify` passed at `567c768`.

**2026-12-08** — **0.9.7 released** (`e0371d3`, tag `v0.9.7`, notarized submission 2f7b6aa3 accepted 09:05 IST, tap `6f8c2d0`, asset hash matches the cask) and installed here from the tap; `app.launch` logs 0.9.7. Before the release: `main` pushed (`945a29e..6d49839`). Every `make verify` step passed at `6d49839`; `latency-hard` passed when rerun alone (314 ms) after the full run's live-Spotlight sample hit 2,056 ms at load 10. Five Codex review rounds; the fifth found nothing.

- Web answers to list and ordinal questions read one Wikipedia "List of" article and count the entry on the Mac. A numbered list counts by its numbers across section tables; unnumbered tables count in page order, acting holders apart when rows say so. A list that marks acting holders by colour only gets no count. When the Mac has a count, the card shows only the count line, which names its page. Live: India's third PM (both counts), France's third president (MacMahon), India's fifth president (no count; the model's sourced answer).
- Launcher on dark: lighter blue (#6FA8F0) for the focus ring, chips and selection; answer text 13 pt, sources 12 pt. Not yet seen in the live panel by the owner.
- The network gate declares the Wikipedia page reader. Four timing tests allow for setup under load.

**2026-11-29** — **0.9.5 released** (`0590b4d`, tag `v0.9.5`, notarized submission 386b5411 accepted 13:23 IST, tap `186a929`) and installed here: Developer ID signing and notarization (Apple accepted the first submission), Exa as an opt-in web search provider, public pages rebuilt (README, site, guide captions, no private references). Seven Codex review rounds on the batch; the last (688210d) found nothing.

**2026-11-02, later** — **0.9.0 released** (`c3aa2cd`, tag `v0.9.0`, GitHub release with `Summon-0.9.0.zip`, tap `19d001d`) and installed on the M4 Pro from the tap. Six Codex review rounds; the last four edge cases are queued for 0.9.1. The usage log ships off by default (opt-in defaults key `UsageLog`).

**2026-11-02** — `make verify` passed (exit 0; lint 0 violations in 223 files; live-Spotlight 795 ms on the first sample under load 3.5, 236 ms on the settled retry). Today's build is installed over the 0.8.0 daily driver.

- Smart Paste: Apple FM fills the form first, every value checked against the copied text (`SmartPasteGrounding`), then verdict and the floor fill what it leaves empty. Resume fixture: 86/99 with the check, 84/99 without, 36/99 floor; the check dropped both made-up speaker values and no correct one. Fields now carry their row text and position for the model. Live ⌥⌘V check owed.
- Launcher fixes found from the usage log: the answer card's text view was 0 wide (answers drew blank), and Enter could confirm a stale result while a later keystroke's search ran; both fixed with regression tests that fail without the fix. `make verify` exit 0 afterwards (lint 0 violations in 225 files; live-Spotlight p95 358 ms).
- Local usage log in `~/Library/Logs/Summon/usage.jsonl`: every action with timing, launcher queries, AI and web steps, smart-paste fields and fills (decision below).

**2026-10-31** — CPU-only batch on `main` (`17efbb2`..`f9dcddd`), `make verify` passed (exit 0; lint 0 violations in 218 files; live-Spotlight p95 451 ms on the first sample):

- Smart Paste extractor experiment: Apple FM filling the form directly 84/99 against 36/99 for the deterministic floor (`93ab18d`); Apple FM is the form filler (decision below).
- File-index recall against `rg` ground truth (`scripts/file-index-recall.py`) with fff scored beside it (`bench/fff-harness`, tooling only): on a large source tree, in-scope recall 1.000 on 5 of 6 queries and 0.998 on the sixth.
- File index skips Chromium/Electron `Cache_Data` and logs each save's lock wait, compaction and write times; `web status` names runtimes found empty; `latency-hard` retries a Spotlight miss after the load settles; the flaky clipboard UI test waits for loaded rows; README re-grant note.
- Contacts edit cards read through Accessibility: phone and email fields carry only a "mobile"/"home" row label, so the floor fills the phone and leaves "home" empty.

**2026-10-30** — `main` = 0.8.2 plus the unreleased 2026-10-30 commits, `make verify` passed per batch (`latency-hard` run alone after post-build load):

- Swift file-name index, layer 1 (opt-in), merged from the 2026-10-11 branch. The first live app pass deadlocked (`apply()` held the service lock across a blocking `open()`); fixed in `f6ebb23` (no I/O under the lock, 5 s time limit per rescan listing, bounded Quit). Second live pass on the real home folder passed: autosave, Quit in 1.8–1.9 s with a save, FSEvents replay at relaunch. The blocking folder was an Electron app's `Cache/Cache_Data` under `~/Library/Application Support` (skipped and logged). Lifecycle logging under `tech.nakli.Summon` / `fileindex`.
- Every agent write stages (A9/A10); missing-key settings deletes are rejected (B15). Extensions keep the elevated-only rule.
- Apple Foundation Models answers first; rung names `apple-fm` / `local-server` / `mlx` with a staged-proposal migration (checked on a copy of a real store). Meta-queries get a fixed, true answer before generation; verified live on Apple FM.
- `searxng-up.sh` no longer re-downloads the ~700 MB container kernel on every cold start; the Apple `container` web lifecycle passed live on this Mac (container 1.6.1).
- Smart Paste's notice hangs from the notch (pill on other screens); placement read back from the window server on both displays.
- Script deletions guarded to the paths they create (LOGIC-01); resume-to-form fixture (9 cases, 99 scored fields) for the extractor experiment.

**2026-09-22** — **Smart paste** (entity-and-target-aware clipboard fill) + **Apple-container default**, on `main`, `make verify` green:

- Smart paste, ⌥⌘V: reads the clipboard, enumerates the frontmost app's fields via Accessibility, routes each value to a field, stages an amber proposal, and writes accepted fills back via AX on explicit confirm — no auto-fill. Router is verdict-first (the separate `verdict` loopback typed-decision daemon, NakliTechie/verdict, `POST /v1/systemone`, journaled `.localModel` egress through the declared `VerdictClient`) with a deterministic NSDataDetector floor as the removable-AI fallback. Live benchmark: verdict-fm 8/8 vs deterministic 3/8 on ambiguously-labelled fields; verdict-fm is the default; another local router was deprioritised after it underperformed.
- `/harden-nt` (local record, 2 rounds, homogeneous-but-isolated): one real defect found and hardened — duplicate field ids trapped the review label map (`Dictionary(uniqueKeysWithValues:)`), fixed with `SmartPasteService.fieldLabels`, check proven red (`Fatal error: Duplicate values for key`); the accept/reject actor gate's check proven to bite. X2 (verdict field-limit fallback) and X3 (injection-in-state) parked untested.
- Web-search runtime default switched to Apple `container`, Docker fallback — coherent across `WebSearchBackend.inspect`, `searxng-up.sh`, and the already-container-first `searxng-down.sh`; locked by a test. Only activates where `container` is installed (unchanged on this Docker-only host).
- Owed before ship: gate-host `/live-check-nt` (AX read/write + verdict live path + the container default, on a container-capable Mac with Accessibility granted); name/org extraction so the real flow reaches verdict's lift; a drawn review panel replacing the NSAlert.

**2026-09-12** — **0.7.0** released: the web-search backend lifecycle after `/harden-nt` (local record, 3 rounds, 9 isolated agents, 44-path map grown to 62):

- Every claim the surface makes about the app-owned SearXNG container is verified before it is said: live port binding + journaled loopback health probe before "restored at"; a search uses the recorded backend only while it is running on that port right now; fallback answers name the failed provider.
- Ownership by evidence, not by name: the recorded URL written by Summon's own setup gates enable / disable / remove; another profile sees `owned=no` and is refused. Found the hard way — two isolated runs (an agent's, then `make cli-e2e`'s) deleted the live container mid-test.
- `$HOME` is honored for both the recorded URL and the default store; unknown flags rejected; `web remove|status` added; paused / crash-looping / unpublished states named; `searxng-up.sh` unpauses instead of recreating, uses plain `docker run`, resolves create races; volumes removed with the container; help text fixed.
- Subprocess runner: termination-handler completion, bounded drain, kill escalation — a launch-time reconcile had parked ten minutes in `waitUntilExit` (sampled) after a `docker start` hung against a squatted port.
- Black-box seam: `SUMMON_TOOL_DIRS` + `scripts/fake-docker` let `make cli-e2e` drive the lifecycle without a daemon, and keep it from ever touching the developer's real runtime.
- 13 hardening commits, each check proven red by reintroducing its defect before green. `make verify`: 484 tests, 10 live-gated skips, 0 failures; lint 0 / 183. Live control pairs on Docker 29.4.3 green (paused, squatter, kill/restore, foreign profile, volumes, concurrent create). Not exercised live: Apple `container` runtime (not installed on this host), daemon-down paths.

**2026-09-10** — SearXNG lifecycle hardening, from the `apple/container` Discussion #2223 community reply:

- `searxng-up.sh` now follows inspect → reuse if healthy → start if stopped → recreate only after a failed start or `SUMMON_SEARXNG_RECREATE=1`, on both runtimes; a stale recorded URL or a transient health failure no longer deletes the container. Failure prints the runtime's last 40 log lines and leaves the container for inspection.
- `WebSearchBackend` (SummonCore): runtime-agnostic inspect/reconcile/stop/remove over the one app-owned container by name. Bounded recovery (3 attempts, 2 s/5 s backoff, cancellable). Never `container system stop`; Docker Desktop never launched; the Apple runtime is booted only when a recorded URL proves Summon's own setup ran.
- App: `WebSearchLifecycleController` reconciles the persisted preference with the observed backend at launch and on toggle; Preferences → Search gains a backend status row and "Remove local backend…" (confirmed, image purge opt-in). CLI: `web enable` restores, `web disable` stops and keeps data, `web remove [--purge-image]`, `web status`; agent actor stays staged.
- `WebSearchInstaller` failure reasons carry the script's output tail; `SubprocessRunner` drains its pipe concurrently and takes an optional timeout.
- `make verify`: 461 tests, 10 live-gated skips, 0 failures; SwiftLint 0 violations / 182 files; shellcheck clean on both scripts. 21 new `WebSearchBackendTests`, 1 new installer test.
- Not exercised live: Apple `container` is not installed on this host (Docker only). Stop → relaunch → restored and remove → not set up remain for the gate host.

**2026-08-31** — AI-core truth and Apple-outreach cleanup on `main`:

- Removed the phantom `SUMMON_AI_ENABLED` contract and dead executable compile branches; `SummonAI` is an unconditional app/CLI dependency.
- Added `make no-model-launcher` to exercise degraded launcher copy, fetched-link fallback, and the always-core package graph.
- Reconciled README, agent instructions, the three-file spec bundle, source comments, and current ladder state with the 2026-08-09 AI-core/local-only decision.
- Removed the unused cloud/BYOK rung case; retained the serialized `L0`/`L1`/`L2` names and current priority until a separate decision settles migration and order.
- Corrected public web-search language: explicit opt-in may install Apple `container` through Homebrew; loopback SearXNG may forward queries to configured upstream engines.
- `make verify`: 439 tests, 10 skipped live-gated tests, 0 failures; SwiftLint 178 files, 0 violations; no-model, extension omission, walkthrough, network sovereignty, version consistency, and hard latency stages passed.
- Prepared channel-specific `apple/container` and Foundation Models posts outside the repository; publication follows the pushed cleanup.

**2026-08-06** — Post daily-driver session on `main` (@ `4b236e4`):

- Brand: sigil mark shipped (flowing cyan "S" + gem on teal-black squircle); SVG masters + macOS iconset/`.icns` + menu-bar template + size set in `assets/brand/sigil`; app icon wired into `build-app.sh` + `Info.plist`; new build installed and running (`⌥⇧C` + sigil icon; installed binary SHA matches the build)
- Native guide: the 2026-08-05 checklist turned into task-based `GuideContent` entries (clipboard controls, Clear History, ignored apps, window layouts, CJK, resident/relaunch/Quit)
- Native creation: launcher-inline `Create snippet…`/`Create quicklink…` (`CreateActionCatalog` + `LauncherPanelController+Create`); CLI retained as fallback
- External purge: resolved as a phantom — 47 walkthrough fixtures purged via the journaled CLI (actor=user); 50 real clips intact; the isolation seam had already stopped new pollution
- Direction: two-app north star — Summon stays the fast launcher (no chat); chat + a GP-assistant live in a separate companion app over the agent socket. Diagram in `assets/architecture/`; vision doc §8 addendum
- Apple Foundation Models (L1): verified available now on the M4 gate host (macOS 26.5.2, 3B/2-bit) — a wiring task, not a wait
- Search: reframed as RAG grounding for on-device synthesis (Foundation Models Tool protocol, query-only egress); opt-in provider ladder (BYO-key RAG API default · user SearXNG alt); stays default OFF
- `make verify` green across the session

**2026-08-05** — Daily-driver shell on `main` (v0.6.x):

- Compact launcher (⌥Space): collapsed until type; dismiss on resign key
- Clipboard: resident image/HTML/RTF/text capture, explicit first-run login choice, dedicated history **⌥⇧C**
- Clipboard privacy checkpoint: 500 unpinned cap, delete/clear/dedupe journal scrubbing, 0700 container, 0600 database
- Clipboard controls: Clear History and editable app-name/bundle-ID ignore list
- Clipboard correctness: self-write suppression, reuse-to-top, unpin, filter reset, explicit mutation errors, dual-source ignore matching
- Rich clipboard correctness: privacy-before-read, 25 MiB cap, flavor-preserving copy, payload-hash dedupe, bounded intake, metadata pages, lazy thumbnails, and replay-stable redaction
- Search: app ranking/symlink fixes, emoji seed, app icons, calc crash fix
- Launcher correctness: stale-work cancellation, marked-text key handling, off-main effects, destructive confirmation metadata, and truthful module rows
- Search filters: unknown colon tokens stay text; live Spotlight results apply modified-date bounds
- Broad Spotlight output drains concurrently and retains a bounded first-result prefix
- Recents and aliases retain invocation paths and payloads
- Hotkey dispatcher fixed for multi-hotkey
- Primary and fallback launcher hotkeys preserve a resident status-item fallback
- Focused-window layouts use the primary-display AX origin and a 13-action ⌃⌥ shortcut map on the active Space
- Agent socket and CLI faces are default OFF, same-UID scoped, live-revocable, actor-journaled, sensitive-read gated, and propose-only for elevated actions
- Extension registry, manifest, grant, and JSC paths remain development seams; R1 executables expose no extension surface
- Store mutation journaling, import/export, FTS consent, replay recovery, and app/CLI contention use atomic and bounded paths
- The empty launcher exposes five routable starters plus persisted recents and favorites
- Preferences route to five task groups; fixture App Intents, Calendar, and menu-item search remain hidden from production
- The experimental packaged-model seam uses immutable official revisions, full artifact digests, exact-model consent, quarantine, and bounded user-managed MLX/Hugging Face processes
- The native launcher offers explicit AI staging on missed natural-language queries, retains edit/accept/reject review, and exposes ladder availability through AI Status
- `make verify` requires the full suite, no-model launcher checks, CLI e2e, lint, extension omission, walkthrough, network sovereignty, version consistency, and hard latency
- Brand concept v1 uses the sigil-violet portal-and-spark direction; application asset integration remains open

**Not** notarized / public cask yet. **Phase H** (Dev ID) remains last.

## No-progress escalations

### 2026-08-05 — external purge handoff

- Failure: Chunk 1 requires purge predicates, execution time, before/after counts, non-target survivor proof, and explicit ownership transfer.
- Tried: I searched project-local handoff artifacts across three resumed goal turns; no purge result existed.
- Tried: I inspected the recent task registry twice; no separate Summon purge task existed.
- Tried: I preserved the real store and gathered only no-store native-host facts.
- Unblock: provide the purge handoff, transfer ownership for read-only verification, or waive Chunk 1 evidence.
- **Resolved 2026-08-06:** phantom — no external owner existed. The target was walkthrough fixtures (16 `WT` quicklinks + 16 `wt` snippets + 15 `summon-cli` clips, all timestamped pre-isolation ≤2026-08-04), not the recorded `hello-cspine`/`Example`/`cspine.cli` predicates. User authorized a read-only inspection; 47 fixtures purged via the journaled CLI; the 50 real clips were preserved. Chunks 1 & 3 were never truly blocked.

## Roadmap honesty

- [~] Earlier security batches established seams. Residual verifier: close the AI, extension-runtime, and native chunks with their named live gates.
- [~] R0 image/rich clipboard code paths have automated coverage. Residual verifier: real-Mac screenshot, rapid-copy, target-app paste, broad RTF, rendered-error, and VoiceOver walkthrough.
- [ ] Phase H notarization, public cask, and Developer ID remain a stop-line requiring explicit approval.

Working notes (pending list, workplan) are kept outside the repository.

## Decisions

| When | Decision |
|---|---|
| 2026-11-29 | **Developer ID + notarization: done from 0.9.5** (replaces the 2026-10-30 "not yet"). `make release` signs with the Developer ID under the hardened runtime (entitlements: audio-input, apple-events), notarizes, staples and checks with Gatekeeper; `make release-finish` completes a submission Apple held past 30 minutes. The cask no longer clears the quarantine; grants carry over between signed versions. Apple accepted the first submission on 2026-11-29 (about 40 minutes). |
| 2026-11-29 | **Privacy is the default; Exa is opt-in.** Web search stays on this Mac (SearXNG or the Wikipedia floor) unless the user picks Exa in Settings, and Exa needs its own consent per host. |
| 2026-11-02 | **Log every use locally while dogfooding.** One JSON line per event in `~/Library/Logs/Summon/usage.jsonl` (no egress, so not telemetry; never clipboard contents or a secure field); `UsageLog.isEnabled` goes false for a public release. |
| 2026-10-31 | **Smart Paste fills forms with Apple Foundation Models directly** (one dynamic schema per form, greedy sampling): 84/99 on the resume-to-form fixture against 36/99 for the deterministic floor, median 2.0 s per form. GLiNER2.5 and cua-s1-forms were not run; a separate decide step stays a later option. Apple FM made up 3 of the 99 values, so the wiring adds a check that every filled value appears in the copied text. |
| 2026-10-30 | **Re-tier Summon from Tool to Product.** On-device knowledge capture lives **inside Summon**, overriding rev-006's separate-app default; a second job means Product-tier gates from here on. |
| 2026-10-30 | **Rung names migrate** from the stored `L0`/`L1`/`L2` to readable names, with a one-time settings and journal migration. **Apple Foundation Models first** when a local server is also running; the server is the fallback. Settles the open item left on 2026-08-09. |
| 2026-10-30 | **Agent door: every agent write stages** for explicit user acceptance (closes A9/A10 inconsistency); deleting a missing settings key is an error (B15). |
| 2026-10-30 | **Notch patterns adopted:** (a) hover-to-expand notch HUD, with the Smart Paste toast as its first consumer; (b) file shelf + AirDrop (NotchDrop MIT, `NotchNotification` MIT); (d) distribution lessons (xattr unquarantine, floating pill on notch-less Macs). (c) the AI-usage meter is dropped. |
| 2026-10-30 | **Developer ID + notarization: not yet.** Ad-hoc signing stays; the README tells users to re-grant Accessibility after an upgrade. |
| 2026-10-30 | **Ambiguous queries accepted as is** — frecency ranking, no disambiguation UI. |
| 2026-10-30 | **File index: finish the preserved branch** (`file-index-2026-10-11`) before resume-flex Smart Paste. Parity references approved: fsearch for speed, fff for recall and ranking, recall measured against `rg --no-ignore` ground truth. |
| 2026-08-09 | **AI is core, not a removable sidecar** — drop the sidecar/removability framing. Target **Apple Silicon (M)** only. Provider ladder: **Tier 0 = Apple Foundation Models** (default on M); **Tier 1 = local model** — reuse a running **Ollama/LM Studio** if the user serves one (localhost/network, OpenAI-compatible), else **our own embedded llama.cpp** (pinned + Metal, allow-listed). **No cloud/external provider.** Supersedes D7=MLX and the "on-device AI as a removable sidecar" posture. |
| 2026-08-09 | Web-search enable = **one-consent installer** (`WebSearchInstaller`): reuse installed Docker, else `brew install container`, then pull SearXNG and turn it on — one background step, no two-step. **Amends** the "Summon never installs a runtime" self-rule → installs Apple `container` on explicit user opt-in only (a package-manager user's deliberate consent). Runtime pick = Docker-if-present-else-container. |
| 2026-08-19 | **0.6.7** — root-caused "web search does nothing on first use": a modal `NSAlert` (web-search consent / destructive confirm) steals key focus, so `windowDidResignKey` queued a 0.08s `hide()` that drained inside the modal loop and ordered the panel out — the result then rendered into a hidden panel. Fix: `withResignHideSuppressed` wraps both modals (`LauncherPanelController+Focus.swift`); regression `LauncherModalResignHideTests`. Search *engine* was never at fault (live probe renders both local + web). Shipped, tap mirrored. |
| 2026-08-19 | **0.6.8** — implemented #2 **local-first, web-augmented answers**: a question answers on-device immediately, then — **only once sticky "Always Allow" web consent exists** — a parallel web search replaces the card with a current, web-grounded answer + sources (`augmentAnswerWithWeb`, `answerGeneration` guards staleness, `webConsentIsSticky` gate). Preserves "no egress before opt-in / no ambient AI calls". Verified: live probe `testLocalAnswerRefinesAgainstWebWhenConsentSticky`, `make verify` green. Shipped, tap mirrored, installed + running on this host. |
| 2026-08-06 | Brand = sigil (cyan "S" + gem); supersedes v1 portal concept; app icon wired; menu-bar template produced, not wired |
| 2026-08-06 | W1 → native creation (launcher-inline snippet/quicklink); CLI retained as fallback |
| 2026-08-06 | Web search stays **opt-in** (default OFF, W1 upheld); default-ON rejected — breaks no-ambient-egress |
| 2026-08-06 | Search = RAG grounding for on-device synthesis (FM Tool protocol, query-only egress); provider ladder BYO-key API / user SearXNG; no native scraper reimplementation |
| 2026-08-06 | Two-app north star: launcher (no chat) + companion app via agent socket; L1 Apple FM verified live on the M4 gate host |
| 2026-08-06 | External purge resolved = phantom (walkthrough fixtures); 47 purged, real clips intact |
| 2026-08-03 | Dev ID last · cask first · ⌥Space · L1 day-1 · M4=L1 gate |
| 2026-08-04 | **D7 = MLX** · W1 OFF + localhost preset |
| 2026-08-04 | Socket default **OFF** unless `agent.socket.enabled=true` |
| 2026-08-04 | Product version **0.6.0** |
| 2026-08-05 | Empty launcher shows 5 routable starters plus recents/favorites · dismiss on focus loss · login requires an explicit first-run choice with ON recommended |
| 2026-08-04 | Superseded on 2026-08-05: empty launcher blank · login ON without a first-run choice |
| 2026-08-04 | Image clipboard history = required; bounded image/rich implementation landed; native soak remains |
| 2026-08-04 | Clipboard journal model = purge-on-delete with replay-stable dedupe identities |
| 2026-08-04 | Merge walkthrough = hermetic `scripts/verify-walkthrough.sh`; no consent mutation |
| 2026-08-05 | Agent CLI and socket use user enablement plus same-UID trust; no readable bearer token |
| 2026-08-05 | Production AI advertises L1/L0 only; L2/L3 and hash-based semantic ranking remain internal experiments |
| 2026-08-05 | The D7 process bridge is user-managed experimental L0, not the packaged brain; Summon never installs or daemonizes it |
| 2026-08-05 | Raycast-compatible extensions are deferred from R1; `SummonShim` remains a development seam and is not linked into shipping executables |
| 2026-08-05 | R1 retains active-Space focused-window snapping and a 13-action shortcut map; cross-Space moves, App Intents, EventKit, menu AX, hyperkey, and unverifiable TCC probes remain absent until live adapters and gates exist |
| 2026-08-05 | Clipboard History uses **⌥⇧C** in source and the release package; installed-build activation and physical verification remain open |

## Residual

- [~] Image/rich paths — residual verifier: screenshots, rapid copy, target-app paste, broad RTF, rendered errors, and VoiceOver.
- [~] Native daily-driver controls — build installed and running. Residual verifier: real-Mac ⌥⇧C, Clear History, ignore list, focus, IME, screenshot, hotkey conflict, destructive alert, the new inline Create form, and VoiceOver walkthrough.
- [x] Brand assets — sigil mark shipped; SVG masters + iconset/`.icns` + menu-bar template + size set in `assets/brand/sigil`; app icon wired into packaging and the installed build (SHA-verified). Residual [~]: native Finder/Spotlight/menu-bar visual review; wire the menu-bar template only if a decision reopens the SF-Symbols-only rule.
- [x] Hard latency and network-sovereignty checks are merge-gate targets in `make verify`.
- [x] Model supply chain — immutable revisions and full artifact digests use official HF values; valid/tampered/unmanifested-weight fixtures cover verification and quarantine.
- [~] Experimental MLX process bridge — residual verifier: live L0 on the M4 host plus an embedded authenticated runtime before the packaged-brain claim.
- [~] App Intents, menu AX, EventKit, hyperkey, browser, and unavailable TCC probes are gated off — residual verifier before reopening: live enumerator, invoker, binding, and permission-denied walkthroughs.
- [~] Extension registry and synthetic harness are development-only — residual verifier before reopening: 3 unmodified store packages through a production entry point plus denial, escape, and resource-limit suites.
- [ ] Notarized cask and Developer ID — verifier: approval-gated signing, notarization, install, upgrade, rollback, and uninstall walkthrough.
- [~] Window layout adapter — focused-display selection, primary-origin conversion, active-Space policy, AX errors, and the full shortcut map have automated coverage; residual verifier: stacked-display and permission-denied real-Mac walkthrough.
- [~] Localization key seam — residual verifier: consume keys in AppKit and run the declared locale completeness gate.

## Ladder

Apple Foundation Models is available on the M4 gate host. A running Ollama or LM Studio server is the current local-server path. The embedded llama.cpp path remains unbuilt. Cloud model providers remain outside the product. Public rung names and Apple-first versus detected-server-first priority remain open.
