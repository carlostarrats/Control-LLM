//
//  FirstRunSetupManager.swift
//  Control LLM
//
//  Created by Carlos Tarrats on 9/8/25.
//

import Foundation
import SwiftUI

/// Manages the first run setup process with progress tracking
class FirstRunSetupManager: ObservableObject {
    @Published var progress: Double = 0.0
    @Published var statusMessages: [String] = []
    @Published var isComplete = false
    
    private let firstRunManager = FirstRunManager.shared
    
    /// Performs the complete first run setup process
    func performFirstRunSetup() async {
        
        // Check if this is a version update vs true first run
        let isVersionUpdate = isVersionUpdate()
        
        if isVersionUpdate {
            updateStatus(NSLocalizedString("> APP UPDATED - REBUILDING KERNELS...", comment: ""))
        } else {
            updateStatus(NSLocalizedString("> INITIALIZING METAL BACKEND...", comment: ""))
        }
        updateProgress(0.1)
        try? await Task.sleep(nanoseconds: 1_000_000_000) // 1 second
        
        // Step 2: Start Metal compilation in background (don't wait for it)
        updateStatus(NSLocalizedString("> COMPILING SHADER KERNELS...", comment: ""))
        updateProgress(0.2)
        
        // Test Metal compilation with DispatchQueue.global().async (background thread)
        DispatchQueue.global().async {
            llm_bridge_preload_metal_shaders()
        }
        
        // Step 3: Progress updates for 19 seconds
        await simulateProgressUpdates()

        // The app used to have more setup steps after this screen, which gave
        // the GPU warm-up time to finish. Now the chat opens straight away, so
        // wait here until the warm-up is done (up to 20 seconds more on a slow
        // device) and the app responds as soon as it opens.
        let waitUntil = Date().addingTimeInterval(20)
        while !llm_bridge_metal_shaders_ready() && Date() < waitUntil {
            try? await Task.sleep(nanoseconds: 250_000_000)
        }
        // After an update a model is usually installed: load it now, within the
        // same limit, so the first question doesn't wait for it. (The chat
        // screen asks for it again; that's a no-op once it's loaded. On a
        // first install there's no model yet and this returns at once.)
        let preloaded = Flag()
        Task { @MainActor in
            if !AppEnvironment.isRunningTests { await HybridLLMService.shared.preloadSelectedModel() }
            preloaded.set()
        }
        while !preloaded.isSet && Date() < waitUntil {
            try? await Task.sleep(nanoseconds: 250_000_000)
        }
        
        // Step 4: Finalize (1 second)
        updateStatus(NSLocalizedString("> FINALIZING AI ENGINE...", comment: ""))
        updateProgress(0.95)
        try? await Task.sleep(nanoseconds: 1_000_000_000) // 1 second
        
        if isVersionUpdate {
            updateStatus(NSLocalizedString("> REBUILD COMPLETE", comment: ""))
        } else {
            updateStatus(NSLocalizedString("> SETUP COMPLETE", comment: ""))
        }
        updateProgress(1.0)
        try? await Task.sleep(nanoseconds: 500_000_000) // 0.5 seconds
        
        // Mark first run as complete (Metal still compiling in background)
        firstRunManager.markFirstRunComplete()
        updateComplete()
        
    }
    
    /// Determines if this is a version update (not a true first run)
    private func isVersionUpdate() -> Bool {
        // If we have a completion flag but version changed, it's an update
        let hasCompletedFirstRun = UserDefaults.standard.bool(forKey: "hasCompletedFirstRun")
        return hasCompletedFirstRun
    }
    
    /// Simulates progress updates during setup (19 seconds total)
    private func simulateProgressUpdates() async {
        let messages = [
            NSLocalizedString("> OPTIMIZING MATRIX OPERATIONS...", comment: ""),
            NSLocalizedString("> LOADING QUANTIZATION TABLES...", comment: ""),
            NSLocalizedString("> PREPARING MEMORY POOLS...", comment: ""),
            NSLocalizedString("> CACHING COMPILED SHADERS...", comment: ""),
            NSLocalizedString("> VALIDATING KERNEL FUNCTIONS...", comment: ""),
            NSLocalizedString("> COMPLETING OPTIMIZATION...", comment: ""),
            NSLocalizedString("> FINALIZING METAL KERNELS...", comment: ""),
            NSLocalizedString("> OPTIMIZING GPU MEMORY...", comment: ""),
            NSLocalizedString("> PREPARING INFERENCE ENGINE...", comment: "")
        ]
        
        // 19 seconds total with 38 steps = 0.5 seconds per step. Three seconds
        // longer than it was, so the app is ready to use the moment it opens.
        let totalSteps = 38
        let baseProgress = 0.2
        let progressIncrement = 0.7 / Double(totalSteps) // 0.7 progress over 38 steps (0.2 to 0.9)
        
        for step in 0..<totalSteps {
            // Update progress every 0.5 seconds for 19 seconds total
            try? await Task.sleep(nanoseconds: 500_000_000) // 0.5 seconds
            
            let currentProgress = baseProgress + (Double(step) * progressIncrement)
            updateProgress(currentProgress)
            
            // Update status message every 4 steps (every 2 seconds)
            if step % 4 == 0 && step / 4 < messages.count {
                updateStatus(messages[step / 4])
            }
        }
    }
    
    private func updateStatus(_ message: String) {
        DispatchQueue.main.async {
            self.statusMessages.append(message)
        }
    }
    
    private func updateProgress(_ value: Double) {
        DispatchQueue.main.async {
            self.progress = value
        }
    }
    
    private func updateComplete() {
        DispatchQueue.main.async {
            self.isComplete = true
        }
    }
}

/// Set once, read from any thread.
private final class Flag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    var isSet: Bool { lock.withLock { value } }
    func set() { lock.withLock { value = true } }
}
