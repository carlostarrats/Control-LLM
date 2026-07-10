# Control LLM Rebuild — Status & Next Steps

_Snapshot at pause on 2026-07-09. Branch: `engine-hardening` (all local, NOT pushed)._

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
- **Settings sheet polish (Task 6):** currently presents the existing `SettingsView`
  via a temporary `MainViewModel()` instance held in `RootChatView` (only to feed
  `SystemInfoView`). Decouple `SystemInfoView` from `MainViewModel` later.
- **Delete old UI (Task 8):** `MainView.swift`, `TextModalView.swift`,
  `SettingsModalView.swift`, `MainViewModel.swift`, root `ChatViewModel.swift`,
  and rewire any references (Intents/Shortcuts/Voice). NOT started — old files
  still on disk.
- **File attach (Task 9):** not wired (`onAttach` is a no-op).
- **Wire a real model / verify inference:** no model ships in the app; download a
  small one in the sim to see a real answer stream in (also validates the Plan 1
  restart/streaming fixes at runtime).

## ⬜ Not written yet

- **Plan 3 — Models + Haptics** (outlined in the spec's build order only): add
  LFM2-1.2B / SmolLM3-3B / Qwen3-4B to `ModelDownloadService`; retire SmolLM2;
  unify the two haptic implementations (`FeedbackService` vs `HapticManager`) and
  add feedback at key moments. Also the deferred Plan 1 items: image-OCR result
  discarded, PDF/image security-validation dead code, cert-pinning cleanup,
  test suites shipping in the app target.

## Git

14 commits on `engine-hardening` ahead of `Release-1.48`, all local. Not pushed.
Per user's `.cursorrules`: commit only when asked; never on a release branch.
