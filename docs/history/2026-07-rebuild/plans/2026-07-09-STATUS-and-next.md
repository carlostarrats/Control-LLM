# Control LLM Rebuild — Status & Next Steps

_Snapshot at pause on 2026-07-09, updated 2026-12-11 for the audit fixes on
`fix/audit-2026-12-11` (based on `engine-hardening`; all local, not pushed)._

Read alongside: the spec (`../specs/2026-07-09-control-llm-rebuild-design.md`),
Plan 1 (`2026-07-09-engine-hardening.md`), Plan 2 (`2026-07-09-ui-rebuild.md`).

## ✅ Done

- **Plan 1 — Engine hardening (complete):** 6 crash/hang/OOM fixes, reviewed clean
  (opus whole-branch review: safe), `ModelValidationHashTests` passing in the sim.
- **Simulator unblocked:** app builds/runs in the iPhone 16 sim (needed iOS 26.5
  platform + Metal Toolchain 26.6 installed). Build/verify loop works.
  - Build: `xcodebuild build -project "Control LLM.xcodeproj" -scheme "Control LLM" -destination 'platform=iOS Simulator,id=DFEC2785-4E17-4F3D-B283-823C26669DF0' -derivedDataPath /tmp/controlllm-dd`
  - First-run skip in sim: `xcrun simctl spawn <SIM> defaults write app.carlostarrats.control-llm hasCompletedFirstRun -bool YES` and `... lastInstalledVersion -string "1.3"`
- **Redesign so far (home screen):** chat is home; one question / one answer, plain
  text, no bubbles/history; shared `#1D1D1D→#141414` gradient surface; screensaver
  toggle (top-left) + settings gear (top-right, opens the existing `SettingsView`
  as a bottom sheet); 40px gap under the top icons; input bar is a hairline (no
  fill) inset to match the question divider; transparent dotted send arrow; red
  output text; all colors routed through `ColorManager` (theme-reactive).
- **New files (in `Control LLM/Screens/Main/`):** `ChatSessionViewModel.swift`
  (slim engine binding → `HybridLLMService.shared`), `RootChatView.swift`,
  `QuestionAnswerView.swift`, `ChatInputBar.swift`, `DottedGear.swift`,
  `DottedIcons.swift` (ArrowUpShape/PlusShape/PaperclipShape + `.dotted()` helper).

- **Audit fixes (2026-12-11, `fix/audit-2026-12-11`):** fixes for
  `Cleanup Reports 2026-12-11/Control LLM.md`. Engine now has one owner (see
  "Engine architecture" below); errors reach the UI; thinking-tag filter no longer
  skips decode; context window enforced; Stop no longer unloads; unload only on
  `.background`. Old UI deleted (Plan 2 Task 8 done): `MainView`, `TextModalView`,
  `SettingsModalView`, `MainViewModel`, root `ChatViewModel`; first run opens
  `RootChatView`; Settings system info reads `HybridLLMService`. Ollama path and
  in-app test harnesses removed. Unit tests: `Control LLMTests` (fake engine, no model).
  Review follow-ups on the same branch: length limit returns the partial answer
  (`.truncated`) instead of an error; Stop is scoped to the caller; only
  `<think>`/`<thinking>` are hidden and an unclosed block is released; download
  cancel uses per-attempt tokens; two bridge buffer bugs fixed; models now load
  on the GPU (`n_gpu_layers = 999`; the old `-1`/`0` meant CPU-only).
  `FileProcessingService`/`LargeFileProcessingService` (old attach flow) deleted.
  Bridge checked with a real model on macOS (stream, limit, too-long, cancel,
  stale pointer, 27/27 layers on GPU); not yet on an iPhone.

## Engine architecture (current)

