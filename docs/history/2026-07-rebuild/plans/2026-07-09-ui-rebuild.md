# UI Rebuild Implementation Plan (Plan 2)

> **Update 2026-12-11:** Task 8 (delete old UI) is done on `fix/audit-2026-12-11`.
> `ChatMessage` lives in `Shared/Utils/ChatMessage.swift`, `ensureModelStateIsClean()`
> is now `handleEnteredBackground()` (called on `.background` only), and the
> engine API is described in `2026-07-09-STATUS-and-next.md` → "Engine architecture".
> `FileProcessingService`/`LargeFileProcessingService` were deleted with the old UI
> (commit 8019796); Task 9 needs a new file path (restore from git if useful).

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or executing-plans. Steps use checkbox (`- [ ]`) syntax.

**Goal:** Replace the chat UI with a minimalist design — chat is home; one question + one answer on screen (plain text, no bubbles, no history); Settings is a swipe-up bottom sheet; the visualizer becomes an opt-in energy-efficient screensaver — while keeping the (already-hardened) engine/service layer untouched.

**Architecture:** New SwiftUI views in `Screens/Main/` bound to a slim `ChatSessionViewModel` that calls `HybridLLMService.shared` directly. The old `MainView`/`TextModalView`/`SettingsModalView`/`MainViewModel` + `ViewRecycler` + `MessageBubble` + `latestToken` bridge are deleted. Design assets (IBM Plex Mono, `ColorManager`, visualizers + Metal shaders, `SettingsModelsView`, `AppearanceView`) are reused as-is. Verification is visual: each task ends with a simulator build + screenshot.

**Tech Stack:** Swift 5.0, SwiftUI, iOS 18.5, Xcode 26.6, `HybridLLMService`/`LLMService` engine.

## Global Constraints

- Scheme `Control LLM`; sim build: `-destination 'platform=iOS Simulator,id=DFEC2785-4E17-4F3D-B283-823C26669DF0'` (iPhone 16), `-derivedDataPath /tmp/controlllm-dd`.
- Fonts: `Font.custom("IBMPlexMono", size:)` only (the family name maps to Regular). Colors via `ColorManager.shared` (defined in `Screens/Settings/AppearanceView.swift:201`), injected as `@EnvironmentObject`; call `refreshColors()` on appear. `Color(hex:)` extension exists for literals (`#1D1D1D` bg, `#141414`, `#EEEEEE` text, `#BBBBBB`, `#666666`).
- Keep in `Control_LLMApp.swift`: font registration, the `FirstRunManager.shared.isFirstRun` gate, and `scenePhase` → `HybridLLMService.shared.ensureModelStateIsClean()`.
- On-device only. No new dependencies. No engine/service changes.
- Interaction rules (spec): one Q→one A, plain text, NO bubbles, NO running history; new question replaces the screen; a single copy affordance on the answer; screensaver toggle top-center, manual on/off; send/stop is a real `Button`.

## Engine seams to honor (from architecture map — exact signatures)

- `HybridLLMService.shared` (`@MainActor`, `ObservableObject`): `@Published var isModelLoaded: Bool`, `@Published var currentModelFilename: String?`; `func loadSelectedModel() async throws`; `func generateResponse(userText: String, history: [ChatMessage]? = nil, useRawPrompt: Bool = false, maxTokens: Int = 2048, onToken: @escaping (String) async -> Void) async throws`; `func stopGeneration()`.
- `ModelManager.shared`: `@Published var availableModels: [LLMModelInfo]`, `func getSelectedModelFilename() -> String?`, `func selectModel(_:)` (posts `.modelDidChange`).
- `ChatMessage` (`MainViewModel.swift:380`): `struct ChatMessage: Identifiable, Codable, Equatable { let id; var content; let isUser; let timestamp; let messageType }`. Keep this type (move it into the new VM file before deleting MainViewModel).
- File attach seam: setting a `selectedFileUrl` routes the next send through `FileProcessingService`/`LargeFileProcessingService`.
- Notifications: `.modelDidChange` (reset current Q/A), `.clearAllConversationData`.

## File Structure

