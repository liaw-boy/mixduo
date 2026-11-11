# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Commands

```bash
swift build                                   # debug build
swift test                                    # all tests (XCTest, target BilingualBopomofoTests)
swift test --filter DualTrackEngineTests      # one test class
swift test --filter DualTrackEngineTests/testName   # one test method
swift run Mixduo --self-test       # quick smoke test of engine (Tab completion, inverted bopomofo, habits, macros)
bash Scripts/bundle_app.sh release            # assembles .build/Mixduo.app (copies Resources/Info.plist, icns, vocab.json)
open .build/Mixduo.app                        # launches the Studio GUI (no args)
MIXDUO_VERSION=v2.1.0 MIXDUO_BUILD=7 bash Scripts/bundle_app.sh release   # stamp version (CI does this from the tag)
```

Release: push a `v*` tag → `.github/workflows/release.yml` runs tests, bundles with the tag as version, zips and creates a GitHub Release. Installed apps poll `MixduoUpdateFeedURL` (Info.plist, GitHub `releases/latest` API) at most daily via `MixduoSettings.autoCheckIfDue`; `UpdateChecker.evaluate` accepts both that GitHub JSON and a simple `{version,url,notes}` feed. Builds are ad-hoc signed, not notarized.

Install as input method: copy the `.app` to `~/Library/Input Methods/` (the Studio's install tab does this too). There is no linter configured. Platform: macOS 13+, Swift 5.9, no external dependencies.

Lexicon: `python3 Tools/build_lexicon.py` regenerates `Sources/Engine/Resources/lexicon.tsv` (~160k entries, `reading<TAB>word<TAB>log10 score`, sorted by reading bytes) from a pinned McBopomofo commit (MIT, see THIRD_PARTY_NOTICES.md); `--data DIR` reuses downloaded files. `LexiconStore` memory-maps it and binary-searches (≈7 MB resident, ms load); `SentenceComposer` does Viterbi whole-sentence composition. `DualTrackEngine.applyPhraseCollocation` recomposes every run of non-manually-picked segments, boosting user phrases and the user's past picks (`chinesePreferenceCounts`, keyed by space-joined readings for phrases); the old `BuiltinTaiwanLexicon` tables only fill gaps. Never use `Bundle.module` for the lexicon (its accessor crashes when missing); `--self-test` fails if the lexicon did not load. `SentenceCompositionTests` prints accuracy and resource numbers.

`Tools/` also holds older offline data generators (`build_taiwan_lexicon.swift`, `build_ane_mlmodel.py`); they are not part of the SwiftPM build. `Resources/Models/vocab.json` is the exported vocab.

## Architecture

Three SwiftPM targets with a strict one-way dependency: `Engine` ← `IMKApp` ← `Executable`.

- **`Sources/Engine` (`BilingualBopomofoEngine`)** — pure logic, no UI, unit-testable. `DualTrackEngine` is the core: it feeds each keystroke to an English trie (`EnglishTrie`) and a Dandanqian (大千) bopomofo parser (`BopomofoParser`) in parallel, and returns `EngineAction`s (e.g. `.commitText`) when a tone key (space/3/4/6/7) or Tab resolves a track. Helpers it composes: `InvertedBopomofoSorter` / `BopomofoTypoRecovery` (fix swapped or omitted keys), `LocalHabitLearner` (on-device sentence/word-frequency learning, persisted as JSON in Application Support), `SmartMacroConverter` (dates, numbers, units), `CustomPhraseManager`, `ChineseEnglishAutoSpacer`, `PunctuationAndSymbolTable`, `BuiltinTaiwanLexicon`. Homophone correction (在/再, 的/得/地 …) goes through `ANEHomophoneReranker` behind the `HomophoneScoringBackend` protocol (CoreML/ANE backend + rule-based `ContextualGrammarScorer`), gated by `ConfidenceGate` and `RerankerLRUCache`, with lifecycle/memory release in `ANERerankerLifecycleManager` and `ResourceMonitor`.
- **`Sources/IMKApp` (`BilingualBopomofoIMK`)** — AppKit/InputMethodKit/SwiftUI layer: `BilingualBopomofoInputController` (the `IMKInputController` that translates key events to engine calls and marked text), `FloatingCandidatePanel`/`FloatingCandidateViewModel` (HUD candidate window), `ShiftTapDetector` (single-Shift vs double-right-Shift mode toggle), `MeowBouncer` (guards against unwanted activation), and `BilingualBopomofoStudioWindow` (`StudioViewModel` + window controller) and `MixduoSettingsView` (the branded settings UI: 一般/詞彙/學習/試打/關於; flat solid colors, no gradients per product owner).
- **`Sources/Executable`** — `main.swift`: handles `--self-test`, otherwise starts the IMK server (connection name `com.mixduo.inputmethod.Mixduo_Connection`, must match `Resources/Info.plist`) or the Studio app.

Engine types are `@unchecked Sendable` classes, so keep new mutable state inside them thread-safe. Keep logic in Engine (testable with temp dirs and fake data) rather than in IMKApp.

## Notes

- Input-method registration gotchas (all required for the source to appear in the system input menu): `Info.plist` needs a bundle ID containing `.inputmethod.` followed by another component (`com.mixduo.inputmethod.Mixduo`; `com.mixduo.inputmethod` or `com.mixduo.ime` silently fail to register), `ComponentInputModeDict` with a mode ID prefixed by the bundle ID, `TISInputSourceID`, script codes like `Hant` (not `zh-Hant`), and `smUnicode`. Display names come from `Resources/*.lproj/InfoPlist.strings` keyed by the mode ID. After copying to `~/Library/Input Methods/`, call `TISRegisterInputSource` + `TISEnableInputSource` (the Studio install button does this) or the user must log out. macOS then shows its own consent prompt.
- Preferences live in `MixduoSettings` (UserDefaults JSON). The settings window saves on every change; the input controller re-applies them in `activateServer` and saves learned habits (`LocalHabitLearner.defaultStorageURL()`) in `deactivateServer`.
- TIS quirks: filtering `TISCreateInputSourceList` by input-source ID sometimes returns nothing (scan all and match instead, see `StudioViewModel.findInputSource`), the per-source IsEnabled property can report true while the source is NOT in the input menu (declined consent), so readiness = membership in `TISCreateInputSourceList(nil, false)`; the view also re-checks after a delay and on app activation.
- `open .build/Mixduo.app --args --tab=<general|vocabulary|learning|tryIt|about>` opens a specific settings page (useful for screenshots).
- App icon is generated by `swift Scripts/generate_icon.swift` (overwrites `Resources/BilingualBopomofo.icns`): two overlapping keycaps ㄅ + A on solid indigo.
- User vocabulary lives in `CustomPhraseManager.defaultFileURL` (Application Support). Studio saves to it on every edit; the input controller reloads it in `activateServer`, since the IME and the Studio each own a separate `DualTrackEngine`.
- `README.md` (Traditional Chinese) is the user-facing install/feature guide for the public repo.
- Product name is **Mixduo** (user-facing name, bundle, executable). Swift module/target names and the Application Support data folder still use `BilingualBopomofo` on purpose (internal; renaming the data folder would orphan user data).
- `BilingualBopomofo.app` at the root is a stale local build artifact (gitignored, like all `*.app`).
