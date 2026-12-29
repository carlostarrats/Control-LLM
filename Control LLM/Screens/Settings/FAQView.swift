import SwiftUI

struct FAQView: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationView {
            VStack(spacing: 0) {
                // Header with grabber
                VStack(spacing: 0) {
                    // Enhanced grab bar with larger invisible touch area
                    RoundedRectangle(cornerRadius: 3)
                        .fill(ColorManager.shared.whiteTextColor)
                        .frame(width: 50, height: 6)
                        .padding(.top, 8)
                        .padding(.bottom, 12)
                        .contentShape(Rectangle())
                        .frame(width: UIDevice.current.userInterfaceIdiom == .pad ? 120 : 80, height: UIDevice.current.userInterfaceIdiom == .pad ? 50 : 40)

                    HStack {
                        HStack(spacing: 8) {
                            DotIconView(points: DotIcons.questionCircle, color: ColorManager.shared.greyTextColor, size: 18)

                            Text(NSLocalizedString("FAQS", comment: ""))
                                .font(.custom("IBMPlexMono", size: 12))
                                .foregroundColor(ColorManager.shared.greyTextColor)
                        }
                        .padding(.leading, 20)

                        Spacer()

                        Button(action: { dismiss() }) {
                            DotIconView(points: DotIcons.xmark, color: ColorManager.shared.whiteTextColor, size: 18)
                                .frame(width: 20, height: 20)
                                .contentShape(Rectangle())
                                .frame(width: 44, height: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(PlainButtonStyle())
                        .padding(.trailing, 20)
                    }
                    .padding(.bottom, 10)
                }
                .background(Color(hex: "#1D1D1D"))
                
                // Scrollable content
                ScrollView {
                    VStack(spacing: 8) {
                        VStack(spacing: 0) {
                            ForEach(faqItems, id: \.question) { item in
                                FAQItemView(item: item)
                            }
                        }
                        .padding(.horizontal, 20)
                    }
                    .padding(.bottom, 10)
                }
                .background(Color(hex: "#1D1D1D"))
            }
            .background(Color(hex: "#1D1D1D"))
        }
        .navigationViewStyle(.stack)
    }