- Create `Screens/Main/ChatSessionViewModel.swift` — slim engine binding (owns `ChatMessage` after MainViewModel is deleted).
- Create `Screens/Main/RootChatView.swift` — the home screen container (chat + screensaver toggle + settings-sheet presenter).
- Create `Screens/Main/QuestionAnswerView.swift` — plain-text Q / divider / streamed A + copy.
- Create `Screens/Main/ChatInputBar.swift` — text field + send/stop `Button` + attach chip.
- Create `Screens/Main/SettingsSheet.swift` — native bottom sheet (grabber) wrapping existing settings content.
- Create `Screens/Main/ScreensaverView.swift` — full-screen `VisualizerTabView`, efficient, manual toggle.
- Modify `Control_LLMApp.swift` — root gate points to `RootChatView` instead of `MainView`.
- Delete `Screens/Main/MainView.swift`, `TextModalView.swift`, `SettingsModalView.swift`, `MainViewModel.swift` (after migrating `ChatMessage`), root `ChatViewModel.swift` (replaced by `ChatSessionViewModel`).

---

### Task 1: Slim `ChatSessionViewModel` (engine binding)

**Files:** Create `Screens/Main/ChatSessionViewModel.swift`. Migrate the `ChatMessage`/`MessageType` structs here (verbatim from `MainViewModel.swift:374-395`) so they survive MainViewModel's deletion.

**Interfaces produced:** `@MainActor final class ChatSessionViewModel: ObservableObject` with `@Published var question, answer: String`, `@Published var isGenerating: Bool`, `@Published var errorMessage: String?`; `func send(_ text: String)`, `func stop()`, `func reset()`.

- [ ] **Step 1: Write the view model**
```swift
import Foundation
import Combine

@MainActor
final class ChatSessionViewModel: ObservableObject {
    @Published var question: String = ""       // frozen when the user sends
    @Published var answer: String = ""         // streamed in
    @Published var isGenerating: Bool = false
    @Published var errorMessage: String?

    private var generationTask: Task<Void, Never>?

    init() {
        NotificationCenter.default.addObserver(forName: .modelDidChange, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.reset() }
        }
    }

    func send(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !isGenerating else { return }
        question = trimmed
        answer = ""
        errorMessage = nil
        isGenerating = true
        FeedbackService.shared.playHaptic(.light)
        generationTask = Task { [weak self] in
            do {
                try await HybridLLMService.shared.loadSelectedModel()
                try await HybridLLMService.shared.generateResponse(userText: trimmed, history: nil) { token in
                    await MainActor.run { self?.answer += token }
                }
            } catch is CancellationError {
                // user stopped; keep whatever streamed so far
            } catch {
                await MainActor.run { self?.errorMessage = error.localizedDescription }
            }
            await MainActor.run { self?.isGenerating = false }
        }
    }

    func stop() {
        generationTask?.cancel()
        HybridLLMService.shared.stopGeneration()
        isGenerating = false
    }

    func reset() {
        stop()
        question = ""; answer = ""; errorMessage = nil
    }
}
```
- [ ] **Step 2: Build** (`xcodebuild build …`). Expected `** BUILD SUCCEEDED **`. (Note: MainViewModel still owns a copy of `ChatMessage` until Task 8; if there's a duplicate-type clash, keep `ChatMessage` in MainViewModel for now and add it to this file only during Task 8's deletion — resolve whichever way compiles.)
- [ ] **Step 3: Commit** `feat(ui): add slim ChatSessionViewModel bound to HybridLLMService`.

### Task 2: `RootChatView` home scaffold + wire the app gate

**Files:** Create `Screens/Main/RootChatView.swift`; modify `Control_LLMApp.swift` (swap `MainView()` → `RootChatView()` in the non-first-run branch, keep `.environmentObject(ColorManager.shared)`).

**Interfaces produced:** `struct RootChatView: View`.

