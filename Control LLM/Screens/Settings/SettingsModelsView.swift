import AVFoundation
import SwiftUI

struct SettingsModelsView: View {
    @EnvironmentObject var colorManager: ColorManager
    @Environment(\.dismiss) private var dismiss
    @StateObject private var modelManager = ModelManager.shared
    @StateObject private var downloadService = ModelDownloadService.shared
    @State private var selectedModelsToDownload: Set<String> = []
    @State private var showingUnusedModelsSheet = false
    @State private var selectedUnusedModels: Set<String> = []
    
    var body: some View {
        NavigationView {
            VStack(spacing: 0) {
                // Header with grabber
                VStack(spacing: 0) {
                    RoundedRectangle(cornerRadius: 3)
                        .fill(ColorManager.shared.whiteTextColor)
                        .frame(width: 50, height: 6)
                        .padding(.top, 8)
                        .padding(.bottom, 12)
                        .contentShape(Rectangle())
                        .frame(width: UIDevice.current.userInterfaceIdiom == .pad ? 120 : 80, height: UIDevice.current.userInterfaceIdiom == .pad ? 50 : 40)

                    HStack {
                        HStack(spacing: 8) {
                            DotIconView(points: DotIcons.terminal, color: ColorManager.shared.greyTextColor, size: 18)
                            
                            Text(NSLocalizedString("MODELS", comment: ""))
                                .font(.custom("IBMPlexMono", size: 12))
                                .foregroundColor(ColorManager.shared.greyTextColor)
                        }
                        .padding(.leading, 20)
                        
                        Spacer()

                        Button(action: {
                            dismiss()
                        }) {
                            DotIconView(points: DotIcons.xmark, color: ColorManager.shared.whiteTextColor, size: 18)
                                .frame(width: 20, height: 20)
                                .contentShape(Rectangle())
                                .frame(width: 44, height: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(PlainButtonStyle())
                        .padding(.trailing, 20)
                    }
                    .padding(.bottom, 10)
                }
                .background(Color(hex: "#1D1D1D"))
                
                // Scrollable content
                ScrollView {
                    VStack(spacing: 8) {
                        // Add small top padding to align with other settings pages
                        Spacer()
                            .frame(height: 5)
                        
                        // INSTALLED section
                        VStack(alignment: .leading, spacing: 4) {
                            Text(NSLocalizedString("INSTALLED", comment: ""))
                                .font(.custom("IBMPlexMono", size: 12))
                                .foregroundColor(colorManager.greyTextColor)
                                .padding(.horizontal, 24)
                            
                            VStack(spacing: 0) {
                                if modelManager.availableModels.isEmpty {
                                    HStack {
                                        Text(NSLocalizedString("No Installed Models", comment: ""))
                                            .font(.custom("IBMPlexMono", size: 16))
                                            .foregroundColor(Color(hex: "#666666"))
                                        Spacer()
                                    }
                                    .padding(.horizontal, 4)
                                    .padding(.vertical, 16)
                                } else {
                                    ForEach(modelManager.availableModels, id: \.filename) { model in
                                        InstalledLLMModelView(
                                            model: model,
                                            isActive: modelManager.selectedModel?.filename == model.filename,
                                            onSelect: { modelManager.selectModel(model) },
                                            onDelete: {
                                                Task { try? await modelManager.deleteModel(model) }
                                            }
                                        )
                                    }
                                }
                            }
                            .padding(.horizontal, 20)
                        }
                        
                        Spacer().frame(height: 30)
                        
                        // Available Downloads section
                        VStack(alignment: .leading, spacing: 4) {
                            Text(NSLocalizedString("AVAILABLE DOWNLOADS", comment: ""))
                                .font(.custom("IBMPlexMono", size: 12))
                                .foregroundColor(colorManager.greyTextColor)
                                .padding(.horizontal, 24)
                            
                            VStack(spacing: 0) {
                                if availableDownloadModels.isEmpty {
                                    HStack {
                                        Text(NSLocalizedString("All Available Installed", comment: ""))
                                            .font(.custom("IBMPlexMono", size: 16))
                                            .foregroundColor(Color(hex: "#666666"))
                                        Spacer()
                                    }
                                    .padding(.horizontal, 4)
                                    .padding(.vertical, 16)
                                    Rectangle().fill(Color(hex: "#333333")).frame(height: 1)
                                } else {
                                    ForEach(availableDownloadModels, id: \.filename) { model in
                                        AvailableDownloadModelView(
                                            model: model,
                                            isDownloading: downloadService.isDownloading(model.filename),
                                            isQueued: downloadService.isQueued(model.filename),
                                            downloadProgress: downloadService.getDownloadProgress(model.filename),
                                            onDownload: {
                                                if downloadService.isDownloading(model.filename) || downloadService.isQueued(model.filename) {
                                                    downloadService.cancelDownload(model.filename)
                                                } else {
                                                    Task { try? await downloadService.downloadModel(model.filename) }
                                                }
                                            }
                                        )
                                    }
                                }
                            }
                            .padding(.horizontal, 20)
                        }
                        
                        Spacer().frame(height: 30)

                        SpokenVoiceSection()

                        Spacer().frame(height: 30)
                        
                        Button(action: { showingUnusedModelsSheet = true }) {
                            HStack(spacing: 8) {
                                DotIconView(points: DotIcons.list, color: colorManager.redColor, size: 18)
                                Text(NSLocalizedString("Manage Unused Models", comment: ""))
                                    .font(.custom("IBMPlexMono", size: 16))
                                    .foregroundColor(colorManager.redColor)
                            }
                        }
                        .padding(.bottom, 12)
                    }
                }
                .background(Color(hex: "#1D1D1D"))
            }
            .background(Color(hex: "#1D1D1D"))
        }
        .navigationViewStyle(.stack)
        .sheet(isPresented: $showingUnusedModelsSheet) {
            UnusedModelsSheet(
                availableModels: modelManager.availableModels,
                activeModel: modelManager.selectedModel?.filename ?? "",
                selectedModels: $selectedUnusedModels,
                onDelete: {
                    Task {
                        for filename in selectedUnusedModels {
                            if let model = modelManager.availableModels.first(where: { $0.filename == filename }) {
                                try? await modelManager.deleteModel(model)
                            }
                        }
                        selectedUnusedModels.removeAll()
                        showingUnusedModelsSheet = false
                    }
                }
            )
        }
    }
    
    private var availableDownloadModels: [LLMModelInfo] {
        downloadService.getAvailableDownloadModels()
    }
    
    private var unusedModelsCount: Int {
        modelManager.availableModels.count
    }
    
}



struct AvailableDownloadModelView: View {
    let model: LLMModelInfo
    let isDownloading: Bool
    let isQueued: Bool
    let downloadProgress: Double
    let onDownload: () -> Void
    @EnvironmentObject var colorManager: ColorManager
    
    // MARK: - Subtitle helper for available models
    private var availableModelSubtitle: String? {
        // Use the actual model description from ModelManager instead of hardcoded values
        return model.description
    }
    
    private var buttonIcon: [CGPoint] {
        if isDownloading {
            return DotIcons.downloading
        } else if isQueued {
            return DotIcons.queued
        } else {
            return DotIcons.download
        }
    }
    
    private var buttonColor: Color {
        if isDownloading {
            return colorManager.redColor
        } else if isQueued {
            return colorManager.greyTextColor
        } else {
            return Color(hex: "#BBBBBB")
        }
    }
    
    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 12) {
                    Text(model.displayName)
                        .font(.custom("IBMPlexMono", size: 16))
                        .foregroundColor(ColorManager.shared.whiteTextColor)
                        .multilineTextAlignment(.leading)
                        .lineLimit(2)
                    
                    // Subtitle for available models
                    if let subtitle = availableModelSubtitle {
                        Text(subtitle)
                            .font(.custom("IBMPlexMono", size: 12))
                            .foregroundColor(Color(hex: "#BBBBBB"))
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text(model.size)
                                .font(.custom("IBMPlexMono", size: 10))
                                .foregroundColor(colorManager.redColor)
                            
                            Text("•")
                                .font(.custom("IBMPlexMono", size: 10))
                                .foregroundColor(Color(hex: "#666666"))
                            
                            Text(model.provider)
                                .font(.custom("IBMPlexMono", size: 10))
                                .foregroundColor(Color(hex: "#BBBBBB"))
                        }
                        
                        // Queued indicator
                        if isQueued {
                            Text(NSLocalizedString("Queued", comment: ""))
                                .font(.custom("IBMPlexMono", size: 10))
                                .foregroundColor(ColorManager.shared.greyTextColor)
                        }
                    }
                }
                
