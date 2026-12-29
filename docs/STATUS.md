# Where things stand

_Updated 2026-12-28._

## Release

- **Version 2.0, build 3: submitted to App Review on 2026-12-28, waiting for review.**
  Release type is the App Store default: it goes live when Apple approves it.
- The code is on GitHub (`carlostarrats/Control-LLM`). `main` and `engine-hardening` are the
  same commit. `main` has a "changes through a pull request" rule that the owner's pushes
  bypass.
- Build 3 is also on TestFlight in the "Internal Testing" group. **It has not been run on a
  real iPhone yet**, only in the simulator (iPhone 17 Pro, 17 Pro Max, iPad 13-inch).
- The local branch `backup-before-dsym-strip` is a copy taken before oversized debug files
  were removed from git history. It is only on the Mac, and it can be deleted.

## App Store Connect setup (2.0)

- **Age rating:** 18+ (the override is set, because the models can say anything). Not
  social media, no dating, no shared location.
- **Privacy label:** "Other User Content" and "Email Address", used for app functionality,
  not linked to the person, not used for tracking. Both come from the optional Report page
  (the flag next to an answer). Nothing else is collected; model downloads come from
  Hugging Face. Published on 2026-12-28.
- **Screenshots:** iPhone 6.9-inch (chat, voice, models, icons) and iPad 13-inch.
  Source files: `docs/app-store/`.
- **Keywords:** words already in the name ("Control - LLM Interface") and subtitle
  ("Private, Local AI") are left out, because Apple searches those anyway.
- **What's New and the description** cover the redesign, the seven models, GPU speed,
  voice, files, icons, Report and iPad.

## What the app does in 2.0

- Seven downloadable models, listed in `Shared/Services/ModelCatalog.swift`. Each one is
  checked against a SHA-256 hash after download. They run on the GPU.
- One question per page. Chats are cleared when the app closes, and questions older than
  24 hours are removed while it stays open.
- Dictation, and spoken conversation on the avatar screen (Apple's on-device speech).
- Attached files: PDFs (text, or scanned with on-device text recognition up to 12 pages),
  text, Markdown, CSV, JSON, RTF and photos. A long file sends each question the parts that
  match it. See [notes/long-files.md](notes/long-files.md).
- 12 app icons, colors and avatars, the FAQ, and the Report page (`report-form/`, a
  Cloudflare Worker at `control-report.lineform.workers.dev`).
- English, Spanish and French.

## Engine

- `LLMService` is the only owner of the llama.cpp model and context. Every bridge call runs
  on one serial queue. `generate` returns a stream; cancelling it stops that run only.
- `HybridLLMService` (main actor) is the app's entry point and holds the model and
  generation states. Loads, unloads and generations run one at a time.
- The bridge (`LlamaCppBridge.mm`) uses a 4,096-token context, which has room for a file
  excerpt, the question and an answer. It loads every layer on the GPU (`n_gpu_layers = 999`).
  On the GPU, Stop waits for the prompt pass to finish (a llama.cpp limitation).
- Reasoning text (`<think>`) is hidden, and output is cleaned up in `ModelOutputFilter.swift`.
- Tests: 95 unit tests in `Control LLMTests`, using a fake engine (no model needed), and an
  opt-in conversation benchmark that runs the real models (see AGENTS.md).

## In progress for the next version (on `engine-hardening`, not released yet)

From the owner trying 2.0 on 2026-12-28 (notes in `docs/ideas/next-iteration.md`, which is
only on this Mac):

- **Follow-up questions:** each question used to reach the model alone, so it couldn't
  follow a conversation. Now up to 4 earlier questions and answers go with it (2 with a file
  attached), shortened to 1,200 characters each, oldest dropped first when they don't fit.
  With a long file, the newest one is still kept, cut to 500 characters.
  The model is told when older messages were left out. Check with the conversation
  benchmark (see AGENTS.md).
- **Voice directions:** iOS 27 calls it Settings > Accessibility > Read & Speak > Voices
  ("Lectura y voz", "Lire et énoncer"); the older name is kept for older iOS.
- **Grabbers** removed from the pages under Settings, which close with their X.
- **Avatar screen:** a haptic on the voice button, and rings spread from it while listening.
- **Loading screen:** 3 seconds longer, then waits for the GPU warm-up and the selected
  model to load (up to 20 seconds more), so the app responds as soon as it opens.
- **Conversation benchmark, 2026-12-29** (simulator, final code): every model passed all 9
  checks: LFM3 1.7B, Qwen 3.5 2B, SmolLM3, Gemma 4 E2B, Granite 4.2 3B. Simulator times
  aren't meaningful for a phone. A control run with the earlier messages left out passed only
  2 of 9 for every model (the two file questions, whose answers are in the file), so the
  checks do catch a model that can't see the conversation.
- Not yet timed on a real iPhone: the earlier messages are read again before every answer,
  which may delay the first word in a long chat.

## Reviews

The 2.0 work went through 25 rounds of independent code review, repeated until a round
found no issues. The last rounds covered the long-file handling.

## Next

- Watch App Review. If Apple rejects it, the reason is shown in App Store Connect.
- Try build 3 from TestFlight on a real iPhone, especially voice, the GPU speed, and a long
  PDF.
- **From April 2027:** new uploads must be built with the iOS 27 SDK, and apps built with the
  iOS 27.1 SDK need iPhone Duo screenshots.

Older plans and bug notes from the 2026 rebuild are in [history/](history/).
