//
//  AvatarScreen.swift
//  Control LLM
//
//  Opened from the top-left circle: the avatar chosen in Settings > Appearance,
//  full screen with only the voice button centered at the bottom. While it's
//  listening, rings spread out from the button and fade. Tapping
//  anywhere while not talking returns to the chat. While the phone speaks,
//  the avatar lightens a little.
//

import SwiftUI

struct AvatarScreen: View {
    @ObservedObject var chat: ChatSessionViewModel
    var onClose: () -> Void

    @EnvironmentObject var colorManager: ColorManager
    @StateObject private var visualizerState = VisualizerStateManager.shared
    @StateObject private var voice = VoiceConversation()
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(hex: "#1D1D1D"), Color(hex: "#141414")],
                           startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()

            // The tint the old main screen gave the avatar.
            VisualizerTabView(hueShift: 0.90, saturationLevel: 0.12, brightnessLevel: 0.3,
                              speaking: voice.state == .speaking)
                .accessibilityLabel(visualizerState.selectedVisualizerType.displayName)

            VoiceGlow(state: voice.state, listener: voice.listener)

            VStack(spacing: 0) {
                // Only problems (a missing permission, no model) show here.
                Text(voice.caption)
                    .font(.custom("IBMPlexMono", size: 15))
                    .foregroundColor(colorManager.questionColor)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 32)
                    .padding(.top, 24)
                    .opacity(voice.captionFading ? 0 : 1)

                Spacer()

                Button {
                    FeedbackService.shared.playHaptic(voice.state == .off ? .medium : .light)
                    voice.toggle(chat: chat)
                } label: {
                    DotIconView(points: DotIcons.wave, color: colorManager.questionColor)
                        .frame(width: 44, height: 44)
                        .background(ListeningRipples(listening: voice.state == .listening,
                                                     color: colorManager.questionColor))
                }
                .accessibilityLabel(voice.state == .off ? "Talk" : "End conversation")
                .padding(.bottom, ListeningRipples.bottomPadding)
            }
        }
        .preferredColorScheme(.dark)
        .contentShape(Rectangle())
        // While talking, a stray tap shouldn't end the conversation.
        .onTapGesture { if voice.state == .off { close() } }
        .onDisappear { voice.end() }
        // Switching apps or locking the phone ends the conversation; iOS stops
        // the audio anyway, and coming back to a half-dead one is worse.
        // Only on leaving the app: permission alerts and Control Center make the
        // scene inactive too. Calls and Siri are caught as audio interruptions.
        .onChange(of: scenePhase) { _, phase in if phase == .background { voice.end() } }
        .accessibilityAction(named: "Back to chat") { close() }
    }

    private func close() {
        voice.end()
        onClose()
    }
}

/// Rings that spread out from the voice button and fade while it's listening,
/// so it's clear at a glance that the phone is waiting for you to talk. With
/// Reduce Motion on, one still, soft ring instead.
struct ListeningRipples: View {
    var listening: Bool
    var color: Color

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown = false

    /// How far a ring grows, as a multiple of the 44-point button: to about
    /// 92 points, 24 beyond the button on each side.
    static let spread: CGFloat = 1.1

    /// Room under the button for the rings. iPhones with a home button have no
    /// bottom safe area, so the button gets more space there.
    static let bottomPadding: CGFloat = {
        let bottomInset = UIApplication.shared.connectedScenes
            .compactMap { ($0 as? UIWindowScene)?.keyWindow?.safeAreaInsets.bottom }
            .first ?? 34
        return bottomInset > 0 ? 4 : 28
    }()

    /// A ring starts at this fraction of the button's size, inside the icon.
    static let startScale: CGFloat = 0.6

    /// Brightness over a ring's life (0 → 1): eases in from nothing over the
    /// first fifth, so it doesn't pop up at the icon, then fades out well
    /// before it reaches full size.
    static func opacity(at p: Double) -> Double {
        let x = min(p / 0.2, 1)
        let fadeIn = x * x * (3 - 2 * x)
        return 0.7 * fadeIn * pow(1 - p, 3)
    }

    /// Seconds for one ring to spread out; three are on screen at once.
    private let period = 4.8
    private let rings = 3

    var body: some View {
        ZStack {
            if reduceMotion {
                Circle()
                    .stroke(color.opacity(0.35), lineWidth: 1)
                    .frame(width: 64, height: 64)
            } else {
                TimelineView(.animation(minimumInterval: 1 / 60, paused: !listening)) { context in
                    let t = context.date.timeIntervalSinceReferenceDate
                    ZStack {
                        ForEach(0..<rings, id: \.self) { i in
                            // 0 → 1 over one period, each ring a third behind the last.
                            let p = (t / period + Double(i) / Double(rings)).truncatingRemainder(dividingBy: 1)
                            Circle()
                                .stroke(color, lineWidth: 1.2)
                                .frame(width: 44, height: 44)
                                // Starts inside the icon, so it grows out of it.
                                .scaleEffect(Self.startScale + (1 + Self.spread - Self.startScale) * p)
                                .opacity(Self.opacity(at: p))
                        }
                    }
                }
            }
        }
        .opacity(shown ? 1 : 0)
        .animation(.easeInOut(duration: 0.4), value: shown)
        .onAppear { shown = listening }
        .onChange(of: listening) { _, now in shown = now }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
