//
//  ThinkingIndicator.swift
//  Control LLM
//
//  Shown under the question until the first words of the answer arrive: a row
//  of dotted blocks with a sweep running left to right, then "thinking…".
//  Some models reason before answering and the app hides that, so the wait
//  can run past a minute: after a few seconds the time waited is added
//  ("thinking… 12 s"), so it's clear the device is still working.
//

import SwiftUI

struct ThinkingIndicator: View {
    var color: Color
    /// When the question was sent. Counting from it (not from when this view
    /// appeared) keeps the time right after flipping pages and back.
    var since: Date

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// The time waited shows from this many seconds on.
    private let showTimeAfter = 5.0

    var body: some View {
        TimelineView(.animation(minimumInterval: reduceMotion ? 1 : 1 / 30, paused: false)) { context in
            let elapsed = max(0, context.date.timeIntervalSince(since))
            HStack(spacing: 10) {
                bar(at: elapsed)
                Text(NSLocalizedString("thinking…", comment: "") + secondsLabel(elapsed))
                    .font(.custom("IBMPlexMono", size: 15))
                    .foregroundColor(color)
                    .monospacedDigit()
            }
            .frame(minHeight: 24)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(NSLocalizedString("thinking…", comment: ""))
    }

    private func secondsLabel(_ elapsed: TimeInterval) -> String {
        guard elapsed >= showTimeAfter else { return "" }
        let format = NSLocalizedString("%lld s waited", comment: "Seconds waited for an answer, after \"thinking…\"")
        return " " + String(format: format, Int64(elapsed))
    }

    /// Drawn as shapes, not the ░ ▒ ▓ characters: in text the row wobbled
    /// up and down. Each block is a halftone like those characters in IBM Plex
    /// Mono (the loading screen's bar): small dots at rest (░), and a sweep
    /// that grows them to large dots (▓) and back, left to right.
    private func bar(at t: TimeInterval) -> some View {
        let cells = 7
        let cellW: CGFloat = 7, cellH: CGFloat = 13, gap: CGFloat = 1
        // Dot grid inside a block: rows alternate offset, like the glyphs.
        let cols = 3, rows = 7
        let pitchX = cellW / CGFloat(cols), pitchY = cellH / CGFloat(rows)
        // Dot radius for ░ (rest), then the sweep's head and tail.
        let rest: CGFloat = 0.38
        let sweep: [CGFloat] = [1.0, 0.75, 0.55]
        // 10 steps a second; the head runs past the end so there's a pause.
        let head = reduceMotion ? -10 : Int(t * 10) % (cells + 4)
        return Canvas { ctx, _ in
            for i in 0..<cells {
                let x0 = CGFloat(i) * (cellW + gap)
                let behind = head - i
                let r = sweep.indices.contains(behind) ? sweep[behind] : rest
                for row in 0..<rows {
                    let shift = row % 2 == 0 ? pitchX / 4 : pitchX * 3 / 4
                    for col in 0..<cols {
                        let cx = x0 + CGFloat(col) * pitchX + shift
                        let cy = (CGFloat(row) + 0.5) * pitchY
                        ctx.fill(Path(ellipseIn: CGRect(x: cx - r, y: cy - r, width: 2 * r, height: 2 * r)),
                                 with: .color(color))
                    }
                }
            }
        }
        .frame(width: CGFloat(cells) * (cellW + gap) - gap, height: cellH)
    }
}
