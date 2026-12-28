import SwiftUI

// MARK: - Color Management System
//
// Two colors can be changed:
//   question & icons - your question, every icon, the text you type, and all
//                      text in Settings (secondary text uses it at lower
//                      opacity; the question's band is a muted tint of it)
//   answer           - the answer text and errors
// Red (sizes, downloading, delete) and Apply's green stay fixed. The
// UserDefaults keys are the ones the old white-text and red sliders used, so
// saved choices carry over.
class AppearanceManager: ObservableObject {
    static let shared = AppearanceManager()

    @Published var visualizerHue: Double = 0.0 // 0-360 degrees
    @Published var visualizerSaturation: Double = 1.0 // 0-1
    @Published var visualizerBrightness: Double = 1.0 // 0-1

    @Published var questionHue: Double = 0.0
    @Published var answerHue: Double = 0.0

    // Last applied values, restored when the editor is closed without applying
    var lastCommittedQuestionHue: Double = 0.0
    var lastCommittedAnswerHue: Double = 0.0

    private let visualizerHueKey = "AppearanceManager.visualizerHue"
    private let visualizerSaturationKey = "AppearanceManager.visualizerSaturation"
    private let visualizerBrightnessKey = "AppearanceManager.visualizerBrightness"
    private let questionHueKey = "AppearanceManager.whiteTextColorHue"
    private let answerHueKey = "AppearanceManager.redColorHue"
    // Keys of sliders that no longer exist; cleared on reset.
    private let retiredKeys = ["AppearanceManager.orangeColorHue", "AppearanceManager.greenColorHue",
                               "AppearanceManager.purpleColorHue",
                               "AppearanceManager.greyTextColorHue"]

    static var defaultVisualizerColor: Color { Color(hex: "#E4DAE5") }
    static let defaultQuestionColor = Color(hex: "#EEEEEE")
    static let defaultQuestionBandColor = Color(hex: "#BBBBBB")
    static let defaultAnswerColor = Color(hex: "#FF6B6B")

    // Fixed colors used by the settings screens: white for text and controls,
    // grey for labels and secondary text, red for sizes, downloading and delete.
    static let defaultRedColor = Color(hex: "#FF6B6B")
    /// Apply Changes, so it reads apart from Restore Defaults.
    static let applyColor = Color(hex: "#7ED99A")

    private init() {
        let defaults = UserDefaults.standard
        visualizerHue = defaults.object(forKey: visualizerHueKey) as? Double ?? 300.0
        visualizerSaturation = defaults.object(forKey: visualizerSaturationKey) as? Double ?? 0.06
        visualizerBrightness = defaults.object(forKey: visualizerBrightnessKey) as? Double ?? 0.90

        questionHue = defaults.object(forKey: questionHueKey) as? Double ?? 0
        answerHue = defaults.object(forKey: answerHueKey) as? Double ?? (Self.defaultAnswerColor.hsb.hue * 360)

        lastCommittedQuestionHue = questionHue
        lastCommittedAnswerHue = answerHue
    }

    static var defaultAnswerHue: Double { defaultAnswerColor.hsb.hue * 360 }

    func restoreDefaults() {
        visualizerHue = 300.0
        visualizerSaturation = 0.06
        visualizerBrightness = 0.90

        questionHue = 0
        answerHue = Self.defaultAnswerHue
        commitCurrentState()

        let defaults = UserDefaults.standard
        for key in [visualizerHueKey, visualizerSaturationKey, visualizerBrightnessKey,
                    questionHueKey, answerHueKey] + retiredKeys {
            defaults.removeObject(forKey: key)
        }
    }

    func commitCurrentState() {
        lastCommittedQuestionHue = questionHue
        lastCommittedAnswerHue = answerHue

        let defaults = UserDefaults.standard
        defaults.set(visualizerHue, forKey: visualizerHueKey)
        defaults.set(visualizerSaturation, forKey: visualizerSaturationKey)
        defaults.set(visualizerBrightness, forKey: visualizerBrightnessKey)
        defaults.set(questionHue, forKey: questionHueKey)
        defaults.set(answerHue, forKey: answerHueKey)
    }