                Spacer()
                
                // Download button
                Button(action: onDownload) {
                    DotIconView(points: buttonIcon, color: buttonColor, size: 18)
                }
                .buttonStyle(PlainButtonStyle())
            }
            .padding(.horizontal, 4)
            .padding(.vertical, 16)
            .frame(maxWidth: .infinity, alignment: .leading)
            
            // Download progress bar (only show when downloading)
            if isDownloading {
                GeometryReader { geometry in
                    VStack(spacing: 4) {
                        // Progress bar
                        ZStack(alignment: .leading) {
                            Rectangle()
                                .fill(Color(hex: "#333333"))
                                .frame(height: 2)
                            
                            Rectangle()
                                .fill(ColorManager.shared.whiteTextColor)
                                .frame(width: (geometry.size.width - 8) * CGFloat(downloadProgress), height: 2)
                        }
                        .frame(height: 2)
                        
                        // Progress text
                        Text(String(format: NSLocalizedString("Installing [%d%%]", comment: ""), Int(downloadProgress * 100)))
                            .font(.custom("IBMPlexMono", size: 10))
                            .foregroundColor(ColorManager.shared.greyTextColor)
                    }
                    .padding(.horizontal, 4)
                    .padding(.bottom, 12)
                    .frame(height: 40) // Fixed height for the progress bar section
                }
                .frame(height: 40) // Fixed height for the progress bar section
            }
            
            // Divider
            Rectangle()
                .fill(Color(hex: "#333333"))
                .frame(height: 1)
        }
    }
}

