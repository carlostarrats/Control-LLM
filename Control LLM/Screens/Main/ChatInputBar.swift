//
//  ChatInputBar.swift
//  Control LLM
//
//  No background fill — just a hairline separator above it. A single real
//  Button that is Send when idle and Stop while generating. The mic types what
//  you say into the field, on the phone (see SpeechListener); tap it again,
//  or send, to stop. Colors come from ColorManager so theme changes apply here too.
//

import SwiftUI
import PhotosUI

struct ChatInputBar: View {
    @Binding var text: String
    var isGenerating: Bool
    var onSend: () -> Void
    var onStop: () -> Void
    var attachment: ChatSessionViewModel.AttachmentState = .none
    var canSendWithoutText = false
    var onPickFile: (URL) -> Void = { _ in }
    var onPickPhoto: (PhotosPickerItem) -> Void = { _ in }
    var onRemoveAttachment: () -> Void = {}
    /// True while Settings or the avatar covers the chat; dictation stops.
    var isCovered = false
    /// False until a model is downloaded: the box says so and nothing can be sent.
    var canAsk = true

    @EnvironmentObject var colorManager: ColorManager
    @StateObject private var dictation = SpeechListener()
    @Environment(\.scenePhase) private var scenePhase
    /// The field's text when dictation started; what's heard is added after it.
    @State private var textBeforeDictation = ""
    @State private var micPulse = false
    @State private var showFiles = false
    @State private var showPhotos = false
    @State private var photo: PhotosPickerItem?

    private let background = Color(hex: "#1D1D1D")
    private var sendDisabled: Bool {
        guard !isGenerating else { return false }
        guard canAsk else { return true }
        if case .reading = attachment { return true }
        return text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !canSendWithoutText
    }

    var body: some View {
        VStack(spacing: 0) {
            Rectangle()
                .fill(colorManager.questionColor.opacity(0.3))
                .frame(height: 1)

            if attachment != .none { attachmentRow.padding(.top, 8) }

            HStack(alignment: .bottom, spacing: 10) {
                Menu {
                    Button(NSLocalizedString("Photo", comment: "")) { showPhotos = true }
                    Button(NSLocalizedString("File", comment: "")) { showFiles = true }
                } label: {
                    DotIconView(points: DotIcons.paperclip, color: colorManager.questionColor)
                        .frame(width: 32, height: 32)
                }
                .accessibilityLabel("Attach file")
                .disabled(!canAsk)
                .opacity(canAsk ? 1 : 0.4)

                TextField(placeholder, text: $text, axis: .vertical)
                    .font(.custom("IBMPlexMono", size: 15))
                    .foregroundColor(colorManager.questionColor)
                    .tint(colorManager.questionColor)
                    .lineLimit(1...5)
                    .padding(.vertical, 6)
                    .disabled(!canAsk)

                Button(action: toggleDictation) {
                    DotIconView(points: DotIcons.wave, color: colorManager.questionColor)
                        .opacity(dictation.isListening ? (micPulse ? 0.35 : 1) : 1)
                        .frame(width: 32, height: 32)
                }
                .accessibilityLabel(dictation.isListening ? "Stop dictation" : "Dictate")
                .disabled(!canAsk)
                .opacity(canAsk ? 1 : 0.4)

                Button(action: { isGenerating ? onStop() : send() }) {
                    Group {
                        if isGenerating {
                            DotIconView(points: DotIcons.stop, color: colorManager.questionColor)
                        } else {
                            DotIconView(points: DotIcons.arrowUp, color: sendDisabled ? colorManager.questionColor.opacity(0.4) : colorManager.questionColor)
                        }
                    }
                    .frame(width: 32, height: 32)
                }
                .disabled(sendDisabled)
                .accessibilityLabel(isGenerating ? "Stop" : "Send")
            }
            .padding(.vertical, 8)
        }
        .onChange(of: dictation.transcript) { _, heard in
            guard dictation.isListening, !heard.isEmpty else { return }
            text = textBeforeDictation.isEmpty ? heard : textBeforeDictation + " " + heard
        }
        .onChange(of: dictation.isListening) { _, listening in
            if listening {
                withAnimation(.easeInOut(duration: 0.7).repeatForever(autoreverses: true)) { micPulse = true }
            } else {
                withAnimation(.easeOut(duration: 0.2)) { micPulse = false }
            }
        }
        .onAppear {
            // Dictation stops itself after 30 seconds without a new word,
            // keeping what was heard.
            dictation.idleTimeout = 30
            dictation.onIdle = { Task { await finishDictation() } }
        }
        .onDisappear { dictation.cancel() }
        // A covered view doesn't disappear, so stop dictation explicitly when
        // Settings or the avatar opens, and when the app leaves the screen.
        .onChange(of: isCovered) { _, covered in if covered { dictation.cancel() } }
        // Only on leaving the app: permission alerts and Control Center make the
        // scene inactive too. Calls and Siri are caught as audio interruptions.
        .onChange(of: scenePhase) { _, phase in if phase == .background { dictation.cancel() } }
        .fileImporter(isPresented: $showFiles, allowedContentTypes: AttachmentReader.contentTypes) { result in
            if case .success(let url) = result { onPickFile(url) }
        }
        .photosPicker(isPresented: $showPhotos, selection: $photo, matching: .images)
        .onChange(of: photo) { _, item in
            guard let item else { return }
            onPickPhoto(item)
            photo = nil
        }
    }

