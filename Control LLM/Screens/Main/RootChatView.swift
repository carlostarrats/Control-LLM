//
//  RootChatView.swift
//  Control LLM
//
//  The home screen: a terminal/TUI dashboard. Three labeled boxes —
//  INPUT (the question), OUTPUT (the answer), SOURCE (where you type).
//

import SwiftUI

struct RootChatView: View {
    @StateObject private var chat = ChatSessionViewModel()
    @State private var input: String = ""
    @State private var showSettings = false
    @State private var showScreensaver = false
    @FocusState private var sourceFocused: Bool

    private let background = Color(hex: "#0D0D0D")
    private let bright = Color(hex: "#EEEEEE")
    private let answerColor = Color(hex: "#D0D0D0")
    private let muted = Color(hex: "#5A5A5A")
    private var accent: Color { ColorManager.shared.greenColor }

    private var sendDisabled: Bool {
        !chat.isGenerating && input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        ZStack {
            background.ignoresSafeArea()

            VStack(spacing: 10) {
                header

                TerminalPane("INPUT", accent: accent, background: background) {
                    inputContent
                }

                TerminalPane("OUTPUT", accent: accent, background: background) {
                    outputContent
                }
                .frame(maxHeight: .infinity)

                TerminalPane("SOURCE", accent: accent, background: background) {
                    sourceRow
                }

                grabber
            }
            .padding(.horizontal, 12)
            .padding(.top, 4)
        }
        .preferredColorScheme(.dark)
        .gesture(
            DragGesture(minimumDistance: 20)
                .onEnded { if $0.translation.height < -60 { showSettings = true } }
        )
        .fullScreenCover(isPresented: $showScreensaver) {
            ZStack {
                Color.black.ignoresSafeArea()
                Text("screensaver — Task 7")
                    .font(.custom("IBMPlexMono", size: 13))
                    .foregroundColor(muted)
            }
            .onTapGesture { showScreensaver = false }
        }
        .sheet(isPresented: $showSettings) {
            ZStack {
                Color(hex: "#141414").ignoresSafeArea()
                Text("settings — Task 6")
                    .font(.custom("IBMPlexMono", size: 13))
                    .foregroundColor(muted)
            }
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
    }

    // MARK: - Header

    private var header: some View {
        HStack(spacing: 8) {
            Text("CONTROL")
                .font(.custom("IBMPlexMono", size: 13))
                .tracking(3)
                .foregroundColor(accent)
            Text("// LOCAL")
                .font(.custom("IBMPlexMono", size: 10))
                .foregroundColor(muted)
            Spacer()
            Button {
                sourceFocused = false
                showScreensaver = true
            } label: {
                Image(systemName: "waveform")
                    .font(.system(size: 16))
                    .foregroundColor(muted)
                    .frame(width: 36, height: 30)
            }
            .accessibilityLabel("Screensaver")
        }
        .padding(.horizontal, 2)
    }

    // MARK: - INPUT

    private var inputContent: some View {
        Text(chat.question.isEmpty ? "—" : chat.question)
            .font(.custom("IBMPlexMono", size: 15))
            .foregroundColor(chat.question.isEmpty ? muted : bright)
            .frame(maxWidth: .infinity, alignment: .leading)
            .textSelection(.enabled)
    }

    // MARK: - OUTPUT

    private var outputContent: some View {
        ScrollView {
            Group {
                if let err = chat.errorMessage {
                    Text(err)
                        .font(.custom("IBMPlexMono", size: 14))
                        .foregroundColor(ColorManager.shared.redColor)
                } else if chat.answer.isEmpty && chat.isGenerating {
                    Text("thinking…")
                        .font(.custom("IBMPlexMono", size: 14))
                        .foregroundColor(muted)
                } else if chat.answer.isEmpty {
                    Text("awaiting input")
                        .font(.custom("IBMPlexMono", size: 14))
                        .foregroundColor(muted)
                } else {
                    Text(chat.answer)
                        .font(.custom("IBMPlexMono", size: 15))
                        .foregroundColor(answerColor)
                        .textSelection(.enabled)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .overlay(alignment: .bottomTrailing) {
            if !chat.answer.isEmpty {
                Button {
                    UIPasteboard.general.string = chat.answer
                    FeedbackService.shared.playHaptic(.light)
                } label: {
                    Text("[copy]")
                        .font(.custom("IBMPlexMono", size: 11))
                        .foregroundColor(muted)
                }
                .accessibilityLabel("Copy answer")
            }
        }
    }

    // MARK: - SOURCE

    private var sourceRow: some View {
        HStack(alignment: .center, spacing: 8) {
            Text(">>>")
                .font(.custom("IBMPlexMono", size: 15))
                .foregroundColor(accent)

            TextField("", text: $input, axis: .vertical)
                .font(.custom("IBMPlexMono", size: 15))
                .foregroundColor(bright)
                .tint(accent)
                .lineLimit(1...4)
                .focused($sourceFocused)
                .overlay(alignment: .leading) {
                    if input.isEmpty {
                        Text("ask something")
                            .font(.custom("IBMPlexMono", size: 15))
                            .foregroundColor(muted)
                            .allowsHitTesting(false)
                    }
                }

            Button {
                if chat.isGenerating {
                    chat.stop()
                } else {
                    chat.send(input)
                    input = ""
                }
            } label: {
                Text(chat.isGenerating ? "STOP" : "SEND")
                    .font(.custom("IBMPlexMono", size: 11))
                    .tracking(1)
                    .foregroundColor(background)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(RoundedRectangle(cornerRadius: 2).fill(sendDisabled ? muted : accent))
            }
            .disabled(sendDisabled)
            .accessibilityLabel(chat.isGenerating ? "Stop" : "Send")
        }
    }

    // MARK: - Settings grabber

    private var grabber: some View {
        Button {
            sourceFocused = false
            showSettings = true
        } label: {
            HStack(spacing: 6) {
                Capsule().fill(muted).frame(width: 28, height: 4)
                Text("settings")
                    .font(.custom("IBMPlexMono", size: 10))
                    .tracking(1)
                    .foregroundColor(muted)
                Capsule().fill(muted).frame(width: 28, height: 4)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 6)
        }
        .accessibilityLabel("Settings")
    }
}