struct InstalledLLMModelView: View {
    let model: LLMModelInfo
    let isActive: Bool
    let onSelect: () -> Void
    let onDelete: () -> Void
    
    var body: some View {
        VStack(spacing: 0) {
            Button(action: onSelect) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 12) {
                        Text(model.displayName)
                            .font(.custom("IBMPlexMono", size: 16))
                            .foregroundColor(ColorManager.shared.whiteTextColor)
                            .multilineTextAlignment(.leading)
                            .lineLimit(2)
                        
                        // Subtext under model name
                        if let subtitle = modelSubtitle {
                            Text(subtitle)
                                .font(.custom("IBMPlexMono", size: 12))
                                .foregroundColor(ColorManager.shared.greyTextColor)
                                .multilineTextAlignment(.leading)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        
                        // "In Use" indicator for active model
                        if isActive {
                            // A small box, like the question's band in the chat.
                            Text(NSLocalizedString("In Use", comment: ""))
                                .font(.custom("IBMPlexMono", size: 12))
                                .foregroundColor(ColorManager.shared.whiteTextColor)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(DitherBand(color: ColorManager.shared.questionBandColor))
                                .padding(.top, 2)
                        }

                        // Voice capabilities text removed

                        HStack {
                            Text(model.size)
                                .font(.custom("IBMPlexMono", size: 10))
                                .foregroundColor(ColorManager.shared.redColor)
                            
                            Text("•")
                                .font(.custom("IBMPlexMono", size: 10))
                                .foregroundColor(Color(hex: "#666666"))
                            
                            Text(model.provider)
                                .font(.custom("IBMPlexMono", size: 10))
                                .foregroundColor(ColorManager.shared.greyTextColor)
                        }
                    }
                    
                    Spacer()
                    
                    // Active checkmark or empty circle
                    DotIconView(points: (isActive ? DotIcons.checkboxChecked : DotIcons.checkbox), color: ColorManager.shared.greyTextColor, size: 18)
                }
                .padding(.horizontal, 4)
                .padding(.vertical, 16)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxWidth: .infinity)
            
