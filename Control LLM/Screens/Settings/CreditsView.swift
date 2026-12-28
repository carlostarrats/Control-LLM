import SwiftUI

struct CreditsView: View {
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
                    
                    // Header
                    HStack {
                        HStack(spacing: 8) {
                            DotIconView(points: DotIcons.page, color: ColorManager.shared.greyTextColor, size: 18)
                            
                            Text(NSLocalizedString("CREDITS", comment: ""))
                                .font(.custom("IBMPlexMono", size: 12))
                                .foregroundColor(ColorManager.shared.greyTextColor)
                        }
                        .padding(.leading, 20)
                        
                        Spacer()

                        Button(action: {
                            dismiss()
                        }) {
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
                        // Credits list
                        VStack(spacing: 0) {
                            ForEach(creditsItems, id: \.title) { item in
                                CreditsItemView(item: item)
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
    
    private var creditsItems: [CreditsItem] {
        [
            CreditsItem(title: "Gemma 4", url: "https://huggingface.co/ggml-org/gemma-4-E2B-it-GGUF"),
            CreditsItem(title: "Granite 4.2", url: "https://huggingface.co/ibm-granite/granite-4.2-3b-GGUF"),
            CreditsItem(title: "IBM Plex Mono", url: "https://github.com/IBM/plex?tab=readme-ov-file"),
            CreditsItem(title: "LFM2.5 1.2B", url: "https://huggingface.co/LiquidAI/LFM2.5-1.2B-Instruct-GGUF"),
            CreditsItem(title: "LFM2.5 2.6B", url: "https://huggingface.co/LiquidAI/LFM2.5-2.6B-GGUF"),
            CreditsItem(title: "LFM3", url: "https://huggingface.co/LiquidAI/LFM3-1.7B-GGUF"),
            CreditsItem(title: "Liquid (avatar animation)", url: "https://github.com/maustinstar/liquid"),
            CreditsItem(title: "LLaMA.cpp", url: "https://github.com/ggml-org/llama.cpp"),
            CreditsItem(title: "Qwen3.5", url: "https://huggingface.co/unsloth/Qwen3.5-2B-GGUF"),
            CreditsItem(title: "SmolLM3", url: "https://huggingface.co/ggml-org/SmolLM3-3B-GGUF")
        ]
    }
}

struct CreditsItem: Identifiable {
    let id = UUID()
    let title: String
    let url: String?
}

struct CreditsItemView: View {
    let item: CreditsItem
    
    var body: some View {
        VStack(spacing: 0) {
            Button(action: {
                if let url = item.url, let urlObject = URL(string: url) {
                    UIApplication.shared.open(urlObject)
                }
            }) {
                HStack {
                    Text(item.title)
                        .font(.custom("IBMPlexMono", size: 16))
                        .foregroundColor(ColorManager.shared.whiteTextColor)
                        .multilineTextAlignment(.leading)
                    
                    Spacer()
                    
                    DotIconView(points: DotIcons.arrowUpRight, color: ColorManager.shared.whiteTextColor, size: 18)
                }
                .padding(.horizontal, 4)
                .padding(.vertical, 12)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxWidth: .infinity)
            
            // Horizontal line under the item
            Rectangle()
                .fill(Color(hex: "#333333"))
                .frame(height: 1)
        }
    }
} 