    /// The picked file: its name while it's read, then ready (or why not), with
    /// a remove button.
    private var attachmentRow: some View {
        HStack(spacing: 8) {
            DotIconView(points: DotIcons.paperclip, color: colorManager.mutedColor, size: 14)
                .frame(width: 18, height: 18)
            Text(attachmentLabel)
                .font(.custom("IBMPlexMono", size: 12))
                .foregroundColor(colorManager.mutedColor)
                .lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button(action: onRemoveAttachment) {
                DotIconView(points: DotIcons.xmark, color: colorManager.questionColor, size: 14)
                    .frame(width: 32, height: 32)
            }
            .accessibilityLabel("Remove file")
        }
    }

    private var attachmentLabel: String {
        switch attachment {
        case .none: return ""
        case .reading(let name): return String(format: NSLocalizedString("Reading %@…", comment: ""), name)
        case .ready(let file):
            if file.wasShortened {
                return String(format: NSLocalizedString("%@ · only the first part was read", comment: ""), file.name)
            }
            return file.isLong
                ? String(format: NSLocalizedString("%@ · long file: each question uses the parts that match it", comment: ""), file.name)
                : file.name
        case .failed(let message): return message
        }
    }

    private var placeholder: String {
        if !canAsk { return NSLocalizedString("Download a model first", comment: "Text box placeholder when no model is installed") }
        if dictation.isListening { return NSLocalizedString("Listening…", comment: "") }
        return dictation.errorMessage ?? NSLocalizedString("Ask something…", comment: "")
    }

    private func toggleDictation() {
        // Still setting up from the last tap: wait for it.
        if dictation.isStarting { return }
        if dictation.isListening {
            Task { await finishDictation() }
        } else {
            textBeforeDictation = text.trimmingCharacters(in: .whitespacesAndNewlines)
            Task { await dictation.start() }
        }
    }

    /// Stops dictation and puts its final words in the field: the last words
    /// arrive while stopping, after the live updates have ended.
    private func finishDictation() async {
        // nil: Send or a cancel took over while stopping; the text was used.
        guard let heard = await dictation.stop()?.trimmingCharacters(in: .whitespacesAndNewlines),
              !heard.isEmpty else { return }
        text = textBeforeDictation.isEmpty ? heard : textBeforeDictation + " " + heard
    }

    private func send() {
        // Also stops a start still setting up, so the mic doesn't come on
        // after the message is gone.
        dictation.cancel()
        onSend()
    }
}
