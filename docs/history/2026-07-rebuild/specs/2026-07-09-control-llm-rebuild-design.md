# Control LLM — Rebuild & Redesign Design

**Date:** 2026-07-09
**Status:** Approved direction (subject to tweaks during build)

## Vision

Control LLM is a text-only, fully on-device LLM app for iOS. This effort rebuilds the
**UI layer** around a radically simpler, minimalist interaction model and **hardens the
existing engine** (llama.cpp + model management) rather than rewriting it.

The driving problem is not looks, code cleanliness, or a new purpose — it is that the app
**feels clunky to use**. Much of that clunk is a mix of real bugs and an over-complex UI.
The redesign removes the complexity; the engine fixes remove the bugs.

## Guiding principle

> **Harden the engine. Rebuild the front.**

The llama.cpp/model layer works — it does the genuinely hard part. We keep it and fix its
critical bugs. The UI (a 1,878-line chat screen, a 700-view visualizer, fragile navigation)
is where the clunk lives, so it is replaced with a handful of small, focused screens.

---

## The three screens

### 1. Chat (home)

The app launches directly into chat.

```
┌──────────────────────────┐
│            ◐             │  screensaver toggle (top-center)
│                          │
│  What's the capital of   │  the question · plain text, left-aligned
│  France?                 │
│  ──────────────────────  │  divider line
│  Paris is the capital    │  the answer · plain text, streams in
│  of France...            │
│                      ⧉   │  subtle copy button
│                          │
│  ┌────────────────────┐  │
│  │ Ask something…   ▲ │  │  input + send / stop (a real Button)
│  └────────────────────┘  │
└──────────────────────────┘
       ⌃ swipe up = Settings
```

- **One question, one answer. No running history, no bubbles.** Asking a new question
  replaces what's on screen. Nothing is stored or scrolled back to.
- The previous answer disappears when a new question is asked. A single **copy** affordance
  on the answer is the only recourse (so a good answer isn't lost with zero friction).
- **File attach** (📎) lives in/near the input. An attached file shows as a small chip above
  the field before sending.
- **Send/stop is a real SwiftUI `Button`** (not a tap gesture on a glyph) so it's accessible
  and single-tap reliable.

### 2. Settings (swipe-up bottom sheet)

- Pulled up from chat via a **grabber at the top**; swipe down to dismiss back to chat.
- Contains what exists today, re-homed into the sheet: **appearance**, **models**
  (pick / download / see active), **language**, **FAQ**, **credits**.
- Presentation changes; the settings content itself is largely kept.

### 3. Screensaver (opt-in, energy-efficient)

- Toggled on via the **top-center button**; tapping anywhere on the screensaver returns to chat.
- **Manual on/off only** — no auto-idle trigger.
- Rebuilt for efficiency: driven by the existing Metal shaders
  (`FlowingRingShaders.metal` / `RippleShaders.metal`) at a **capped low frame rate**, instead
  of 700 animated SwiftUI views + multiple timers. Goal: sips battery, doesn't drain it.

---

## Under the hood (UI state)

A tiny chat state model replaces the current sprawl:

- `currentQuestion: String`
- `currentAnswer: String`
- `isGenerating: Bool`

Wired to the hardened LLM service. That is the entire chat brain — no message array, no
date-grouping, no per-token full-thread reformatting.

---

## Engine hardening (fold in, don't rewrite)

These are fixed as part of the rebuild because they cause crashes/hangs and directly feed the
"clunky" feeling. Full detail lives in the audit; the load-bearing ones:

**Critical**
- Model **download** streams to disk (`downloadTask`), not buffered into RAM — fixes OOM crash.
- Model **load** validation stops reading the whole file into RAM on every load
  (`ModelValidationService`); use chunked hashing like the other hashers already do.
- Unlock the two early-return paths that leave the bridge **mutex locked forever**
  (`LlamaCppBridge.mm` sampler-init failures).
- Fix the **"no response after restart"** race: the detached `unloadModel()` that runs
  concurrently with a fresh load (`LLMService`), and the `static in_thinking_mode` flag that
  persists across generations (`LlamaCppBridge.mm`).
- Guard the **continuation double-resume** race (timeout vs. completion) in `LLMService`.

**High / feel**
- Send flow can't deadlock the button on early returns (naturally resolved by the new,
  simpler send path + real `Button`).
- Uploaded **images actually get OCR'd** (result no longer discarded).
- Memory-failure during generation completes the stream instead of hanging to timeout.

## Models to add

The vendored `libllama.a` (Sep 2025) already supports these architectures — no rebuild needed:

- **LFM2-1.2B** (`LiquidAI/LFM2-1.2B-GGUF`) — fast, tiny, low-RAM.
- **SmolLM3-3B** (`unsloth/SmolLM3-3B-GGUF`) — replaces the outdated SmolLM2.
- **Qwen3-4B** (`Qwen/Qwen3-4B-GGUF`) — top-quality tier if RAM allows; else **Qwen3-0.6B**.
- Optional: **Gemma 3 270M** as an "instant" tier.

Keep Qwen3 1.7B and Gemma 3 1B. Retire SmolLM2; demote Llama 3.2 1B. Ensure `/think`
templates are stripped so no stray `<think>` blocks leak into answers.

## Haptics

Unify the two competing implementations (`FeedbackService` and `HapticManager`) into one that
calls `.prepare()`, then add feedback at the moments that matter: answer complete, generation
stopped, model load success/fail, download complete, copy, errors.

---

## What gets deleted

- `TextModalView.swift` (1,878 lines) → small focused views: `ChatView`, `QuestionAnswerView`,
  `InputBar`.
- `MessageBubble` and all bubble styling.
- Running-history / date-grouping logic and the dual message-mutation mechanisms.
- The 700-view `ParticleVisualizerView` animation approach (replaced by shader-driven screensaver).
- `ViewRecycler` `AnyView` caching and the associated sheet machinery.
- Test suites shipping in the app target (`SecurityTestSuite`, `SimpleAcceptanceTest`,
  `TestRunner`) → moved to the test target or removed.
- Stale planning docs in the repo root.

## Non-goals (this pass)

- No visual/brand overhaul beyond what the new layout requires (identity — IBM Plex Mono,
  dark palette — is kept; "keep some, rethink rest").
- No rewrite of the llama.cpp integration or model-management core.
- No new llama.cpp build (only ship models the current `libllama.a` supports).
- No cloud / networked inference.

## Open items the user may tweak

- Copy button: keep / drop / replace with swipe-to-previous.
- Screensaver toggle: top-center vs. top-right; manual-only vs. optional auto-idle.
- Whether Settings is a true bottom sheet vs. full-screen swipe-up.
- Exact final model lineup.

## Build order (high level)

1. Engine-layer critical fixes (design-independent; unblocks everything).
2. New Chat screen + state model (the core of the new feel).
3. Settings bottom sheet re-home.
4. Efficient screensaver.
5. Add models + unify/expand haptics.

Each stage gets verified in the simulator before moving on.
