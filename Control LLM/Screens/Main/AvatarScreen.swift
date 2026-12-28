//
//  AvatarScreen.swift
//  Control LLM
//
//  Opened from the top-left circle: the avatar chosen in Settings > Appearance,
//  full screen with only the voice button centered at the bottom. Tapping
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

                Button { voice.toggle(chat: chat) } label: {
                    DotIconView(points: DotIcons.wave, color: colorManager.questionColor)
                        .frame(width: 44, height: 44)
                }
                .accessibilityLabel(voice.state == .off ? "Talk" : "End conversation")
                .padding(.bottom, 4)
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
