//
//  DisclaimerView.swift
//  Control LLM
//
//  The one-time disclaimer shown on first run, after setup, with
//  faint pixels drifting up behind it. "I Understand" records it in
//  `hasSeenOnboarding` so it never shows again.
//

import SwiftUI

struct DisclaimerView: View {
    var onAccept: () -> Void
    @State private var isBlinking = false

    private var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }
    private let ink = Color(hex: "#141414")

    var body: some View {
        ZStack {
            ColorManager.shared.redColor.ignoresSafeArea()
            FloatingPixels(color: ink).ignoresSafeArea()

            VStack(alignment: .leading, spacing: 0) {
                // The text scrolls if it doesn't fit (small phones, French,
                // larger text sizes); the button stays at the bottom.
                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(NSLocalizedString("DISCLAIMER", comment: ""))
                            .font(.custom("IBMPlexMono-Bold", size: isPad ? 20 : 16))
                            .foregroundColor(ink)
                            .opacity(isBlinking ? 0.3 : 1.0)
                            .padding(.top, 70)
                            .onAppear {
                                withAnimation(.easeInOut(duration: 0.8).repeatForever(autoreverses: true)) { isBlinking = true }
                            }

                        Spacer().frame(height: isPad ? 100 : 64)

                        Text(NSLocalizedString("This app uses AI models that may generate incorrect, inappropriate, or misleading content. Do not rely on AI-generated content for legal, financial, or medical advice. This software is provided \"as is\" without warranties. For personal use only.", comment: ""))
                            .font(.custom("IBMPlexMono", size: isPad ? 18 : 16))
                            .fontWeight(.medium)
                            .foregroundColor(ink)
                            .lineSpacing(4)
                            .fixedSize(horizontal: false, vertical: true)

                        Spacer().frame(height: 40)

                        Text(NSLocalizedString("Everything stays on your device. Chats last only until you close the app, nothing is shared, and there's no account. The app goes online only to download the models you choose.", comment: ""))
                            .font(.custom("IBMPlexMono-Bold", size: isPad ? 18 : 14))
                            .foregroundColor(ink)
                            .lineSpacing(7)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.bottom, 24)
                }

                Button(action: onAccept) {
                    Text(NSLocalizedString("I Understand", comment: ""))
                        .font(.custom("IBMPlexMono", size: isPad ? 18 : 16))
                        .fontWeight(.medium)
                        .foregroundColor(ink)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 16)
                        .background(ink.opacity(0.1))
                        .overlay(RoundedRectangle(cornerRadius: 4).stroke(ink, lineWidth: 2))
                        .cornerRadius(4)
                }
                .buttonStyle(.plain)
                .padding(.top, 16)
                .padding(.bottom, 40)
            }
            .frame(maxWidth: isPad ? 600 : 280)
            .frame(maxWidth: .infinity)
        }
    }
}

/// Small squares drifting slowly upward with a gentle sway, faint enough to
/// sit behind text. Positions are a function of time, so it loops seamlessly.
struct FloatingPixels: View {
    var color: Color
    var count = 70

    private struct Dot { let x, y, size, speed, sway, phase, opacity: Double }
    private static let dots: [Dot] = {
        var rng = SeededRandom(seed: 21)
        return (0..<70).map { _ in
            Dot(x: rng.next(in: 0...1), y: rng.next(in: 0...1), size: rng.next(in: 2...4.5).rounded(),
                speed: rng.next(in: 0.008...0.025), sway: rng.next(in: 4...14),
                phase: rng.next(in: 0...(2 * .pi)), opacity: rng.next(in: 0.06...0.16))
        }
    }()

    @State private var start = Date()

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { context in
            let t = context.date.timeIntervalSince(start)
            Canvas { ctx, size in
                for d in Self.dots.prefix(count) {
                    var y = (d.y - t * d.speed).truncatingRemainder(dividingBy: 1)
                    if y < 0 { y += 1 }
                    let px = d.x * size.width + sin(t * 0.4 + d.phase) * d.sway
                    let py = y * (size.height + 20) - 10
                    // Fade in and out near the top and bottom edges.
                    let edge = min(1, min(y, 1 - y) / 0.12)
                    ctx.fill(Path(CGRect(x: px, y: py, width: d.size, height: d.size)),
                             with: .color(color.opacity(d.opacity * edge)))
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// What opens after setup and on every launch: the disclaimer until it's
/// accepted, then straight to the chat.
struct FirstOpenFlow: View {
    @AppStorage("hasSeenOnboarding") private var accepted = false

    var body: some View {
        if accepted {
            RootChatView()
                .environmentObject(ColorManager.shared)
                .onAppear { ColorManager.shared.refreshColors() }
                .transition(.opacity)
        } else {
            DisclaimerView { withAnimation(.easeInOut(duration: 0.4)) { accepted = true } }
                .transition(.opacity)
        }
    }
}

/// Small repeatable random numbers, so the pixels sit the same way every time.
struct SeededRandom {
    private var state: UInt64
    init(seed: UInt64) { state = seed &* 0x9E3779B97F4A7C15 | 1 }
    mutating func next(in range: ClosedRange<Double>) -> Double {
        state ^= state << 13; state ^= state >> 7; state ^= state << 17
        return range.lowerBound + Double(state % 1_000_000) / 1_000_000 * (range.upperBound - range.lowerBound)
    }
}
