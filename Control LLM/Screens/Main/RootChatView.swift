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

    private let background = Color(hex: "#1D1D1D")

    var body: some View {
        ZStack {
            background.ignoresSafeArea()

            VStack(spacing: 0) {
                // Top bar: centered screensaver toggle
                Button {
                    showScreensaver = true
                } label: {
                    Image(systemName: "circle.dotted")
                        .font(.system(size: 20))
                        .foregroundColor(colorManager.greyTextColor)
                        .frame(width: 44, height: 44)
                }
                .accessibilityLabel("Screensaver")
                .padding(.top, 4)

                QuestionAnswerView(chat: chat)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .padding(.horizontal, 20)

                ChatInputBar(
                    text: $input,
                    isGenerating: chat.isGenerating,
                    onSend: { chat.send(input); input = "" },
                    onStop: { chat.stop() },
                    onAttach: { /* Task 9: file attach */ }
                )

                // Settings card — a distinct shade so it stands out, with a
                // full-width top line matching the input bar's top line.
                Button {
                    showSettings = true
                } label: {
                    VStack(spacing: 0) {
                        Rectangle()
                            .fill(colorManager.greyTextColor.opacity(0.35))
                            .frame(height: 1)
                        Capsule()
                            .fill(colorManager.greyTextColor.opacity(0.6))
                            .frame(width: 36, height: 5)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                    }
                    .background(Color(hex: "#2A2A2A").ignoresSafeArea(edges: .bottom))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Settings")
            }
        }
        .preferredColorScheme(.dark)
        .gesture(
            DragGesture(minimumDistance: 20)
                .onEnded { value in
                    if value.translation.height < -60 { showSettings = true }
                }
        )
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
            ZStack {
                Color(hex: "#141414").ignoresSafeArea()
                Text("settings — Task 6")
                    .font(.custom("IBMPlexMono", size: 14))
                    .foregroundColor(Color(hex: "#666666"))
            }
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
    }
}
