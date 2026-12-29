import Combine
import os
import SwiftUI

struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    
    // Sheet state variables
    @State private var showingModels = false
    @State private var showingAppearance = false
    @State private var showingAppIcons = false
    @State private var showingFAQ = false
    // Voice functionality removed


    @State private var showingCredits = false
    
    var body: some View {
        ZStack {
            // Background gradient
            LinearGradient(
                colors: [
                    Color(hex: "#1D1D1D"),  // Lighter color at top
                    Color(hex: "#141414")   // Darker color at bottom
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea()
            
            VStack {
                // Grab bar: Settings is the only sheet that drags down to close
                RoundedRectangle(cornerRadius: 3)
                    .fill(ColorManager.shared.whiteTextColor)
                    .frame(width: 50, height: 6)
                    .padding(.top, 8)
                    .padding(.bottom, 26)
                    // A page opened on top leaves this strip visible; one bar at a time.
                    .opacity(showingModels || showingAppearance || showingAppIcons || showingFAQ || showingCredits ? 0 : 1)
                    .accessibilityHidden(true)
                
                // Scrollable content
                ScrollView {
                    VStack(spacing: 8) { // Reduced to 8 to move content up
                        // Settings list
                        VStack(spacing: 0) {
                            ForEach(settingsItems, id: \.title) { item in
                                SettingsItemView(item: item)
                            }
                        }
                        .padding(.top, 0) // Removed negative padding
                        .padding(.horizontal, 20)
                        
                        // System Information Section
                        SystemInfoView()
                            .padding(.horizontal, 20)
                            .padding(.top, 40)
                            .padding(.bottom, 60)
                    }
                }
                

                
                // Privacy notice text removed
            }
            // Removed header overlay (grabber, title, close button)
        }
        .sheet(isPresented: $showingModels) {
            SettingsModelsView()
                .settingsPage()
        }
        .sheet(isPresented: $showingAppearance) {
            AppearanceView()
                .settingsPage()
        }
        .sheet(isPresented: $showingAppIcons) {
            AppIconsView()
                .settingsPage()
        }
        .sheet(isPresented: $showingFAQ) {
            FAQView()
                .settingsPage()
        }
        // Voice settings sheet removed

        .sheet(isPresented: $showingCredits) {
            CreditsView()
                .settingsPage()
        }
    }
    
    private var settingsItems: [SettingsItem] {
        [
            SettingsItem(title: NSLocalizedString("Models", comment: ""), icon: DotIcons.terminal, action: { showingModels = true }),
            // Agents removed
            SettingsItem(title: NSLocalizedString("Appearance", comment: ""), icon: DotIcons.eye, action: { showingAppearance = true }),
            SettingsItem(title: NSLocalizedString("App Icons", comment: ""), icon: DotIcons.appIcon, action: { showingAppIcons = true }),
            SettingsItem(title: NSLocalizedString("FAQ", comment: ""), icon: DotIcons.questionCircle, action: { showingFAQ = true }),
            SettingsItem(title: NSLocalizedString("Credits", comment: ""), icon: DotIcons.page, action: { showingCredits = true }),
            SettingsItem(title: NSLocalizedString("Report an Answer", comment: ""), icon: DotIcons.flag, action: { ReportPage.open() })
        ]
    }
}

struct SettingsItem: Identifiable {
    let id = UUID()
    let title: String
    let icon: [CGPoint]
    let action: () -> Void
}

struct SettingsItemView: View {
	let item: SettingsItem

	
	var body: some View {
		VStack(spacing: 0) {
			Button(action: item.action) {
				HStack {
					DotIconView(points: item.icon, color: ColorManager.shared.whiteTextColor, size: 18)
						.frame(width: 20)
					
					Text(NSLocalizedString(item.title, comment: ""))
						.font(.custom("IBMPlexMono", size: 16))
						                .foregroundColor(ColorManager.shared.whiteTextColor)
						.multilineTextAlignment(.leading)
					
					Spacer()
					
					DotIconView(points: DotIcons.chevronRight, color: ColorManager.shared.whiteTextColor, size: 18)
				}
				.padding(.horizontal, 4)
				.padding(.vertical, 12)
				.frame(maxWidth: .infinity, alignment: .leading)
			}
			.frame(maxWidth: .infinity)
			
			// Horizontal line under each item
			Rectangle()
				.fill(Color(hex: "#333333"))
				.frame(height: 1)
		}
		.frame(maxWidth: .infinity)
	}
}

struct ToastView: View {
    let message: String
    
    var body: some View {
        VStack {
            Spacer()
            
            VStack(spacing: 12) {
                // Checkmark icon
                DotIconView(points: DotIcons.checkmark, color: Color(hex: "#1D1D1D"), size: 24)
                
                // Message text
                Text(message)
                    .font(.custom("IBMPlexMono", size: 16))
                    .fontWeight(.medium)
                    .foregroundColor(Color(hex: "#1D1D1D"))
                    .multilineTextAlignment(.center)
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 20)
            .background(
                ColorManager.shared.redColor
                    .opacity(0.9)
            )
            .cornerRadius(4)
            .padding(.horizontal, 40)
            .padding(.bottom, 100)
        }
        .transition(.asymmetric(
            insertion: AnyTransition.offset(y: 20).combined(with: .opacity),
            removal: AnyTransition.offset(y: 20).combined(with: .opacity)
        ))
        .animation(.easeInOut(duration: 0.5), value: true)
    }
}

struct SystemInfoView: View {
    private let ticker = Timer.publish(every: 5, on: .main, in: .common).autoconnect()
    @ObservedObject private var engine = HybridLLMService.shared
    @State private var modelManager = ModelManager.shared
    
    var body: some View {
        VStack(spacing: 16) {
            // Active Model Section
            if let selectedModel = modelManager.selectedModel {
                HStack(alignment: .center) {
                    Text(NSLocalizedString("Selected Model", comment: ""))
                        .font(.custom("IBMPlexMono", size: 14))
                        .foregroundColor(Color(hex: "#555555"))
                        .fixedSize()
                    
                    Spacer()
                    
                    Text(selectedModel.statusDisplayName)
                        .font(.custom("IBMPlexMono", size: 14))
                        .foregroundColor(Color(hex: "#555555"))
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .fixedSize()
                }
                .background(Color(hex: "#1c1c1c").opacity(0.9))
                .cornerRadius(4)
            }
            
            // System Status Section
            HStack {
                Text(NSLocalizedString("System Status", comment: ""))
                    .font(.custom("IBMPlexMono", size: 14))
                    .foregroundColor(Color(hex: "#555555"))
                
                Spacer()
                
                HStack(spacing: 8) {
                    Circle()
                        .fill(statusColor)
                        .frame(width: 8, height: 8)
                    
                    Text(statusText)
                        .font(.custom("IBMPlexMono", size: 14))
                        .foregroundColor(Color(hex: "#555555"))
                }
            }
            .background(Color(hex: "#1b1b1b").opacity(0.9))
            .cornerRadius(4)
                
            // Response Latency Section
            HStack {
                Text(NSLocalizedString("Response Latency", comment: ""))
                    .font(.custom("IBMPlexMono", size: 14))
                    .foregroundColor(Color(hex: "#555555"))
                
                Spacer()
                
                Text(responseLatency)
                    .font(.custom("IBMPlexMono", size: 14))
                    .foregroundColor(Color(hex: "#555555"))
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .fixedSize()
            }
            .background(Color(hex: "#1b1b1b").opacity(0.9))
            .cornerRadius(4)
                
            // Memory Pressure Section
            HStack {
                Text(NSLocalizedString("Memory Pressure", comment: ""))
                    .font(.custom("IBMPlexMono", size: 14))
                    .foregroundColor(Color(hex: "#555555"))
                
                Spacer()
                
                Text(memoryPressureText)
                    .font(.custom("IBMPlexMono", size: 14))
                    .foregroundColor(Color(hex: "#555555"))
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .fixedSize()
            }
            .background(Color(hex: "#1a1a1a").opacity(0.9))
            .cornerRadius(4)
                
            // Thermal State Section
            HStack {
                Text(NSLocalizedString("Thermal State", comment: ""))
                    .font(.custom("IBMPlexMono", size: 14))
                    .foregroundColor(Color(hex: "#555555"))
                
                Spacer()
                
                Text(thermalStateText)
                    .font(.custom("IBMPlexMono", size: 14))
                    .foregroundColor(Color(hex: "#555555"))
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .fixedSize()
            }
            .background(Color(hex: "#1a1a1a").opacity(0.9))
            .cornerRadius(4)
                
            // Version Section
            HStack {
                Text(NSLocalizedString("Version", comment: ""))
                    .font(.custom("IBMPlexMono", size: 14))
                    .foregroundColor(Color(hex: "#555555"))
                
                Spacer()
                
                Text(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")
                    .font(.custom("IBMPlexMono", size: 14))
                    .foregroundColor(Color(hex: "#555555"))
            }
            .background(Color(hex: "#1a1a1a").opacity(0.9))
            .cornerRadius(4)
        }
        .onAppear { updateResourceInfo() }
        // Refreshes every 5 seconds while Settings is open; stops when it closes.
        .onReceive(ticker) { _ in
            updateResourceInfo()
        }
    }
    
    private var isProcessing: Bool { engine.generationState != .idle }

    private var statusText: String {
        if case .loading = engine.modelState {
            return NSLocalizedString("Loading model", comment: "System status while a model loads")
        } else if isProcessing {
            return NSLocalizedString("Processing", comment: "System status when processing")
        } else if engine.isModelLoaded {
            return NSLocalizedString("Operational", comment: "System status when model is loaded")
        } else {
            return NSLocalizedString("Standby", comment: "System status when model is not loaded")
        }
    }
    
    private var statusColor: Color {
        if isProcessing || engine.isModelLoaded || engine.modelState != .unloaded {
            return ColorManager.shared.whiteTextColor
        } else {
            return ColorManager.shared.greyTextColor // Grey for disconnected
        }
    }
    
    @State private var responseLatency: String = NSLocalizedString("Calculating...", comment: "Status while calculating response latency")
    @State private var memoryPressureText: String = NSLocalizedString("Calculating...", comment: "Status while calculating memory pressure")
    @State private var thermalStateText: String = NSLocalizedString("Calculating...", comment: "Status while calculating thermal state")
    
    private func updateResourceInfo() {
        // Response Latency - average answer time recorded by HybridLLMService
        if engine.averageResponseDuration > 0 {
            responseLatency = String(format: NSLocalizedString("%.1f s to first word", comment: "Average time until an answer starts"), engine.averageResponseDuration)
        } else {
            responseLatency = NSLocalizedString("No data yet", comment: "Response latency when no data available")
        }
        
        // Memory Pressure: how much more memory iOS will let this app use
        // before closing it (a loaded model takes 1-3 GB of it).
        let available = os_proc_available_memory()
        let availableMemoryGB = Double(available) / (1024 * 1024 * 1024)
        if available == 0 {
            // No reading (the simulator reports 0).
            memoryPressureText = NSLocalizedString("Unknown", comment: "Thermal state - unknown")
        } else if availableMemoryGB > 1.5 {
            memoryPressureText = NSLocalizedString("Low", comment: "Memory pressure level - low")
        } else if availableMemoryGB > 0.75 {
            memoryPressureText = NSLocalizedString("Moderate", comment: "Memory pressure level - moderate")
        } else if availableMemoryGB > 0.3 {
            memoryPressureText = NSLocalizedString("High", comment: "Memory pressure level - high")
        } else {
            memoryPressureText = NSLocalizedString("Critical", comment: "Memory pressure level - critical")
        }
        
        // Thermal State
        let thermalState = ProcessInfo.processInfo.thermalState
        switch thermalState {
        case .nominal:
            thermalStateText = NSLocalizedString("Normal", comment: "Thermal state - normal")
        case .fair:
            thermalStateText = NSLocalizedString("Medium", comment: "Thermal state - medium")
        case .serious:
            thermalStateText = NSLocalizedString("High", comment: "Thermal state - high")
        case .critical:
            thermalStateText = NSLocalizedString("Critical", comment: "Thermal state - critical")
        @unknown default:
            thermalStateText = NSLocalizedString("Unknown", comment: "Thermal state - unknown")
        }
    }
} 