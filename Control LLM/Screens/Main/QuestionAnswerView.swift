//
//  QuestionAnswerView.swift
//  Control LLM
//
//  One question, one answer. Plain text, left-aligned, a divider, no bubbles,
//  no running history. A single copy affordance on the answer.
//

import SwiftUI

struct QuestionAnswerView: View {
    @ObservedObject var chat: ChatSessionViewModel

    private let questionColor = Color(hex: "#BBBBBB")
    private var answerColor: Color { ColorManager.shared.redColor }   // red output text
    private let dividerColor = Color(hex: "#666666")
    private let mutedColor = Color(hex: "#666666")

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if chat.question.isEmpty && chat.answer.isEmpty && chat.errorMessage == nil {
                    Text("Ask anything.")
                        .font(.custom("IBMPlexMono", size: 15))
                        .foregroundColor(mutedColor)
                        .padding(.top, 32)
                } else {
                    if !chat.question.isEmpty {
                        Text(chat.question)
                            .font(.custom("IBMPlexMono", size: 16))
                            .foregroundColor(questionColor)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Rectangle()
                            .fill(dividerColor)
                            .frame(height: 1)
                    }

                    if let err = chat.errorMessage {
                        Text(err)
                            .font(.custom("IBMPlexMono", size: 14))
                            .foregroundColor(ColorManager.shared.redColor)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    } else if chat.answer.isEmpty && chat.isGenerating {
                        Text("thinking…")
                            .font(.custom("IBMPlexMono", size: 15))
                            .foregroundColor(mutedColor)
                    } else if !chat.answer.isEmpty {
                        Text(chat.answer)
                            .font(.custom("IBMPlexMono", size: 16))
                            .foregroundColor(answerColor)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .textSelection(.enabled)

                        Button {
                            UIPasteboard.general.string = chat.answer
                            FeedbackService.shared.playHaptic(.light)
                        } label: {
                            Image(systemName: "doc.on.doc")
                                .font(.system(size: 14))
                                .foregroundColor(mutedColor)
                        }
                        .frame(maxWidth: .infinity, alignment: .trailing)
                        .accessibilityLabel("Copy answer")
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 8)
        }
    }
}
