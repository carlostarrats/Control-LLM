# Engine Hardening Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Fix the six crash/hang/OOM bugs in Control LLM's on-device inference engine so the app stops freezing, stops getting killed during downloads/loads, and reliably answers after a restart — without rewriting the llama.cpp integration.

**Architecture:** Targeted fixes to the existing Swift/Objective-C++ engine layer only. No new dependencies, no architectural changes, no UI changes. Each task is one bounded fix, ends with a green build and a specific observable verification in the iOS Simulator, and gets its own commit. This plan is Plan 1 of 3 (Engine Hardening → UI Rebuild → Models+Haptics); it produces a strictly more stable app on its own.

**Tech Stack:** Swift 5.0, Objective-C++ (`.mm`), llama.cpp (`libllama.a`, Sep 2025 build), Xcode / `xcodebuild`, iOS 18.5 deployment target, XCTest.

## Global Constraints

- IPHONEOS_DEPLOYMENT_TARGET = 18.5; SWIFT_VERSION = 5.0 (copied from `project.pbxproj`).
- Xcode scheme name is exactly `Control LLM`. Project file: `Control LLM.xcodeproj`.
- On-device only: introduce **no** new network calls or third-party dependencies.
- Do **not** change the C ABI of the `llm_bridge_*` functions (they're called across the Swift/ObjC++ boundary via the bridging header). Internal-only changes.
- Work on a feature branch, never `main` or a `Release-*` branch. Commit after every task.
- Preserve existing `SecureLogger` / `#if DEBUG` logging discipline; do not add `print()` or unconditional `NSLog` of prompt/response content.

---

## Pre-flight (do once before Task 1)

- [ ] **Step A: Create the feature branch**

```bash
cd "/Users/carlostarrats/Documents/Projects/Control LLM"
git checkout -b engine-hardening
```

- [ ] **Step B: Confirm a clean baseline build**

Run:
```bash
xcodebuild build \
  -project "Control LLM.xcodeproj" \
  -scheme "Control LLM" \
  -destination 'generic/platform=iOS Simulator' \
  -quiet
```
Expected: `** BUILD SUCCEEDED **`. If it fails before any change, stop and resolve the environment first (see `Control LLM/User_Problem_Analysis.md` for the deep-clean procedure).

- [ ] **Step C: Pick a booted simulator for runtime checks**

Run:
```bash
xcrun simctl list devices booted
```
If none is booted, boot one (any iPhone running iOS 18.x), e.g.:
```bash
xcrun simctl boot "iPhone 16" || true
open -a Simulator
```
Use this same device for every "run and observe" step below. Runtime verification uses the `ios-simulator-dev` skill (build → install → launch → drive → read logs).

---

### Task 1: Unlock the bridge mutex on the two failure paths (deadlock fix)

**Files:**
- Modify: `Control LLM/Shared/Services/LlamaCppBridge.mm:608-613` and `:626-631`

**Interfaces:**
- Consumes: nothing from other tasks. `s_bridge_mutex` (file-static `pthread_mutex_t`, locked at line 512).
- Produces: no signature change. `llm_bridge_generate_stream_block` still `void`-returning with the same callback contract.

**Why:** Both early-returns call `callback(NULL); return;` while `s_bridge_mutex` is still locked (locked at 512). If sampler init ever fails, every later model op blocks forever → total app hang.

- [ ] **Step 1: Add the missing unlock in the sampler-init-failure path**

In the block at lines 608-613, change:
```objc
    if (!smpl) {
        NSLog(@"LlamaCppBridge: Failed to initialize streaming sampler chain");
        // Call callback with NULL to indicate failure/completion
        callback(NULL);
        return;
    }
```
to:
```objc
    if (!smpl) {
        NSLog(@"LlamaCppBridge: Failed to initialize streaming sampler chain");
        pthread_mutex_unlock(&s_bridge_mutex);
        // Call callback with NULL to indicate failure/completion
        callback(NULL);
        return;
    }
```

- [ ] **Step 2: Add the missing unlock in the empty-chain path**

In the block at lines 626-631, change:
```objc
    if (llama_sampler_chain_n(smpl) == 0) {
        NSLog(@"LlamaCppBridge: Streaming sampler chain is empty after initialization");
        llama_sampler_free(smpl);
        callback(NULL);
        return;
    }
```
to:
```objc
    if (llama_sampler_chain_n(smpl) == 0) {
        NSLog(@"LlamaCppBridge: Streaming sampler chain is empty after initialization");
        llama_sampler_free(smpl);
        pthread_mutex_unlock(&s_bridge_mutex);
        callback(NULL);
        return;
    }
```

- [ ] **Step 3: Audit every other exit of this function for a matching unlock**

Read `llm_bridge_generate_stream_block` from line 512 (the `pthread_mutex_lock`) to its closing brace. Confirm **every** `return` and the normal fall-through after the generation loop is preceded by exactly one `pthread_mutex_unlock(&s_bridge_mutex)`. The known-good exits already unlocking: lines 518, 526, 534, 574, 599. Do not add a second unlock to any path that already has one (double-unlock is undefined behavior).

- [ ] **Step 4: Build**

Run:
```bash
xcodebuild build -project "Control LLM.xcodeproj" -scheme "Control LLM" \
  -destination 'generic/platform=iOS Simulator' -quiet
```
Expected: `** BUILD SUCCEEDED **`.

- [ ] **Step 5: Runtime smoke check**

Install & launch the app on the booted simulator, send 3 short prompts back-to-back, and confirm each returns a response and the app never freezes. (The failure paths are hard to force, so this confirms no regression on the happy path; the fix is proven by code audit in Step 3.)

- [ ] **Step 6: Commit**

```bash
git add "Control LLM/Shared/Services/LlamaCppBridge.mm"
git commit -m "fix(bridge): unlock mutex on sampler-init failure paths to prevent deadlock"
```

---

### Task 2: Reset thinking-mode state per generation ("no response after restart" — cause #2)

**Files:**
- Modify: `Control LLM/Shared/Services/LlamaCppBridge.mm` — remove `static` decl at `:685`, add a local decl near `:639`.

**Interfaces:**
- Consumes: nothing. Produces: no signature change.

**Why:** `static bool in_thinking_mode = false;` at line 685 is a function-static, so its value survives between calls. If a generation ends while inside an unclosed `<think>` block, the next generation starts with `in_thinking_mode == true` and blanks every token → thinking dots, no visible answer. Making it a per-call local resets it every generation.

- [ ] **Step 1: Declare a per-call local before the generation loop**

At line 639 (just before the `int cancellation_check_counter = 0;` line), add:
```objc
    bool in_thinking_mode = false; // per-generation state; reset every call (was a leaky function-static)
```

- [ ] **Step 2: Remove the leaky static declaration inside the loop**

At line 685, delete the line:
```objc
                static bool in_thinking_mode = false;
```
(Leave the surrounding `<think>`/`</think>` detection logic at lines 686-697 unchanged — it now reads/writes the per-call local from Step 1.)

- [ ] **Step 3: Build**

Run:
```bash
xcodebuild build -project "Control LLM.xcodeproj" -scheme "Control LLM" \
  -destination 'generic/platform=iOS Simulator' -quiet
```
Expected: `** BUILD SUCCEEDED **`.

- [ ] **Step 4: Runtime verification against the reported bug**

Using a thinking-capable model (Qwen3 1.7B): send a prompt, let it answer, then send a prompt likely to trigger reasoning (e.g. "Think step by step: what is 17 × 23?"), confirm a visible answer appears. Then repeat the second prompt several times in a row — every attempt must show visible output (previously a run that ended mid-`<think>` would blank all subsequent output). Watch the log for `in_thinking_mode`-driven blanking not persisting.

- [ ] **Step 5: Commit**

```bash
git add "Control LLM/Shared/Services/LlamaCppBridge.mm"
git commit -m "fix(bridge): reset thinking-mode per generation so restarts render output"
```

---

### Task 3: Fix the model-switch unload race ("no response after restart" — cause #1)

**Files:**
- Modify: `Control LLM/Shared/Services/LLMService.swift:317-345`

**Interfaces:**
- Consumes: existing `unloadModel()` (sync), `preWarmMemoryForModel(_:) async`, `preLoadModelCache(_:) async`, `loadModelWithLlamaCpp() async throws`.
- Produces: no signature change to `performActualModelLoad`.

**Why:** The current code spawns `Task.detached { self?.unloadModel() }` inside an `async let`. `await backgroundTasks` only awaits the closure that *spawns* the detached tasks — not the unload itself. So `unloadModel()` (which frees and nils `llamaModel`/`llamaContext`, and nulls `s_model` in the bridge) can run concurrently with the fresh `loadModelWithLlamaCpp()`, freeing the model just loaded → generation runs against NULL → thinking dots, no response. Harmless on first launch (nothing to unload), live on every restart/switch — exactly the documented symptom.

- [ ] **Step 1: Replace the racing block with an ordered unload-then-load**

Replace lines 317-345 (from the `// PERFORMANCE OPTIMIZATION: Enhanced parallel model switching` comment through `await backgroundTasks`) with:
```swift
        // Clear the previous model FIRST and synchronously, so it can never race
        // (and free) the fresh model we're about to load. This is the fix for the
        // "no response after restart / model switch" bug.
        unloadModel()

        // Independent prep work that does NOT touch the model pointers can still run
        // in parallel with each other while we set up the new model info.
        async let preWarm: Void = preWarmMemoryForModel(modelFilename)
        async let preLoad: Void = preLoadModelCache(modelFilename)

        // Set new model info
        self.modelPath = modelURL.path
        self.currentModelFilename = modelFilename

        // Reset conversation count when switching models
        conversationCount = 0

        // Wait for the independent prep to finish before loading
        _ = await (preWarm, preLoad)
```

- [ ] **Step 2: Confirm the prep methods are safe to run before load**

Read `preWarmMemoryForModel(_:)` and `preLoadModelCache(_:)`. Verify neither sets or reads `llamaModel`/`llamaContext` (they should only touch memory/cache warming). If either does touch the model pointers, move it to run *after* `loadModelWithLlamaCpp()` instead of in the `async let`. Note the finding for the reviewer.

- [ ] **Step 3: Build**

Run:
```bash
xcodebuild build -project "Control LLM.xcodeproj" -scheme "Control LLM" \
  -destination 'generic/platform=iOS Simulator' -quiet
```
Expected: `** BUILD SUCCEEDED **`.

- [ ] **Step 4: Runtime verification — the restart scenario**

1. Launch the app, send a prompt, confirm a response.
2. Terminate the app: `xcrun simctl terminate booted <bundle-id>` (get the id from `xcrun simctl listapps booted | grep -i control`).
3. Relaunch and immediately send a prompt. Confirm a response appears (previously: indefinite thinking dots).
4. Switch models in Settings, then send a prompt on the newly selected model — confirm a response. Repeat the switch 3×.

- [ ] **Step 5: Commit**

```bash
git add "Control LLM/Shared/Services/LLMService.swift"
git commit -m "fix(llm): unload previous model synchronously before load to end restart race"
```

---

### Task 4: Make the streaming continuation thread-safe + handle the memory-failure marker

**Files:**
- Modify: `Control LLM/Shared/Services/LLMService.swift:740-813`

**Interfaces:**
- Consumes: `llm_bridge_generate_stream_block`, `onToken: (String) async -> Void`, the `"__MEMORY_ALLOCATION_FAILED__"` and `"__TOKEN_LIMIT_REACHED__"` markers emitted by the bridge.
- Produces: no signature change to the enclosing streaming function.

**Why:** `var hasCompleted` is read/written from the timeout `Task`, the background dispatch, and the streaming callback with no synchronization — if the 180 s timeout races the completion `NULL`, both can pass the `!hasCompleted` check and call `continuation.resume` twice → Swift traps ("resumed twice") → crash. Separately, the bridge's `__MEMORY_ALLOCATION_FAILED__` marker (LlamaCppBridge.mm:598) is not recognized here, so it's treated as a normal token and the stream hangs until the 180 s timeout.

- [ ] **Step 1: Replace the unsynchronized flag with a lock-guarded single-completion helper**

Replace line 742 (`var hasCompleted = false`) with:
```swift
            // Serialize completion so timeout, error, and NULL-completion can never double-resume.
            let completionLock = NSLock()
            var hasCompleted = false
            @Sendable func completeOnce(_ action: () -> Void) {
                completionLock.lock()
                defer { completionLock.unlock() }
                guard !hasCompleted else { return }
                hasCompleted = true
                action()
            }
```

- [ ] **Step 2: Route the timeout through `completeOnce`**

Replace the timeout body (lines 752-755):
```swift
                if !hasCompleted {
                    hasCompleted = true
                    continuation.resume(throwing: NSError(domain: "LLMService", code: 20, userInfo: [NSLocalizedDescriptionKey: "Streaming generation timed out. This may happen with very large documents requiring multi-pass processing."]))
                }
```
with:
```swift
                completeOnce {
                    continuation.resume(throwing: NSError(domain: "LLMService", code: 20, userInfo: [NSLocalizedDescriptionKey: "Streaming generation timed out. This may happen with very large documents requiring multi-pass processing."]))
                }
```

- [ ] **Step 3: Route the invalid-strings guard through `completeOnce`**

Replace lines 762-766:
```swift
                    if !hasCompleted {
                        hasCompleted = true
                        timeoutTask.cancel()
                        continuation.resume(throwing: NSError(domain: "LLMService", code: 19, userInfo: [NSLocalizedDescriptionKey: "Invalid strings for C++ bridge"]))
                    }
```
with:
```swift
                    completeOnce {
                        timeoutTask.cancel()
                        continuation.resume(throwing: NSError(domain: "LLMService", code: 19, userInfo: [NSLocalizedDescriptionKey: "Invalid strings for C++ bridge"]))
                    }
```

- [ ] **Step 4: Add memory-failure marker handling and route the token-limit + completion paths through `completeOnce`; drop per-token log spam**

Replace the whole callback body passed to `llm_bridge_generate_stream_block` (lines 772-808, the closure `{ piece in ... }`) with:
```swift
                        llm_bridge_generate_stream_block(context, modelNameCString, promptCString, { piece in
                            if let piece = piece {
                                let pieceString = String(cString: piece, encoding: .utf8) ?? ""

                                // Model ran out of memory mid-generation (emitted by the bridge).
                                if pieceString == "__MEMORY_ALLOCATION_FAILED__" {
                                    completeOnce {
                                        timeoutTask.cancel()
                                        continuation.resume(throwing: NSError(domain: "LLMService", code: 28, userInfo: [NSLocalizedDescriptionKey: "The model ran out of memory while generating. Try a smaller model or a shorter prompt."]))
                                    }
                                    return
                                }

                                // Reached the max token limit.
                                if pieceString == "__TOKEN_LIMIT_REACHED__" {
                                    completeOnce {
                                        timeoutTask.cancel()
                                        continuation.resume(throwing: NSError(domain: "LLMService", code: 27, userInfo: [NSLocalizedDescriptionKey: "Response generation reached the maximum token limit (2000 tokens). The response may be incomplete. Consider asking a more specific question or breaking your request into smaller parts."]))
                                    }
                                    return
                                }

                                if !pieceString.isEmpty {
                                    DispatchQueue.main.async {
                                        Task { await onToken(pieceString) }
                                    }
                                }
                            } else {
                                // NULL piece = stream finished normally.
                                completeOnce {
                                    timeoutTask.cancel()
                                    continuation.resume(returning: ())
                                }
                            }
                        }, Int32(maxTokens))
```
(This removes the five per-token `NSLog` lines at 790, 791, 793, 795, 797 that ran on the main thread during streaming.)

- [ ] **Step 5: Build**

Run:
```bash
xcodebuild build -project "Control LLM.xcodeproj" -scheme "Control LLM" \
  -destination 'generic/platform=iOS Simulator' -quiet
```
Expected: `** BUILD SUCCEEDED **`.

- [ ] **Step 6: Runtime verification**

1. Send a normal prompt → confirm a streamed response and clean completion.
2. Send a prompt, then tap Stop mid-generation several times → confirm no crash and the UI settles (exercises the completion race).
3. If feasible, load the largest model on a memory-constrained simulator and send a long prompt to try to trigger the memory path → confirm you get the "ran out of memory" error rather than an indefinite hang. (Best-effort; the race fix in steps 1-4 is the primary deliverable.)

- [ ] **Step 7: Commit**

```bash
git add "Control LLM/Shared/Services/LLMService.swift"
git commit -m "fix(llm): guard continuation against double-resume; handle OOM marker; drop per-token logging"
```

---

### Task 5: Stream model downloads to disk (OOM fix)

**Files:**
- Modify: `Control LLM/Shared/Services/ModelDownloadService.swift:200-269` and the `downloadTasks` dictionary declaration (search the file for `downloadTasks`) and the `monitorDownloadProgress` signature at `:258`.

**Interfaces:**
- Consumes: `ModelDownloadConfig` (`filename`, `downloadURL`), `downloadProgress: [String: Double]`, `downloadErrors`.
- Produces: `performDownload(config:modelFilename:)` unchanged signature; `monitorDownloadProgress(task:modelFilename:)` param type widened to `URLSessionTask`.

**Why:** `URLSession.shared.dataTask` buffers the **entire** response (0.8–4.3 GB) into a single `Data` before `data.write(to:)` — an instant jetsam kill on device for larger models. `downloadTask` streams straight to a temp file on disk; its `.progress` is what `monitorDownloadProgress` already reads, so the progress UI keeps working.

- [ ] **Step 1: Widen the stored-task type and the monitor signature to `URLSessionTask`**

Find the declaration of `downloadTasks` (a dictionary, currently typed to `URLSessionDataTask`). Change its value type to `URLSessionTask`, e.g.:
```swift
    private var downloadTasks: [String: URLSessionTask] = [:]
```
Change the monitor signature at line 258 from:
```swift
    private func monitorDownloadProgress(task: URLSessionDataTask, modelFilename: String) async {
```
to:
```swift
    private func monitorDownloadProgress(task: URLSessionTask, modelFilename: String) async {
```
(Its body only touches `task.progress`, which is on `URLSessionTask` — no other change needed.)

- [ ] **Step 2: Replace the buffering download with a streaming download**

Replace lines 220-255 (from `// Use URLSession with proper progress tracking` through `try data.write(to: destinationURL)`) with:
```swift
        // Stream the download straight to disk. Never buffer the whole (multi-GB) model in RAM.
        let (tempFileURL, response) = try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<(URL, URLResponse?), Error>) in
            let task = URLSession.shared.downloadTask(with: url) { location, response, error in
                if let error = error {
                    continuation.resume(throwing: error)
                    return
                }
                guard let location = location else {
                    continuation.resume(throwing: ModelDownloadError.downloadFailed("No file received"))
                    return
                }
                // `location` is deleted as soon as this handler returns, so move it out synchronously.
                let staged = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
                do {
                    try FileManager.default.moveItem(at: location, to: staged)
                    continuation.resume(returning: (staged, response))
                } catch {
                    continuation.resume(throwing: error)
                }
            }

            // Store task for potential cancellation
            downloadTasks[modelFilename] = task

            // Start download
            task.resume()

            // Monitor progress
            Task {
                await monitorDownloadProgress(task: task, modelFilename: modelFilename)
            }
        }

        // Check response
        guard let httpResponse = response as? HTTPURLResponse,
              (200...299).contains(httpResponse.statusCode) else {
            try? FileManager.default.removeItem(at: tempFileURL)
            throw ModelDownloadError.downloadFailed("Download failed with invalid response")
        }

        // Move the completed file into place (a local filesystem move, no RAM blowup)
        try FileManager.default.moveItem(at: tempFileURL, to: destinationURL)
```

- [ ] **Step 3: Build**

Run:
```bash
xcodebuild build -project "Control LLM.xcodeproj" -scheme "Control LLM" \
  -destination 'generic/platform=iOS Simulator' -quiet
```
Expected: `** BUILD SUCCEEDED **`.

- [ ] **Step 4: Runtime verification with the memory gauge**

1. Run the app from Xcode (or attach to the process) so the Debug Navigator **Memory** gauge is visible.
2. Trigger a model download (any model) from Settings → Models.
3. Confirm the progress bar advances and resident memory stays roughly flat (a few tens of MB of churn) instead of climbing toward the model's full size. Confirm the model appears as installed and loads afterward.
4. Cancel a download mid-way and confirm it stops cleanly (exercises the stored-task cancellation).

- [ ] **Step 5: Commit**

```bash
git add "Control LLM/Shared/Services/ModelDownloadService.swift"
git commit -m "fix(download): stream model downloads to disk to prevent OOM on large models"
```

---

### Task 6: Chunked, bundled-aware model-load validation (OOM fix)

**Files:**
- Modify: `Control LLM/Shared/Services/ModelValidationService.swift:125-204`
- Create: `Control LLMTests/ModelValidationHashTests.swift`

**Interfaces:**
- Consumes: `SHA256` (CryptoKit), `bundledModelNames`, `modelChecksums`, `validateBundledModel(at:) async throws -> Bool`, `validateModelStructure(at:) async throws -> Bool`.
- Produces: new internal `static func sha256Hex(ofFileAt url: URL) throws -> String` (returns lowercase hex, **no** `"SHA256:"` prefix) used by `calculateSHA256Checksum`.

**Why:** `validateModel` calls `calculateSHA256Checksum` at line 142 **before** the bundled-model check at 149, and that helper uses `Data(contentsOf:)` — loading the whole file (up to 4.3 GB) into one buffer on **every** load. For bundled models the hash is then discarded (bundled path returns first). Fix: skip hashing entirely for bundled models, and hash externals in 1 MB chunks (the pattern `ModelIntegrityChecker` already uses).

- [ ] **Step 1: Write the failing unit test for chunked hashing**

Create `Control LLMTests/ModelValidationHashTests.swift`:
```swift
import XCTest
import CryptoKit
@testable import Control_LLM

final class ModelValidationHashTests: XCTestCase {
    func testChunkedHashMatchesWholeFileHash() throws {
        // A payload larger than one 1 MB chunk to exercise the streaming loop.
        let bytes = (0..<(1024 * 1024 + 1234)).map { UInt8($0 & 0xFF) }
        let data = Data(bytes)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try data.write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }

        let expected = SHA256.hash(data: data).compactMap { String(format: "%02x", $0) }.joined()
        let actual = try ModelValidationService.sha256Hex(ofFileAt: url)

        XCTAssertEqual(actual, expected)
    }
}
```

- [ ] **Step 2: Run the test to verify it fails**

Run:
```bash
xcodebuild test -project "Control LLM.xcodeproj" -scheme "Control LLM" \
  -destination 'platform=iOS Simulator,name=iPhone 16' \
  -only-testing:"Control LLMTests/ModelValidationHashTests" -quiet
```
Expected: FAIL — compile error `type 'ModelValidationService' has no member 'sha256Hex'`.

- [ ] **Step 3: Add the chunked hasher**

In `ModelValidationService`, add this method (place it directly above `calculateSHA256Checksum` at line 191):
```swift
    /// Streams a file through SHA-256 in 1 MB chunks so multi-GB models are never
    /// fully resident in memory. Returns lowercase hex with no prefix.
    static func sha256Hex(ofFileAt url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        let chunkSize = 1024 * 1024 // 1 MB
        while true {
            let chunk = try handle.read(upToCount: chunkSize) ?? Data()
            if chunk.isEmpty { break }
            hasher.update(data: chunk)
        }
        return hasher.finalize().compactMap { String(format: "%02x", $0) }.joined()
    }
```

- [ ] **Step 4: Make `calculateSHA256Checksum` use the chunked hasher**

Replace the body of `calculateSHA256Checksum` (lines 191-204) with:
```swift
    private func calculateSHA256Checksum(for fileURL: URL) async throws -> String {
        return try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                do {
                    let hashString = try ModelValidationService.sha256Hex(ofFileAt: fileURL)
                    continuation.resume(returning: "SHA256:\(hashString)")
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }
```

- [ ] **Step 5: Skip hashing entirely for bundled models (reorder the checks)**

In `validateModel`, move the bundled-model short-circuit above the hash. Replace lines 141-153:
```swift
        // Calculate SHA-256 checksum
        let calculatedChecksum = try await calculateSHA256Checksum(for: modelURL)
        SecureLogger.log("ModelValidationService: Calculated checksum: \(calculatedChecksum)")
        
        // Get expected checksum
        let expected = expectedChecksum ?? modelChecksums[modelURL.lastPathComponent]
        
        // Check if this is a bundled model
        let isBundledModel = bundledModelNames.contains(modelURL.lastPathComponent)
        
        if isBundledModel {
            SecureLogger.log("ModelValidationService: Bundled model detected - performing basic validation for \(modelURL.lastPathComponent)")
            return try await validateBundledModel(at: modelURL)
        }
```
with:
```swift
        // Bundled models are shipped inside the app bundle and are already trusted:
        // validate structurally WITHOUT hashing the whole (multi-GB) file.
        let isBundledModel = bundledModelNames.contains(modelURL.lastPathComponent)
        if isBundledModel {
            SecureLogger.log("ModelValidationService: Bundled model detected - performing basic validation for \(modelURL.lastPathComponent)")
            return try await validateBundledModel(at: modelURL)
        }

        // For external (downloaded) models only, compute the checksum (chunked/streamed).
        let calculatedChecksum = try await calculateSHA256Checksum(for: modelURL)
        SecureLogger.log("ModelValidationService: Calculated checksum: \(calculatedChecksum)")

        // Get expected checksum
        let expected = expectedChecksum ?? modelChecksums[modelURL.lastPathComponent]
```
(The external-model checksum/structure logic at lines 156-185 is unchanged and now runs against `expected`/`calculatedChecksum` exactly as before.)

- [ ] **Step 6: Run the test to verify it passes**

Run:
```bash
xcodebuild test -project "Control LLM.xcodeproj" -scheme "Control LLM" \
  -destination 'platform=iOS Simulator,name=iPhone 16' \
  -only-testing:"Control LLMTests/ModelValidationHashTests" -quiet
```
Expected: PASS.

- [ ] **Step 7: Runtime verification with the memory gauge**

Run the app from Xcode with the Memory gauge visible. Load a bundled model and a downloaded model. Confirm neither load spikes resident memory by the model's file size (previously every load did). Confirm both models still load and answer.

- [ ] **Step 8: Commit**

```bash
git add "Control LLM/Shared/Services/ModelValidationService.swift" "Control LLMTests/ModelValidationHashTests.swift"
git commit -m "fix(validation): chunked hashing + skip hashing bundled models to prevent OOM on load"
```

---

## Deferred to later plans (explicitly NOT in this plan)

Logged here so they aren't silently dropped:
- **Image OCR result discarded** (`FileProcessingService.swift:175-194`) and **PDF/image security validation dead code** (`:77-100`) → these are broken-feature / security-hardening items, folded into Plan 3 (Models + Haptics + file-handling cleanup).
- **UI-layer bugs** (send-button deadlock, keyboard-observer leak, 700-particle perf, streaming reformat, token-to-wrong-message, ViewRecycler) → resolved by the rebuild in Plan 2 (UI Rebuild); fixing them in the current UI would be throwaway work.
- **Certificate-pinning theater / checksum-table placeholders** → security cleanup, Plan 3.
- **Test suites shipping in app target**, **stale planning docs** → hygiene, Plan 2/3.

## Self-Review

- **Spec coverage:** This plan implements the spec's "Engine hardening (fold in, don't rewrite)" section — all five Critical items (download OOM, load OOM, mutex deadlock, restart race incl. both causes, continuation double-resume) plus the High "memory-failure completes the stream" item. Image OCR (a High item) is explicitly deferred with a pointer above. UI/models/haptics belong to Plans 2/3 per the spec's build order.
- **Placeholder scan:** No TBD/TODO; every code step shows complete code; the one unit test contains full source; verification steps state exact commands and observable expectations.
- **Type consistency:** `sha256Hex(ofFileAt:)` is defined in Task 6 Step 3 and consumed in Step 4 and the test with matching signature/return (lowercase hex, no prefix). `monitorDownloadProgress(task:)` widened to `URLSessionTask` in Task 5 Step 1 and the stored `downloadTasks` type matches. `completeOnce` defined and used consistently within Task 4.