    private var faqItems: [FAQItem] {
        [
            FAQItem(
                question: NSLocalizedString("Chat History", comment: ""),
                answer: NSLocalizedString("Chat history is temporary. It is cleared when the app is fully closed, and questions older than 24 hours are removed.", comment: "")
            ),
            FAQItem(
                question: NSLocalizedString("Control Units", comment: ""),
                answer: NSLocalizedString("Three avatars are available in Appearance settings. Tap the circle at the top left of the chat to see yours full screen, and talk with it there (see Voice).", comment: "")
            ),
            FAQItem(
                question: NSLocalizedString("File Processing", comment: ""),
                answer: NSLocalizedString("Tap the paperclip to attach a photo or a file: PDF, text, Markdown, CSV, JSON or RTF. The app reads the text on your device, including text in photos, screenshots and scanned PDFs, and sends it to the model with your question. Send without typing to get a summary. The file stays attached for follow-up questions until you remove it.\n\nThe models read text, not pictures, and only about 2,000 words at a time. For a longer file (up to about 150 pages), each question gets the parts that best match it, with their page numbers; a summary gets parts from across the whole file. For scanned PDFs, the first 12 pages are read. Files never leave your device.", comment: "")
            ),
            FAQItem(
                question: NSLocalizedString("Getting Help", comment: ""),
                answer: NSLocalizedString("These models are not a substitute for a doctor, therapist or emergency service, and they can be wrong. If you're in crisis or thinking about harming yourself, contact your local emergency number. In the US, call or text 988 (Suicide & Crisis Lifeline). Elsewhere, findahelpline.com lists free, confidential support in your country.", comment: "")
            ),
            FAQItem(
                question: NSLocalizedString("iOS Shortcuts Integration", comment: ""),
                answer: NSLocalizedString("Actions are available as building blocks in Apple's Shortcuts app, allowing you to create automation workflows. Chain multiple messages together, set up custom voice commands with Siri, and build sequences that run in the background. Simply use the app normally - your actions are automatically suggested to Shortcuts for creating automations, all on device.", comment: "")
            ),
            FAQItem(
                question: NSLocalizedString("Language", comment: ""),
                answer: NSLocalizedString("English is the default language, though various models support multiple languages. The app automatically uses your iOS localization settings when supported. Unsupported languages will default to English. Speaking and listening use your device's language.", comment: "")
            ),
            FAQItem(
                question: NSLocalizedString("LLM Models", comment: ""),
                answer: NSLocalizedString("Multiple models are available in Settings. Each model has different strengths, so you may find one works better than another depending on your specific needs.", comment: "")
            ),
            FAQItem(
                question: NSLocalizedString("LLM Terms", comment: ""),
                answer: NSLocalizedString("LLM models within this app are subject to their respective licenses:\n\nLFM2.5 and LFM3 (Liquid AI): LFM Open License v1.0.\nQwen3.5, SmolLM3, Granite 4.2, Gemma 4: Apache 2.0.\n\nModels downloaded with earlier versions of the app (Llama 3.2, Gemma 3, Qwen 3, SmolLM2) keep their own licenses.\n\nUsers are responsible for ensuring their use of this application complies with all applicable model licenses and terms of service.\n\nFor full license details, please refer to the original model repositories found within the Credits section in Settings.", comment: "")
            ),
            FAQItem(
                question: NSLocalizedString("Privacy", comment: ""),
                answer: NSLocalizedString("This app stores all data on your device only - nothing is saved or shared, and no account exists. Your voice is turned into text on your device and never leaves it. The app goes online only to download the models you choose. To remove all data, delete the app.", comment: "")
            ),
            FAQItem(
                question: NSLocalizedString("UI Color", comment: ""),
                answer: NSLocalizedString("Two colors can be changed in Appearance settings: the question and icons, which also colors all text in Settings, and the answer.", comment: "")
            ),
            FAQItem(
                question: NSLocalizedString("Voice", comment: ""),
                answer: NSLocalizedString("Tap the wave next to the text box to speak instead of typing.\n\nOn the avatar screen, tap the wave at the bottom to talk with the model: it listens until you pause, answers out loud, then listens again. Tap the wave again to stop. Your questions and answers also appear in the chat.\n\nEverything runs on your device. For a more natural voice, download an Enhanced or Premium voice in Settings > Accessibility > Spoken Content > Voices.", comment: "")
            )
        ]
    }
}

struct FAQItem: Identifiable {
    let id = UUID()
    let question: String
    let answer: String
}

struct FAQItemView: View {
    let item: FAQItem
    @State private var isExpanded = false

    var body: some View {
        VStack(spacing: 0) {
            Button(action: {
                isExpanded.toggle()
            }) {
                HStack {
                    Text(item.question)
                        .font(.custom("IBMPlexMono", size: 16))
                        .foregroundColor(ColorManager.shared.whiteTextColor)
                        .multilineTextAlignment(.leading)
                    
                    Spacer()
                    
                    DotIconView(points: (isExpanded ? DotIcons.chevronUp : DotIcons.chevronDown), color: ColorManager.shared.whiteTextColor, size: 18)
                }
                .padding(.horizontal, 4)
                .padding(.vertical, 12)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxWidth: .infinity)
            
            // Answer content (shown when expanded)
            if isExpanded {
                VStack(alignment: .leading, spacing: 0) {
                    Text(item.answer)
                        .font(.custom("IBMPlexMono", size: 14))
                        .foregroundColor(ColorManager.shared.greyTextColor)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 4)
                        .padding(.bottom, 12)
                }
            }
            
            // Horizontal line under the item
            Rectangle()
                .fill(Color(hex: "#333333"))
                .frame(height: 1)
        }
    }
}