    func restoreToLastCommitted() {
        questionHue = lastCommittedQuestionHue
        answerHue = lastCommittedAnswerHue
    }

    var currentVisualizerColor: Color {
        if abs(visualizerHue - 300.0) < 1 &&
           abs(visualizerSaturation - 0.06) < 0.01 &&
           abs(visualizerBrightness - 0.90) < 0.01 {
            return Self.defaultVisualizerColor
        } else {
            return Color(hue: visualizerHue / 360, saturation: visualizerSaturation, brightness: visualizerBrightness)
        }
    }

    var currentVisualizerInactiveColor: Color {
        currentVisualizerColor.opacity(0.4)
    }

    /// Hue 0 gives the exact default; other hues give a light tint that stays readable.
    var currentQuestionColor: Color {
        abs(questionHue) < 1 ? Self.defaultQuestionColor
            : Color(hue: questionHue / 360, saturation: 0.15, brightness: 0.95)
    }

    /// The question's band follows the question color: the default grey at
    /// hue 0, a muted tint of the same hue otherwise.
    var currentQuestionBandColor: Color {
        abs(questionHue) < 1 ? Self.defaultQuestionBandColor
            : Color(hue: questionHue / 360, saturation: 0.25, brightness: 0.75)
    }

    /// At its default hue this is exactly the app's red (#FF6B6B), the same red
    /// Settings uses for sizes and delete, so there's only one red by default.
    var currentAnswerColor: Color {
        abs(answerHue - Self.defaultAnswerHue) < 1 ? Self.defaultAnswerColor
            : Color(hue: answerHue / 360, saturation: 0.62, brightness: 0.96)
    }
}

// MARK: - Color Manager for App-wide Access
class ColorManager: ObservableObject {
    static let shared = ColorManager()
    private let appearanceManager = AppearanceManager.shared

    // Chat colors (change only when the user taps Apply)
    @Published private(set) var questionColor: Color = AppearanceManager.defaultQuestionColor
    @Published private(set) var questionBandColor: Color = AppearanceManager.defaultQuestionBandColor
    @Published private(set) var answerColor: Color = AppearanceManager.defaultAnswerColor

    /// Placeholder, "thinking…" and the copy icon.
    var mutedColor: Color { questionColor.opacity(0.55) }

    // Settings text follows the question color everywhere; red stays fixed.
    let redColor = AppearanceManager.defaultRedColor
    let applyColor = AppearanceManager.applyColor
    var whiteTextColor: Color { questionColor }
    var greyTextColor: Color { questionColor.opacity(0.75) }

    private init() { refreshColors() }

    // Apply current editor values
    func refreshColors() {
        questionColor = appearanceManager.currentQuestionColor
        questionBandColor = appearanceManager.currentQuestionBandColor
        answerColor = appearanceManager.currentAnswerColor
    }
}

// (Removed SimpleColorPicker - Control Unit Color editor is no longer used)

struct CustomSlider: View {
    @Binding var value: Double
    let range: ClosedRange<Double>
    let accentColor: Color
    @State private var isPressed = false
    
    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                // Track
                Rectangle()
                    .fill(Color(hex: "#444444"))
                    .frame(height: 2)
                
                // Filled track
                Rectangle()
                    .fill(accentColor)
                    .frame(width: CGFloat((value - range.lowerBound) / (range.upperBound - range.lowerBound)) * 350, height: 2)
                
                // Vertical line grabber - fixed center position
                Rectangle()
                    .fill(ColorManager.shared.whiteTextColor)
                    .frame(width: isPressed ? 4 : 2, height: isPressed ? 24 : 20)
                    .position(x: CGFloat((value - range.lowerBound) / (range.upperBound - range.lowerBound)) * 350, y: 15)
                    .animation(.easeInOut(duration: 0.2), value: isPressed)
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { gesture in
                        isPressed = true
                        let newValue = range.lowerBound + (range.upperBound - range.lowerBound) * Double(gesture.location.x / 350)
                        value = max(range.lowerBound, min(range.upperBound, newValue))
                    }
                    .onEnded { _ in
                        isPressed = false
                    }
            )
        }
        .frame(height: 30)
    }
}

