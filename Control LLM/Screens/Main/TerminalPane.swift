//
//  TerminalPane.swift
//  Control LLM
//
//  A bordered TUI "box" with its label notched into the top border,
//  GDB-dashboard style: ┌─ LABEL ─────────┐
//

import SwiftUI

struct TerminalPane<Content: View>: View {
    let label: String
    var accent: Color
    var background: Color
    private let content: Content

    init(_ label: String, accent: Color, background: Color, @ViewBuilder content: () -> Content) {
        self.label = label
        self.accent = accent
        self.background = background
        self.content = content()
    }

    var body: some View {
        content
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .padding(EdgeInsets(top: 14, leading: 12, bottom: 12, trailing: 12))
            .overlay(
                RoundedRectangle(cornerRadius: 3)
                    .stroke(accent.opacity(0.40), lineWidth: 1)
            )
            .overlay(alignment: .topLeading) {
                Text(label)
                    .font(.custom("IBMPlexMono", size: 11))
                    .tracking(2)
                    .foregroundColor(accent)
                    .padding(.horizontal, 5)
                    .background(background)
                    .offset(x: 10, y: -7)
            }
    }
}