- [ ] **Step 1: Build the scaffold** — dark `#1D1D1D` background; a top bar with a centered screensaver-toggle button (SF Symbol placeholder, `ColorManager` tinted); the Q/A area (Task 3 view) filling the middle; the input bar (Task 4) pinned to the bottom with keyboard avoidance; `@StateObject private var chat = ChatSessionViewModel()`; `@State private var showSettings = false` and `@State private var showScreensaver = false`. Swipe-up gesture (or a small grabber affordance at the very bottom) sets `showSettings = true`. Use `.sheet(isPresented: $showScreensaver)`/fullScreenCover for the screensaver and `.sheet` + detents for settings (Tasks 5/6) — stub them as empty for now.
- [ ] **Step 2: Swap the gate** in `Control_LLMApp.swift`: replace `MainView()` with `RootChatView()` (leave `MainView.swift` on disk until Task 8).
- [ ] **Step 3: Build, install, launch, screenshot.** To bypass first-run in the sim: `xcrun simctl spawn <SIM> defaults write app.carlostarrats.control-llm hasCompletedFirstRun -bool YES` (key per `FirstRunManager`), then relaunch. Confirm the dark home screen with the toggle + empty Q/A + input bar renders.
- [ ] **Step 4: Commit** `feat(ui): RootChatView home screen; app opens into chat`.

### Task 3: `QuestionAnswerView` — plain text Q / divider / streamed A + copy

**Files:** Create `Screens/Main/QuestionAnswerView.swift`. Consumes `ChatSessionViewModel`.

- [ ] **Step 1:** Build a `View` taking `@ObservedObject var chat`. Layout (all `Font.custom("IBMPlexMono", …)`, left-aligned): the `question` in secondary text; a 1px full-width divider (`#666666`); the `answer` streaming below in primary `#EEEEEE`; a thinking indicator while `isGenerating` and `answer.isEmpty`; a subtle copy button (SF Symbol `doc.on.doc`, tertiary tint) shown when `!answer.isEmpty` that does `UIPasteboard.general.string = chat.answer` + `FeedbackService.shared.playHaptic(.light)`. Empty state (no question yet): a quiet placeholder. Error state: show `errorMessage`. Wrap in a `ScrollView` (a single long answer can overflow) but keep it one Q/A — no list.
- [ ] **Step 2:** Place it in `RootChatView`'s middle. Build + screenshot (empty state).
- [ ] **Step 3: Commit** `feat(ui): plain-text question/answer view with copy`.

### Task 4: `ChatInputBar` — text field + send/stop Button + attach

**Files:** Create `Screens/Main/ChatInputBar.swift`.

- [ ] **Step 1:** `@Binding var text`, plus `onSend`, `onStop`, `onAttach`, and `isGenerating`. A rounded `#2A2A2A` field with an IBM Plex Mono `TextField` (“Ask something…”), an attach (`paperclip`) control, and a trailing real `Button` that is **send** (`arrow.up`) when idle and **stop** (`stop.fill`) while `isGenerating` — single tap, `.accessibilityLabel` "Send"/"Stop". No `onTapGesture`-on-glyph. Fixed send-button position as text grows (matches the v1.3 fix intent).
- [ ] **Step 2:** Wire in `RootChatView`: send → `chat.send(text); text = ""`; stop → `chat.stop()`. Build + screenshot (typing state).
- [ ] **Step 3: Commit** `feat(ui): chat input bar with real send/stop button`.

### Task 5: Wire streaming end-to-end + empty-model state

- [ ] **Step 1:** Confirm the full loop: type → send → `question` freezes, `answer` streams into `QuestionAnswerView`, stop works, ask-again replaces. If `ModelManager.shared.getSelectedModelFilename() == nil` or a `modelNotLoaded`/`noModelSelected` error surfaces, show a "Download a model" empty state whose button presents `SettingsModelsView` (`.sheet`).
- [ ] **Step 2: Runtime verify in sim.** Download a small model via the models sheet (streaming download fix from Plan 1), then send a prompt and confirm tokens stream into the single answer view in order; stop mid-generation; ask again and confirm the screen replaces. Screenshot the streamed answer.
- [ ] **Step 3: Commit** `feat(ui): end-to-end streaming into single answer + empty-model state`.

### Task 6: `SettingsSheet` — native bottom sheet with grabber

**Files:** Create `Screens/Main/SettingsSheet.swift`. Reuse `SettingsView` content pieces (`SettingsItem`/`SettingsItemView`/`SystemInfoView`), `SettingsModelsView`, `AppearanceView`, `FAQView`, `CreditsView`.

