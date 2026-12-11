//
//  QuestionAnswerView.swift
//  Control LLM
//
//  One question, one answer. Plain text, left-aligned, a divider, no bubbles,
//  no running history. Colors come from ColorManager so theme changes apply.
//

import SwiftUI

struct QuestionAnswerView: View {
    @ObservedObject var chat: ChatSessionViewModel
    @EnvironmentObject var colorManager: ColorManager

    private var questionColor: Color { colorManager.greyTextColor }
    private var answerColor: Color { colorManager.redColor }
    private var dividerColor: Color { colorManager.greyTextColor.opacity(0.4) }
    private var mutedColor: Color { colorManager.greyTextColor.opacity(0.55) }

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

                    if chat.answer.isEmpty && chat.isGenerating && chat.errorMessage == nil {
                        Text("thinking…")
                            .font(.custom("IBMPlexMono", size: 15))
                            .foregroundColor(mutedColor)
                    }

                    // An error can follow a partial answer (e.g. cut off at the
                    // length limit), so show both.
                    if !chat.answer.isEmpty {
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

                    if let err = chat.errorMessage {
                        Text(err)
                            .font(.custom("IBMPlexMono", size: 14))
                            .foregroundColor(answerColor)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 8)
        }
    }
}
