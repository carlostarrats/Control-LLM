//
//  Control_LLMApp.swift
//  Control LLM
//
//  Created by Carlos Tarrats on 7/25/25.
//

import SwiftUI
import os.log
import AppIntents

// MARK: - Console Flooding Prevention
#if DEBUG
private func disableConsoleFlooding() {
    // Disable SwiftUI's excessive logging that causes console flooding
    UserDefaults.standard.set(false, forKey: "_UIConstraintBasedLayoutLogUnsatisfiable")
    setenv("OS_ACTIVITY_MODE", "disable", 1)
    setenv("SWIFTUI_DEBUG", "0", 1)
    setenv("SWIFTUI_ENABLE_LOGGING", "0", 1)
    
    // Reduce Metal/GPU logging
    setenv("METAL_DEVICE_WRAPPER_TYPE", "1", 1)
    setenv("GGML_METAL_DEBUG", "0", 1)
    
    // Disable Core Data and other verbose logging
    setenv("SQLITE_ENABLE_LOGGING", "0", 1)
    
}
#else
private func disableConsoleFlooding() {
    // In production, only disable the most critical logging
    UserDefaults.standard.set(false, forKey: "_UIConstraintBasedLayoutLogUnsatisfiable")
}
#endif

@main
struct Control_LLMApp: App {
    @State private var isAppReady = false
    @Environment(\.scenePhase) private var scenePhase
    @State private var wasInBackground = false

    init() {
        
        // FIRST: Stop console flooding immediately
        disableConsoleFlooding()
        
        
        // Register custom fonts (minimal, fast operation)
        registerCustomFonts()

        // Text saved by the "System Prompt" shortcut in version 1.x, which is gone.
        for key in UserDefaults.standard.dictionaryRepresentation().keys where key.hasPrefix("SystemPrompt_") {
            UserDefaults.standard.removeObject(forKey: key)
        }
        
        
        // Defer ALL heavy initialization to background - show UI immediately
        Task.detached(priority: .background) {
            await Self.initializeAllServices()
        }
        
    }
    
    var body: some Scene {
        let isFirstRun = FirstRunManager.shared.isFirstRun
        
        return WindowGroup {
            BackgroundSecurityView {
                if isFirstRun {
                    FirstRunSetupView()
                        .environmentObject(ColorManager.shared)
                } else {
                    // Straight to the chat; the disclaimer first if it was
                    // never accepted.
                    FirstOpenFlow()
                }
            }
            .requestsAgeRangeOnOpen()
        }
        .onChange(of: scenePhase) { oldPhase, newPhase in
            // Only a real move to the background frees the model. `.inactive` also
            // fires for Control Center, notification banners, the app switcher and
            // Face ID; unloading then killed answers in progress for no reason.
            if newPhase == .background {
                wasInBackground = true
                Task {
                    await HybridLLMService.shared.handleEnteredBackground()
                }
            } else if newPhase == .active, wasInBackground {
                // iOS returns through .inactive, so remember the trip to the background.
                // Timers don't run while the app is away; check the 24-hour wipe now.
                wasInBackground = false
                DataCleanupManager.shared.checkAndPerformCleanup()
            }
        }
    }
    
    private func registerCustomFonts() {
        let fontNames = ["IBMPlexMono-Regular", "IBMPlexMono-Medium", "IBMPlexMono-Bold"]
        
        for fontName in fontNames {
            if let fontURL = Bundle.main.url(forResource: fontName, withExtension: "otf") {
                var error: Unmanaged<CFError>?
                let success = CTFontManagerRegisterFontsForURL(fontURL as CFURL, .process, &error)
                if !success {
                    print("Failed to load font: \(fontName)")
                    if let error = error {
                        print("Error: \(error)")
                    }
                } else {
                    print("Successfully loaded font: \(fontName)")
                }
            } else {
                print("Font file not found: \(fontName).otf")
            }
        }
    }
    
    // MARK: - Performance Optimizations
    
    /// Initialize all services in background - UI shows immediately
    private static func initializeAllServices() async {
        
        // CRITICAL DEBUG: Log app startup state for comparison
        NSLog("Control_LLMApp: 🚀 APP STARTUP - initializeAllServices() called")
        NSLog("Control_LLMApp: App state at startup:")
        NSLog("Control_LLMApp: - First run: \(FirstRunManager.shared.isFirstRun)")
        NSLog("Control_LLMApp: - App lifecycle state: \(UIApplication.shared.applicationState.rawValue)")
        NSLog("Control_LLMApp: - Background time remaining: \(UIApplication.shared.backgroundTimeRemaining)")
        
        // Initialize ModelManager
        DispatchQueue.main.async {
            let _ = ModelManager.shared
        }
        
        // Initialize security components
        Self.initializeSecurityComponents()
        
        // Initialize Shortcuts integration if available
        if #available(iOS 16.0, *) {
            Self.initializeShortcutsIntegration()
        }
        
    }
    
    private static func initializeSecurityComponents() {
        
        // Initialize Metal memory manager
        let _ = MetalMemoryManager.shared
        
        // Initialize background security manager
        let _ = BackgroundSecurityManager.shared
        
        // Initialize data cleanup manager
        let _ = DataCleanupManager.shared
        ModelDownloadService.removeLeftoverDownloads()
        
    }
    
    @available(iOS 16.0, *)
    private static func initializeShortcutsIntegration() {
        
        // Initialize the Shortcuts service
        let _ = ShortcutsService.shared
        
        // Initialize the Shortcuts integration helper
        let _ = ShortcutsIntegrationHelper.shared
        
        // App Intents automatically handle authorization and integration
        // No need to manually request Siri authorization with App Intents
        
    }
}