- `LLMService` (`Shared/Services/LLMService.swift`) is the only owner of the llama.cpp
  model/context pointers. Every bridge call that touches them runs on one serial
  queue, so frees never overlap a generation. `generate` returns an
  `AsyncThrowingStream` consumed in order; dropping/cancelling it cancels that run
  only (`GenerationRegistry` tracks which). Cancel only sets the bridge's atomic
  flag (never blocks, never frees). The flag also aborts prompt evaluation, but
  llama.cpp honours that on CPU only; on GPU a Stop waits for the prompt pass.
- `HybridLLMService` (`@MainActor`) is the app's entry point and holds the state
  machines (model: unloaded/loading/loaded/unloading; generation:
  idle/loading/generating/stopping). Loads, unloads and generations run one at a
  time behind an async lock and throw their errors to the caller; hitting the
  length limit is not an error (`generateResponse` returns `.truncated`). Stop =
  cancel the calling Task. Background and model change stop everything and bump
  an epoch so queued requests give up. A failed load unloads the engine.
- `ChatSessionViewModel`: idle/generating/stopping + a run number per send; Send is
  refused until a Stop finishes; stale runs' tokens are ignored.
- Bridge (`LlamaCppBridge.mm`) checks every context/model pointer against the live
  `s_ctx`/`s_model` under its mutex, enforces n_ctx (prompt + answer must fit;
  small models have 1,024 tokens), and reports failures as `__...__` markers mapped
  to `LLMServiceError` (`BridgeMarker` in LLMService). It emits raw pieces;
  reasoning-tag stripping and UTF-8 reassembly are in Swift (`ModelOutputFilter`).

## 🔴 Open design decisions (need user input before building)

1. **Attach icon:** the dotted paperclip looks bad (interlocking loops turn to mush
   at ~20pt). `DottedPlus` is built and ready to swap into `ChatInputBar` — decide
   plus vs. a refined paperclip.
2. **Settings/appearance icons — direction A or B?**
   - Icons: Models=`terminal`, Appearance=`eye`, FAQ=`questionmark.circle`,
     Credits=`text.page`, + 3 appearance tab icons.
   - **A:** hand-draw simplified geometric dotted glyphs for each (cohesive but
     stylized; the `?` is the hardest — may not read).
   - **B:** dot only the chrome (screensaver/gear/send/attach) and keep the detailed
     glyphs as clean thin standard SF Symbols.
   - Learned: dots only stay legible on simple, non-overlapping shapes.

## 🟡 Remaining Plan 2 (UI rebuild) work

- **Screensaver (Task 7):** still a stub. Wire `VisualizerTabView` behind the
  top-left toggle; make it energy-efficient (Metal `.flowing`, cap particle fps).
- **Settings sheet polish (Task 6):** `SettingsView` is presented as-is; its
  `SystemInfoView` now reads `HybridLLMService` (no `MainViewModel`).
- **File attach (Task 9):** not wired (`onAttach` is a no-op).
- **Wire a real model / verify inference:** no model ships in the app; download a
  small one in the sim to see a real answer stream in (also validates the Plan 1
  restart/streaming fixes at runtime).

## ⬜ Not written yet

- **Plan 3 — Models + Haptics** (outlined in the spec's build order only): add
  LFM2-1.2B / SmolLM3-3B / Qwen3-4B to `ModelDownloadService`; retire SmolLM2;
  unify the two haptic implementations (`FeedbackService` vs `HapticManager`) and
  add feedback at key moments. Also the deferred Plan 1 items: image-OCR result
  discarded, PDF/image security-validation dead code, cert-pinning cleanup.
- **Context size:** small models get n_ctx 1,024 (`llm_bridge_create_context`), so
  prompt + answer is capped there; raising it costs KV-cache memory. Long pastes
  now get a "too long" error instead of a blank answer.

## Git

14 commits on `engine-hardening` ahead of `Release-1.48`; audit fixes on
`fix/audit-2026-12-11` on top. All local, not pushed.
Per user's `.cursorrules`: commit only when asked; never on a release branch.
