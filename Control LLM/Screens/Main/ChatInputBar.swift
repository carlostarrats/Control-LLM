//
//  ChatInputBar.swift
//  Control LLM
//
//  Text field + a single real Button that is Send when idle and Stop while
//  generating (single tap, accessible — not a tap gesture on a glyph).
//

import SwiftUI

struct ChatInputBar: View {
    @Binding var text: String
    var isGenerating: Bool
    var onSend: () -> Void
    var onStop: () -> Void
    var onAttach: () -> Void

    private var sendDisabled: Bool {
        !isGenerating && text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        HStack(alignment: .bottom, spacing: 10) {
            Button(action: onAttach) {
                Image(systemName: "paperclip")
                    .font(.system(size: 18))
                    .foregroundColor(Color(hex: "#BBBBBB"))
                    .frame(width: 32, height: 32)
            }
            .accessibilityLabel("Attach file")

            TextField("Ask something…", text: $text, axis: .vertical)
                .font(.custom("IBMPlexMono", size: 15))
                .foregroundColor(Color(hex: "#EEEEEE"))
                .tint(Color(hex: "#EEEEEE"))
                .lineLimit(1...5)
                .padding(.vertical, 6)

            Button(action: { isGenerating ? onStop() : onSend() }) {
                Image(systemName: isGenerating ? "stop.fill" : "arrow.up")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundColor(Color(hex: "#1D1D1D"))
                    .frame(width: 32, height: 32)
                    .background(Circle().fill(sendDisabled ? Color(hex: "#666666") : Color(hex: "#EEEEEE")))
            }
            .disabled(sendDisabled)
            .accessibilityLabel(isGenerating ? "Stop" : "Send")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 22).fill(Color(hex: "#2A2A2A")))
    }
}
