//
//  RootChatView.swift
//  Control LLM
//
//  The new home screen: chat is home. One question, one answer, no history.
//  Screensaver toggle at top-center; Settings via swipe-up bottom sheet.
//

import SwiftUI

struct RootChatView: View {
    @StateObject private var chat = ChatSessionViewModel()
    @State private var input: String = ""
    @State private var showSettings = false
    @State private var showScreensaver = false

    @EnvironmentObject var colorManager: ColorManager

    // Shared app surface gradient (matches MainView / SettingsView)
    private var surfaceGradient: LinearGradient {
        LinearGradient(colors: [Color(hex: "#1D1D1D"), Color(hex: "#141414")],
                       startPoint: .top, endPoint: .bottom)
    }

    var body: some View {
        ZStack {
            surfaceGradient.ignoresSafeArea()

            VStack(spacing: 0) {
                // Top bar: screensaver (left) + settings gear (right)
                HStack {
                    Button {
                        showScreensaver = true
                    } label: {
                        Image(systemName: "circle.dotted")
                            .font(.system(size: 20))
                            .foregroundColor(colorManager.greyTextColor)
                            .frame(width: 44, height: 44)
                    }
                    .accessibilityLabel("Screensaver")

                    Spacer()

                    Button {
                        showSettings = true
                    } label: {
                        DottedGear(color: colorManager.greyTextColor)
                            .frame(width: 44, height: 44)
                    }
                    .accessibilityLabel("Settings")
                }
                .padding(.horizontal, 8)
                .padding(.top, 4)

                QuestionAnswerView(chat: chat)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .padding(.horizontal, 20)
                    .padding(.top, 40)

                ChatInputBar(
                    text: $input,
                    isGenerating: chat.isGenerating,
                    onSend: { chat.send(input); input = "" },
                    onStop: { chat.stop() },
                    onAttach: { /* Task 9: file attach */ }
                )
                .padding(.horizontal, 20)
                .padding(.bottom, 6)
            }
        }
        .preferredColorScheme(.dark)
        // Load the selected model up front so the first answer starts quickly.
        .task { await HybridLLMService.shared.preloadSelectedModel() }
        .fullScreenCover(isPresented: $showScreensaver) {
            ZStack {
                Color.black.ignoresSafeArea()
                Text("screensaver — Task 7")
                    .font(.custom("IBMPlexMono", size: 14))
                    .foregroundColor(Color(hex: "#666666"))
            }
            .onTapGesture { showScreensaver = false }
        }
        .sheet(isPresented: $showSettings) {
            SettingsView()
                .environmentObject(colorManager)
                .presentationDragIndicator(.visible)
        }
    }
}
