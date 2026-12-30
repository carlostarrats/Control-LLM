//
//  RootChatView.swift
//  Control LLM
//
//  The home screen is the chat: one question and answer on screen at a time,
//  with this session's earlier ones a pull away. Screensaver toggle top-left,
//  page counter top-center, Settings top-right.
//

import SwiftUI

struct RootChatView: View {
    @StateObject private var chat = ChatSessionViewModel()
    @State private var input: String = ""
    @State private var showSettings = false
    @State private var showScreensaver = false
    @State private var showModels = false
    @ObservedObject private var models = ModelManager.shared
    private var hasModel: Bool { models.selectedModel != nil }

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
                        DotIconView(points: DotIcons.circle, color: colorManager.questionColor)
                            .frame(width: 44, height: 44)
                    }
                    .accessibilityLabel("Screensaver")

                    Spacer()

                    Button {
                        showSettings = true
                    } label: {
                        DottedGear(color: colorManager.questionColor)
                            .frame(width: 44, height: 44)
                    }
                    .accessibilityLabel("Settings")
                }
                .overlay {
                    // Shown once there's something to flip back to.
                    if chat.turns.count > 1 {
                        Text("\(chat.viewing + 1) / \(chat.turns.count)")
                            .font(.custom("IBMPlexMono", size: 13))
                            .monospacedDigit()
                            .foregroundColor(colorManager.questionColor)
                            .contentTransition(.numericText())
                            .animation(.easeOut(duration: 0.2), value: chat.viewing)
                            .accessibilityLabel("Question \(chat.viewing + 1) of \(chat.turns.count)")
                    }
                }
                .padding(.horizontal, 8)
                .padding(.top, 4)

                ChatPager(chat: chat, hasModel: hasModel, onChooseModel: { showModels = true })

                ChatInputBar(
                    text: $input,
                    isGenerating: chat.isGenerating,
                    onSend: { chat.send(input); input = "" },
                    onStop: { chat.stop() },
                    attachment: chat.attachment,
                    canSendWithoutText: chat.canSendWithoutText,
                    onPickFile: { url in
                        chat.attach(named: url.lastPathComponent) { try await AttachmentReader.read(fileAt: url) }
                    },
                    onPickPhoto: { item in
                        let name = NSLocalizedString("Photo", comment: "")
                        chat.attach(named: name) {
                            guard let data = try await item.loadTransferable(type: Data.self) else {
                                throw AttachmentReader.Failure.unreadable
                            }
                            return try await AttachmentReader.read(imageData: data, name: name)
                        }
                    },
                    onRemoveAttachment: { chat.removeAttachment() },
                    isCovered: showSettings || showScreensaver || showModels,
                    canAsk: hasModel
                )
                .padding(.horizontal, 20)
                .padding(.bottom, 6)
            }
            // On iPad, a readable column instead of lines running the full width.
            .frame(maxWidth: 720)
        }
        .preferredColorScheme(.dark)
        // Load the selected model up front so the first answer starts quickly.
        .task { if !AppEnvironment.isRunningTests { await HybridLLMService.shared.preloadSelectedModel() } }
        .fullScreenCover(isPresented: $showScreensaver) {
            AvatarScreen(chat: chat) { showScreensaver = false }
                .environmentObject(colorManager)
        }
        // The empty chat's "Choose a model" opens the Models page directly.
        .sheet(isPresented: $showModels) {
            SettingsModelsView()
                .settingsPage()
                .environmentObject(colorManager)
        }
        .sheet(isPresented: $showSettings) {
            SettingsView()
                .environmentObject(colorManager)
                .presentationDragIndicator(.hidden)  // SettingsView draws its own, matching the other sheets
        }
    }
}