// MARK: - Hue Slider
struct HueSlider: View {
    let title: String
    @Binding var hue: Double
    let currentColor: Color
    
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(title)
                    .font(.custom("IBMPlexMono", size: 14))
                    .foregroundColor(currentColor)

                Spacer()

                Text(currentColor.hexString)
                    .font(.custom("IBMPlexMono", size: 12))
                    .foregroundColor(ColorManager.shared.greyTextColor)
                
                // Color preview
                RoundedRectangle(cornerRadius: 4)
                    .fill(currentColor)
                    .frame(width: 20, height: 20)
                    .overlay(
                        RoundedRectangle(cornerRadius: 4)
                            .stroke(Color(hex: "#333333"), lineWidth: 1)
                    )
            }
            
            // Hue slider
            CustomSlider(value: $hue, range: 0...360, accentColor: currentColor)
        }
    }
}

// (Removed VisualizerTestSheet - preview sheet no longer used)

// MARK: - Main Appearance View
struct AppearanceView: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var appearanceManager = AppearanceManager.shared
    @State private var hasChanges = false
    @State private var hasVisualizerChanges = false
    @State private var hasMainColorsChanges = false
    @State private var suppressChangeTracking = false
    // Removed visualizer preview/testing UI
    @StateObject private var visualizerState = VisualizerStateManager.shared
    @StateObject private var colorManager = ColorManager.shared
    
    // Computed property for descriptive text based on selected visualizer
    private var descriptiveText: String {
        switch visualizerState.selectedVisualizerType {
        case .liquid:
            return NSLocalizedString("Too intelligent for its own good, and far too intelligent for yours.", comment: "")
        case .particle:
            return NSLocalizedString("Learned not to play the game...but it's always ready to change the rules.", comment: "")
        case .flowing:
            return NSLocalizedString("Forged in the void, ready to follow you into the unknown.", comment: "")
        }
    }
    
    // Whether the applied colors are the defaults
    private var isAtDefaults: Bool {
        abs(appearanceManager.lastCommittedQuestionHue) < 1 &&
        abs(appearanceManager.lastCommittedAnswerHue - AppearanceManager.defaultAnswerHue) < 1
    }

    /// Changed means different from what's applied, not "a slider moved":
    /// moving a slider back, or a late restore, leaves Apply off.
    private func updateChangeFlags() {
        let changed = abs(appearanceManager.questionHue - appearanceManager.lastCommittedQuestionHue) > 0.0001
            || abs(appearanceManager.answerHue - appearanceManager.lastCommittedAnswerHue) > 0.0001
        hasMainColorsChanges = changed
        hasChanges = changed
    }

    var body: some View {
        NavigationView {
            VStack(spacing: 0) {
                // Header with grabber
                VStack(spacing: 0) {
                    // Enhanced grab bar with larger invisible touch area
                    RoundedRectangle(cornerRadius: 3)
                        .fill(ColorManager.shared.whiteTextColor)
                        .frame(width: 50, height: 6)
                        .padding(.top, 8)
                        .padding(.bottom, 8)
                        .contentShape(Rectangle())
                        .frame(width: UIDevice.current.userInterfaceIdiom == .pad ? 120 : 80, height: UIDevice.current.userInterfaceIdiom == .pad ? 50 : 40)
                    
                    // Header
                    HStack {
                        HStack(spacing: 8) {
                            DotIconView(points: DotIcons.eye, color: ColorManager.shared.greyTextColor, size: 18)
                            
                            Text(NSLocalizedString("APPEARANCE", comment: ""))
                                .font(.custom("IBMPlexMono", size: 12))
                                .foregroundColor(ColorManager.shared.greyTextColor)
                        }
                        .padding(.leading, 20)
                        
                        Spacer()
                        
                        Button(action: {
                            // If there are uncommitted changes, restore to last committed state before dismissing
                            if hasChanges {
                                suppressChangeTracking = true
                                appearanceManager.restoreToLastCommitted()
                                suppressChangeTracking = false
                            }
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
                
                // Content
                ScrollView {
                    VStack(spacing: 8) {
                        // Control Unit Selection Section
                        VStack(alignment: .leading, spacing: 20) {
                            Text(NSLocalizedString("Control Unit Selection", comment: ""))
                                .font(.custom("IBMPlexMono", size: 18))
                                .foregroundColor(ColorManager.shared.whiteTextColor)
                            
                            // Visualizer tabs - same styling as other design system elements
                            HStack(spacing: 0) {
                                ForEach(VisualizerType.allCases, id: \.self) { tab in
                                    Button(action: {
                                        // Change visual state immediately for instant feedback
                                        visualizerState.selectedVisualizerType = tab
                                        // Play light haptic feedback for immediate response
                                        FeedbackService.shared.playHaptic(.light)
                                    }) {
                                        HStack(spacing: 6) {
                                            DotIconView(points: tab.dotIcon,
                                                        color: visualizerState.selectedVisualizerType == tab ? ColorManager.shared.whiteTextColor : Color(hex: "#666666"),
                                                        size: 18)
                                            Text(tab.displayName)
                                                .font(.system(size: 14, weight: .medium))
                                        }
                                        .foregroundColor(visualizerState.selectedVisualizerType == tab ? ColorManager.shared.whiteTextColor : Color(hex: "#666666"))
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 12)
                                        .background(
                                            RoundedRectangle(cornerRadius: 4)
                                                .fill(visualizerState.selectedVisualizerType == tab ? Color(hex: "#333333") : Color.clear)
                                        )
                                    }
                                    .buttonStyle(PlainButtonStyle())
                                }
                            }
                            .background(Color(hex: "#1A1A1A"))
                            .cornerRadius(4)
                            
                            // Descriptive text that changes based on selected tab
                            Text(descriptiveText)
                                .font(.custom("IBMPlexMono", size: 14))
                                .foregroundColor(ColorManager.shared.greyTextColor)
                                .multilineTextAlignment(.center)
                                .frame(maxWidth: .infinity, alignment: .center)
                                .padding(.top, 16)
                                .padding(.bottom, 8)
                        }
                        .padding(.horizontal, 20)
                        .padding(.top, 11)
                        
                        // Extra spacing before Main UI Colors
                        Spacer()
                            .frame(height: 30)

                        // Remove Control Unit Color editor and immediately continue to Main UI Colors
                        
                        // Main UI Colors Section
                        VStack(alignment: .leading, spacing: 0) {
                            Text(NSLocalizedString("Main UI Colors", comment: ""))
                                .font(.custom("IBMPlexMono", size: 18))
                                .foregroundColor(ColorManager.shared.whiteTextColor)
                            
                            Text(NSLocalizedString("Question & icons colors your question, every icon and all text in Settings. Answer colors the answers.", comment: ""))
                                .font(.custom("IBMPlexMono", size: 14))
                                .foregroundColor(ColorManager.shared.greyTextColor)
                                .multilineTextAlignment(.leading)
                                .padding(.top, 8)
                                .padding(.bottom, 16)

                            // Forced gap before the first hex label
                            Color.clear
                                .frame(height: 16)

                            VStack(spacing: 16) {
                                HueSlider(
                                    title: NSLocalizedString("Question & icons", comment: ""),
                                    hue: $appearanceManager.questionHue,
                                    currentColor: appearanceManager.currentQuestionColor
                                )
                                .onChange(of: appearanceManager.questionHue) { _, _ in if !suppressChangeTracking { updateChangeFlags() } }

                                HueSlider(
                                    title: NSLocalizedString("Answer", comment: ""),
                                    hue: $appearanceManager.answerHue,
                                    currentColor: appearanceManager.currentAnswerColor
                                )
                                .onChange(of: appearanceManager.answerHue) { _, _ in if !suppressChangeTracking { updateChangeFlags() } }
                            }
                        }
                        .padding(.horizontal, 20)
                        .padding(.bottom, 30)
                        
                        // Button Stack
                        VStack(spacing: 12) {
                            // Restore Defaults Button
                            Button(action: {
                                if !isAtDefaults {
                                    FeedbackService.shared.playHaptic(.light)
                                    // Prevent onChange handlers from re-activating Apply during reset
                                    suppressChangeTracking = true
                                    // Reset editor values to defaults
                                    appearanceManager.restoreDefaults()
                                    // Immediately apply defaults app-wide
                                    colorManager.refreshColors()
                                    // Clear change flags since we're now in a clean default state
                                    hasVisualizerChanges = false
                                    hasMainColorsChanges = false
                                    hasChanges = false
                                    // Re-enable change tracking after state settles
                                    DispatchQueue.main.async {
                                        suppressChangeTracking = false
                                    }
                                }
                            }) {
                                Text(NSLocalizedString("Restore Defaults", comment: ""))
                                    .font(.custom("IBMPlexMono", size: 16))
                                    .foregroundColor(isAtDefaults ? Color(hex: "#888888") : ColorManager.shared.whiteTextColor)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 16)
                                    .background(Color(hex: "#2A2A2A"))
                                    .cornerRadius(4)
                            }
                            .buttonStyle(PlainButtonStyle())
                            .disabled(isAtDefaults)
                            
                            // Apply Changes Button
                            Button(action: {
                                FeedbackService.shared.playHaptic(.light)
                                // Save current state as committed
                                appearanceManager.commitCurrentState()
                                // Apply changes by refreshing the ColorManager
                                colorManager.refreshColors()
                                hasVisualizerChanges = false
                                hasMainColorsChanges = false
                                hasChanges = false
                                dismiss()
                            }) {
                                Text(NSLocalizedString("Apply Changes", comment: ""))
                                    .font(.custom("IBMPlexMono", size: 16))
                                    .foregroundColor(hasChanges ? ColorManager.shared.applyColor : Color(hex: "#888888"))
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 16)
                                    .background(Color(hex: "#2A2A2A"))
                                    .cornerRadius(4)
                            }
                            .buttonStyle(PlainButtonStyle())
                            .disabled(!hasChanges)
                            .animation(.easeInOut(duration: 0.3), value: hasChanges)
                        }
                        .padding(.horizontal, 20)
                    }
                    .padding(.bottom, 40)
                }
                .background(Color(hex: "#1D1D1D"))
            }
            .background(Color(hex: "#1D1D1D"))
        }
        .navigationViewStyle(.stack)
        // Opening starts from the applied colors, in case a restore from the
        // last close is still landing.
        .onAppear {
            suppressChangeTracking = true
            appearanceManager.restoreToLastCommitted()
            suppressChangeTracking = false
            updateChangeFlags()
        }
        // Dragging the sheet down counts as closing without applying, like the X.
        .onDisappear {
            if hasChanges {
                suppressChangeTracking = true
                appearanceManager.restoreToLastCommitted()
                suppressChangeTracking = false
            }
        }
    }
}

// MARK: - Color Extensions
extension Color {
    var hsb: (hue: Double, saturation: Double, brightness: Double) {
        var hue: CGFloat = 0
        var saturation: CGFloat = 0
        var brightness: CGFloat = 0
        var alpha: CGFloat = 0
        
        UIColor(self).getHue(&hue, saturation: &saturation, brightness: &brightness, alpha: &alpha)
        
        return (Double(hue), Double(saturation), Double(brightness))
    }

    // Hex string helper (RGB) for live titles
    var hexString: String {
        let uiColor = UIColor(self)
        var r: CGFloat = 0
        var g: CGFloat = 0
        var b: CGFloat = 0
        var a: CGFloat = 0
        uiColor.getRed(&r, green: &g, blue: &b, alpha: &a)
        let ri = Int(round(r * 255))
        let gi = Int(round(g * 255))
        let bi = Int(round(b * 255))
        return String(format: "#%02X%02X%02X", ri, gi, bi)
    }
} 