            // Horizontal line under the item
            Rectangle()
                .fill(Color(hex: "#333333"))
                .frame(height: 1)
        }
    }

    // MARK: - Subtitle helper
    private var modelSubtitle: String? {
        // Use the actual model description from ModelManager instead of hardcoded values
        return model.description
    }
}



 

struct UnusedModelsSheet: View {
    @Environment(\.dismiss) private var dismiss
    let availableModels: [LLMModelInfo]
    let activeModel: String
    @Binding var selectedModels: Set<String>
    let onDelete: () -> Void
    
    private var unusedModels: [LLMModelInfo] {
        availableModels
    }
    
    var body: some View {
        ZStack {
            // Background
            Color(hex: "#1D1D1D")
                .ignoresSafeArea()
            
            // Scrollable content
            ScrollView {
                VStack(spacing: 20) {
                    // Description
                    Text(unusedModels.isEmpty ? NSLocalizedString("No Unused Models", comment: "") : NSLocalizedString("Delete your unused models.", comment: ""))
                        .font(.custom("IBMPlexMono", size: 16))
                        .foregroundColor(unusedModels.isEmpty ? Color(hex: "#666666") : ColorManager.shared.greyTextColor)
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 20)
                        .padding(.top, 10)
                
                if unusedModels.isEmpty {
                    Spacer()
                } else {
                    // List of unused models
                                            ScrollView {
                            VStack(spacing: 0) {
                                ForEach(Array(unusedModels.enumerated()), id: \.element.filename) { index, model in
                                    UnusedLLMModelRowView(
                                        model: model,
                                        isSelected: selectedModels.contains(model.filename),
                                        isLastItem: index == unusedModels.count - 1,
                                        isActive: model.filename == activeModel,
                                        onToggle: {
                                            if selectedModels.contains(model.filename) {
                                                selectedModels.remove(model.filename)
                                            } else {
                                                selectedModels.insert(model.filename)
                                            }
                                        }
                                    )
                                }
                            }
                            .padding(.horizontal, 20)
                        }
                    
                    // Buttons
                    VStack(spacing: 12) {
                        Button(action: {
                            FeedbackService.shared.playHaptic(.light)
                            onDelete()
                            dismiss()
                        }) {
                            Text(selectedModels.count == 1 ? NSLocalizedString("Delete Model", comment: "") : NSLocalizedString("Delete Models", comment: ""))
                                .font(.custom("IBMPlexMono", size: 16))
                                .foregroundColor(ColorManager.shared.redColor)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 16)
                                .background(Color(hex: "#2A2A2A"))
                                .cornerRadius(4)
                        }
                        .buttonStyle(PlainButtonStyle())
                        .disabled(selectedModels.isEmpty)
                        
                        Button(action: {
                            dismiss()
                        }) {
                            Text(NSLocalizedString("Cancel", comment: ""))
                                .font(.custom("IBMPlexMono", size: 16))
                                .foregroundColor(ColorManager.shared.greyTextColor)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 16)
                                .background(Color(hex: "#2A2A2A"))
                                .cornerRadius(4)
                        }
                        .buttonStyle(PlainButtonStyle())
                    }
                    .padding(.horizontal, 20)
                    .padding(.bottom, 40)
                }
            }
        }
            .padding(.bottom, 12)
            .safeAreaInset(edge: .top) {
                // Header
                VStack(spacing: 0) {
                    // Enhanced grab bar with larger invisible touch area
                    RoundedRectangle(cornerRadius: 3)
                        .fill(ColorManager.shared.whiteTextColor)
                        .frame(width: 50, height: 6)
                        .padding(.top, 8)
                        .padding(.bottom, 12)
                        .contentShape(Rectangle())
                        .frame(width: UIDevice.current.userInterfaceIdiom == .pad ? 120 : 80, height: UIDevice.current.userInterfaceIdiom == .pad ? 50 : 40)
                    
                    // Header
                    HStack {
                        HStack(spacing: 8) {
                            DotIconView(points: DotIcons.list, color: ColorManager.shared.redColor, size: 18)
                            
                            Text(NSLocalizedString("UNUSED MODELS", comment: ""))
                                .font(.custom("IBMPlexMono", size: 12))
                                .foregroundColor(ColorManager.shared.redColor)
                        }
                        .padding(.leading, 20)
                        
                        Spacer()

                        Button(action: {
                            dismiss()
                        }) {
                            DotIconView(points: DotIcons.xmark, color: ColorManager.shared.whiteTextColor, size: 18)
                                .frame(width: 20, height: 20)
                                .contentShape(Rectangle())
                                .frame(width: 44, height: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(PlainButtonStyle())
                        .padding(.trailing, 20)
                    }
                    .padding(.bottom, 10)
                }
                .background(
                    Color(hex: "#1D1D1D")
                )
            }
        }
    }
}