- [ ] **Step 1:** Present from `RootChatView` via `.sheet(isPresented: $showSettings)` with `.presentationDetents([.medium, .large])` and `.presentationDragIndicator(.visible)` (the grabber). Content: a list/stack routing to Models, Appearance, Language, FAQ, Credits (reuse existing views; do not rebuild them). Swipe-down dismisses (native).
- [ ] **Step 2:** Build + screenshot (sheet open at medium detent). Confirm model picker + appearance open and function.
- [ ] **Step 3: Commit** `feat(ui): settings as native bottom sheet with grabber`.

### Task 7: `ScreensaverView` — efficient opt-in visualizer

**Files:** Create `Screens/Main/ScreensaverView.swift`. Reuse `VisualizerTabView` + `VisualizerStateManager` + shaders.

- [ ] **Step 1:** Full-screen `VisualizerTabView` presented via `.fullScreenCover(isPresented: $showScreensaver)` from the top-center toggle; tap anywhere dismisses (back to chat). **Efficiency:** default the screensaver to the Metal `.flowing` visualizer (`FlowingLiquidView`, the only GPU-driven one); if `.particle` is selected, cap its `Timer` to ≤15 fps and/or reduce `particleCount` (the 700-view path is the battery drain flagged in the audit). Keep `MetalMemoryManager` usage. Manual on/off only (no idle auto-start).
- [ ] **Step 2:** Build + screenshot (screensaver on, then dismissed to chat).
- [ ] **Step 3: Commit** `feat(ui): opt-in energy-efficient screensaver`.

### Task 8: Delete dead UI + rewire stragglers

- [ ] **Step 1:** Grep for references to `MainView`, `MainViewModel`, `TextModalView`, `SettingsModalView`, `ChatViewModel`, `ViewRecycler`, `MessageBubble` across the app (esp. `Shared/Intents/ControlLLMAppIntents.swift`, `Shared/Services/ShortcutsService.swift`, `VoiceIntegrationService.swift`). Rewire each to the new views/VM or remove.
- [ ] **Step 2:** Delete `MainView.swift`, `TextModalView.swift`, `SettingsModalView.swift`, `MainViewModel.swift` (ensure `ChatMessage`/`MessageType` now live in `ChatSessionViewModel.swift`), and root `ChatViewModel.swift`.
- [ ] **Step 3:** Build clean. Full smoke test in sim: launch → send → stream → stop → ask again → open settings sheet → open screensaver → back. Screenshot each.
- [ ] **Step 4: Commit** `refactor(ui): remove old chat UI (TextModalView/MainView/ViewRecycler/MessageBubble)`.

### Task 9: File attach (📎) minimal wiring

- [ ] **Step 1:** From `ChatInputBar`'s attach control, present `.fileImporter` (types `.text/.plainText/.pdf/.data` as today). On pick, show a small file chip above the input and route the next send through the file path (`FileProcessingService`/`LargeFileProcessingService`), streaming into the same `answer` sink. If this proves large, split file-Q&A into its own follow-up — keep the core chat shippable first.
- [ ] **Step 2:** Build + screenshot (file chip). Runtime: attach a small .txt, ask a question about it, confirm the answer streams.
- [ ] **Step 3: Commit** `feat(ui): file attach into single-answer flow`.

## Self-Review

- **Spec coverage:** chat-as-home (T2), one Q→A plain text no bubbles no history (T3/T5), copy affordance (T3), settings bottom sheet with grabber (T6), efficient opt-in screensaver top-center (T2 toggle + T7), real send/stop Button (T4), delete of old UI incl. 700-particle path efficiency (T7/T8). Models + haptics deepening are Plan 3; basic haptics folded into T1/T3.
- **Seam consistency:** all engine calls use the exact `HybridLLMService.shared` signatures from the map; `ChatMessage` migrated before MainViewModel deletion; `ColorManager` kept in environment.
- **Open risks:** file-Q&A (T9) is the least-specified and may split into Plan 3; token ordering now relies on `generateResponse` awaiting each `onToken` (single `answer` string, appended on MainActor) — verify order holds at runtime in T5.
