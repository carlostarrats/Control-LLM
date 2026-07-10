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

    private let background = Color(hex: "#1D1D1D")
    private let textGrey = Color(hex: "#BBBBBB")
    private let muted = Color(hex: "#666666")
    private var tui: Color { Color(hex: "#BBBBBB") }          // borders + labels
    private var answerColor: Color { ColorManager.shared.redColor }

    private var sendDisabled: Bool {
        !chat.isGenerating && input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        ZStack {
            background.ignoresSafeArea()

            VStack(spacing: 10) {
                screensaverToggle

                TerminalPane("INPUT", accent: tui, background: background) {
                    inputContent
                }

                TerminalPane("OUTPUT", accent: tui, background: background) {
                    outputContent
                }
                .frame(maxHeight: .infinity)

                TerminalPane("SOURCE", accent: tui, background: background) {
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

    // MARK: - Top toggle (centered screensaver symbol)

    private var screensaverToggle: some View {
        Button {
            sourceFocused = false
            showScreensaver = true
        } label: {
            Image(systemName: "circle.dotted")
                .font(.system(size: 20))
                .foregroundColor(textGrey)
                .frame(width: 44, height: 44)
        }
        .accessibilityLabel("Screensaver")
    }

    // MARK: - INPUT

    private var inputContent: some View {
        Text(chat.question.isEmpty ? "—" : chat.question)
            .font(.custom("IBMPlexMono", size: 15))
            .foregroundColor(chat.question.isEmpty ? muted : textGrey)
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
                        .foregroundColor(answerColor)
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
                .foregroundColor(textGrey)

            TextField("", text: $input, axis: .vertical)
                .font(.custom("IBMPlexMono", size: 15))
                .foregroundColor(textGrey)
                .tint(textGrey)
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
                    .background(RoundedRectangle(cornerRadius: 2).fill(sendDisabled ? muted : textGrey))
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