struct UnusedLLMModelRowView: View {
    let model: LLMModelInfo
    let isSelected: Bool
    let isLastItem: Bool
    let isActive: Bool
    let onToggle: () -> Void
    
    var body: some View {
        VStack(spacing: 0) {
            Button(action: onToggle) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(model.displayName)
                            .font(.custom("IBMPlexMono", size: 16))
                            .foregroundColor(ColorManager.shared.whiteTextColor)
                            .multilineTextAlignment(.leading)
                            .lineLimit(2)
                        
                        // "In Use" indicator for active model
                        if isActive {
                            // A small box, like the question's band in the chat.
                            Text(NSLocalizedString("In Use", comment: ""))
                                .font(.custom("IBMPlexMono", size: 12))
                                .foregroundColor(ColorManager.shared.whiteTextColor)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(DitherBand(color: ColorManager.shared.questionBandColor))
                                .padding(.top, 2)
                        }
                    }
                    
                    Spacer()
                    
                    // Selection indicator
                    DotIconView(points: (isSelected ? DotIcons.checkboxChecked : DotIcons.checkbox), color: ColorManager.shared.whiteTextColor, size: 18)
                }
                .padding(.horizontal, 4)
                .padding(.vertical, 12)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxWidth: .infinity)
            
            // Horizontal line under the item (only if not the last item)
            if !isLastItem {
                Rectangle()
                    .fill(Color(hex: "#333333"))
                    .frame(height: 1)
            }
        }
    }
}

/// The voice answers are read aloud in. Apple's natural-sounding voices
/// (Enhanced, Premium) can only be downloaded in iPhone Settings, not by an
/// app, so this shows the one in use and where to get a better one; it's
/// used automatically once installed.
private struct SpokenVoiceSection: View {
    @EnvironmentObject var colorManager: ColorManager
    @Environment(\.scenePhase) private var scenePhase
    @State private var voice = SpeechSpeaker.bestVoice()

    private var qualityLabel: String {
        switch voice?.quality {
        case .premium: return NSLocalizedString("Premium", comment: "")
        case .enhanced: return NSLocalizedString("Enhanced", comment: "")
        default: return NSLocalizedString("Default", comment: "")
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(NSLocalizedString("VOICE", comment: ""))
                .font(.custom("IBMPlexMono", size: 12))
                .foregroundColor(colorManager.greyTextColor)
                .padding(.horizontal, 24)

            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(voice?.name ?? "—")
                        .font(.custom("IBMPlexMono", size: 16))
                        .foregroundColor(colorManager.whiteTextColor)
                    Spacer()
                    Text(qualityLabel)
                        .font(.custom("IBMPlexMono", size: 12))
                        .foregroundColor(colorManager.greyTextColor)
                }
                Text(voice.map { $0.quality == .default } ?? true
                     ? NSLocalizedString("For a more natural voice when the app talks back, download an Enhanced or Premium voice in Settings > Accessibility > Spoken Content > Voices. The app uses it automatically.", comment: "")
                     : NSLocalizedString("Your best installed voice is used automatically. More voices are in Settings > Accessibility > Spoken Content > Voices.", comment: ""))
                    .font(.custom("IBMPlexMono", size: 12))
                    .foregroundColor(colorManager.greyTextColor)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 4)
            .padding(.vertical, 12)
            .padding(.horizontal, 20)
        }
        .onChange(of: scenePhase) { _, phase in
            // Back from Settings with a new voice installed.
            if phase == .active { voice = SpeechSpeaker.bestVoice() }
        }
    }
}
