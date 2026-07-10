//
//  ChatInputBar.swift
//  Control LLM
//
//  No background fill — just a hairline separator above it. A single real
//  Button that is Send when idle and Stop while generating. Colors come from
//  ColorManager so theme changes apply here too.
//

import SwiftUI

struct ChatInputBar: View {
    @Binding var text: String
    var isGenerating: Bool
    var onSend: () -> Void
    var onStop: () -> Void
    var onAttach: () -> Void

    @EnvironmentObject var colorManager: ColorManager

    private let background = Color(hex: "#1D1D1D")
    private var sendDisabled: Bool {
        !isGenerating && text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        VStack(spacing: 0) {
            Rectangle()
                .fill(colorManager.greyTextColor.opacity(0.35))
                .frame(height: 1)

            HStack(alignment: .bottom, spacing: 10) {
                Button(action: onAttach) {
                    DottedPaperclip(color: colorManager.greyTextColor, size: 22)
                        .frame(width: 32, height: 32)
                }
                .accessibilityLabel("Attach file")

                TextField("Ask something…", text: $text, axis: .vertical)
                    .font(.custom("IBMPlexMono", size: 15))
                    .foregroundColor(colorManager.whiteTextColor)
                    .tint(colorManager.whiteTextColor)
                    .lineLimit(1...5)
                    .padding(.vertical, 6)

                Button(action: { isGenerating ? onStop() : onSend() }) {
                    Group {
                        if isGenerating {
                            RoundedRectangle(cornerRadius: 3)
                                .dotted(colorManager.whiteTextColor)
                                .frame(width: 15, height: 15)
                        } else {
                            DottedArrowUp(color: sendDisabled ? colorManager.greyTextColor.opacity(0.5) : colorManager.whiteTextColor, size: 22)
                        }
                    }
                    .frame(width: 32, height: 32)
                }
                .disabled(sendDisabled)
                .accessibilityLabel(isGenerating ? "Stop" : "Send")
            }
            .padding(.vertical, 8)
        }
    }
}
