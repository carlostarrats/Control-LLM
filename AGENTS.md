# Control LLM

An iOS and iPadOS app (App Store name "Control - LLM Interface", app id 6752229004, bundle
`app.carlostarrats.control-llm`) that runs small language models on the device through a
bundled llama.cpp. The current state of the app and its release is in
[docs/STATUS.md](docs/STATUS.md). Read it before starting work.

## Promises the app makes

The app's value is privacy, and the App Store privacy label and `privacy-policy.md` state it
publicly. A change that breaks these makes both of them false:

- No analytics, tracking, crash-reporting or ad SDKs.
- The network is used only for model downloads from Hugging Face and for opening the Report
  page in Safari. If you add any other network use, update `privacy-policy.md` and the App
  Privacy answers in App Store Connect.
- Chats, voice and file text stay in memory only. Chats are cleared when the app closes and
  after 24 hours.

## Layout

- `Control LLM/`: app code. It uses Xcode synchronized folders, so a new file joins the
  target on its own.
- `Control LLM/Shared/Services/`: engine (`LLMService`, `HybridLLMService`,
  `LlamaCppBridge.mm`), models (`ModelCatalog`, `ModelDownloadService`), files
  (`AttachmentReader`, `DocumentExcerpt`) and speech.
- `Vendor/llama/`: the prebuilt llama.cpp library (b13759) and headers.
- `report-form/`: the Report page, a Cloudflare Worker. Deploy it with
  `npx wrangler deploy` from that folder.
- `docs/`: status, design rules (`notes/Design_System_Notes.md`, `design/dot-icons.md`),
  how files work (`notes/long-files.md`), App Store screenshots, and old plans in `history/`.

## Commands

Tests (95 unit tests, using a fake engine, plus the conversation benchmark below, which is off by default). "LF 17 Pro" is the simulator on this Mac; any iOS 18.5+ simulator works:

```bash
xcodebuild test -project "Control LLM.xcodeproj" -scheme "Control LLM" -destination "platform=iOS Simulator,name=LF 17 Pro" -parallel-testing-enabled NO -only-testing:"Control LLMTests"
```

The conversation benchmark: real models, scripted multi-turn chats, checking that each reply
follows the thread (and timing it). Off in normal runs. It uses every model downloaded in the
simulator's copy of the app ("LF 17 Pro Max" has them); the report is printed between
"BENCHMARK REPORT" lines. Run it after any change to prompts, history or the engine:

```bash
TEST_RUNNER_CONTROL_BENCH=1 xcodebuild test -project "Control LLM.xcodeproj" -scheme "Control LLM" -destination "platform=iOS Simulator,name=LF 17 Pro Max" -parallel-testing-enabled NO -only-testing:"Control LLMTests/ConversationBenchmark"
```

A test copy on the owner's iPhone: "Control Dev", a separate app next to the real Control
(its own models and settings). Find the phone's id with `xcrun devicectl list devices`:

```bash
xcodebuild build -project "Control LLM.xcodeproj" -scheme "Control LLM" -configuration Debug -destination "id=PHONE_ID" -derivedDataPath build/device PRODUCT_BUNDLE_IDENTIFIER=app.carlostarrats.control-llm.dev INFOPLIST_KEY_CFBundleDisplayName="Control Dev" -allowProvisioningUpdates
xcrun devicectl device install app --device PHONE_ID "build/device/Build/Products/Debug-iphoneos/Control LLM.app"
```

The conversation benchmark on the phone, for real answer times. Control Dev has its own
storage, so its models must be downloaded in it first, or copied from the simulator with
`xcrun devicectl device copy to --device PHONE_ID --source PATH/TO/NAME.gguf --domain-type
appDataContainer --domain-identifier app.carlostarrats.control-llm.dev --destination
Documents/Models/NAME.gguf`. The test targets
have no signing team in the project, so pass it:

```bash
TEST_RUNNER_CONTROL_BENCH=1 xcodebuild test -project "Control LLM.xcodeproj" -scheme "Control LLM" -destination "id=PHONE_ID" -derivedDataPath build/device PRODUCT_BUNDLE_IDENTIFIER=app.carlostarrats.control-llm.dev INFOPLIST_KEY_CFBundleDisplayName="Control Dev" DEVELOPMENT_TEAM=TV4QZT7A7X CODE_SIGN_STYLE=Automatic -allowProvisioningUpdates -parallel-testing-enabled NO -only-testing:"Control LLMTests/ConversationBenchmark"
```

A release. First raise `CURRENT_PROJECT_VERSION` in the project, since every upload needs a
new build number:

```bash
xcodebuild archive -project "Control LLM.xcodeproj" -scheme "Control LLM" -configuration Release -destination "generic/platform=iOS" -archivePath build/Control.xcarchive -allowProvisioningUpdates
xcodebuild -exportArchive -archivePath build/Control.xcarchive -exportOptionsPlist docs/release/ExportOptions.plist -exportPath build/export -allowProvisioningUpdates
asc builds upload --app 6752229004 --ipa "build/export/Control LLM.ipa" --wait --locale en-US --test-notes "..."
asc versions attach-build --version-id VERSION_ID --build-id BUILD_ID
asc validate --app 6752229004 --version-id VERSION_ID
asc review submit --app 6752229004 --version-id VERSION_ID --build-id BUILD_ID --platform IOS --confirm
```

## Adding or changing a model

Before a model is offered in `ModelCatalog.swift` (new model, new file of the same model, or
a llama.cpp update), download it in the "LF 17 Pro Max" simulator and run the conversation
benchmark above for it (`TEST_RUNNER_CONTROL_BENCH_MODELS=<part of its file name>`). It must
pass every check. The app sends earlier messages the same way for every model, but how well a
small model uses them varies, and a model whose chat format the app doesn't handle would lose
the thread. That bug made the owner repeat himself in 2.0. Record the result in
`docs/STATUS.md`.

## Gotchas

- **Debug symbols:** `llama.xcframework/*/dSYMs` are over GitHub's 100 MB limit and are
  ignored by git. Don't add them back; a push that contains them is rejected.
- **App Store Connect:**
  - `asc` uses an API key from the Mac's keychain.
  - The App Privacy commands (`asc web privacy ...`) also need `asc web auth login`. That
    login asks for Apple's two-factor code, so the owner has to run it in a real terminal.
    Run `asc web auth logout --all` when done: the owner doesn't want a lasting session.
  - `--test-notes` needs `--locale`.
  - Screenshots can't have an alpha channel.
- **Long files:** words in `DocumentExcerpt` are compared after being cut to 6 letters.
  See `docs/notes/long-files.md` before changing its word lists.
- **GPU and Stop:** llama.cpp checks the abort flag during prompt evaluation only on the CPU.
  On the GPU, Stop takes effect after the prompt pass.
- **Download cleanup:** temp files named `CFNetworkDownload*` or `ModelDownload-*` belong to
  downloads in progress. `DataCleanupManager` must skip them.
- **Owner's preferences:** answer in plain words, and ask before anything that is
  published or sent outside the Mac (pushes, uploads, App Store changes) unless he has
  already asked for it.
