//
//  DottedIcons.swift
//  Control LLM
//
//  Hand-drawn icon outlines stroked with dots — same technique as DottedGear,
//  so every icon reads as "made of dots" and stays crisp at small sizes.
//

import SwiftUI

extension Shape {
    /// Strokes the shape as evenly spaced round dots along its outline.
    func dotted(_ color: Color, lineWidth: CGFloat = 2, gap: CGFloat = 2.8) -> some View {
        self.stroke(color, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round, dash: [0.1, gap]))
    }
}

/// Up arrow (send).
struct ArrowUpShape: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        let midX = rect.midX
        let top = rect.minY + rect.height * 0.14
        let bottom = rect.maxY - rect.height * 0.14
        let headW = rect.width * 0.30
        let headH = rect.height * 0.30
        // shaft
        p.move(to: CGPoint(x: midX, y: bottom))
        p.addLine(to: CGPoint(x: midX, y: top))
        // arrowhead
        p.move(to: CGPoint(x: midX - headW, y: top + headH))
        p.addLine(to: CGPoint(x: midX, y: top))
        p.addLine(to: CGPoint(x: midX + headW, y: top + headH))
        return p
    }
}

/// Paperclip (attach) — an outer "U" interlocked with an inner "∩".
struct PaperclipShape: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        let cx = rect.midX
        let oW = rect.width * 0.26          // outer half-width
        let iW = rect.width * 0.12          // inner half-width
        let oTop = rect.minY + rect.height * 0.10
        let oBot = rect.maxY - rect.height * 0.22
        let iTop = rect.minY + rect.height * 0.22
        let iBot = rect.maxY - rect.height * 0.10

        // Outer U (rounded bottom, open top)
        p.move(to: CGPoint(x: cx - oW, y: oTop))
        p.addLine(to: CGPoint(x: cx - oW, y: oBot - oW))
        p.addArc(center: CGPoint(x: cx, y: oBot - oW), radius: oW,
                 startAngle: .degrees(180), endAngle: .degrees(0), clockwise: true)
        p.addLine(to: CGPoint(x: cx + oW, y: oTop))

        // Inner ∩ (rounded top, open bottom), nested + offset down
        p.move(to: CGPoint(x: cx - iW, y: iBot))
        p.addLine(to: CGPoint(x: cx - iW, y: iTop + iW))
        p.addArc(center: CGPoint(x: cx, y: iTop + iW), radius: iW,
                 startAngle: .degrees(180), endAngle: .degrees(0), clockwise: false)
        p.addLine(to: CGPoint(x: cx + iW, y: iBot))
        return p
    }
}

/// Plus (attach / add) — two crossing lines, dots cleanly at any size.
struct PlusShape: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        let inset = min(rect.width, rect.height) * 0.14
        p.move(to: CGPoint(x: rect.midX, y: rect.minY + inset))
        p.addLine(to: CGPoint(x: rect.midX, y: rect.maxY - inset))
        p.move(to: CGPoint(x: rect.minX + inset, y: rect.midY))
        p.addLine(to: CGPoint(x: rect.maxX - inset, y: rect.midY))
        return p
    }
}

struct DottedArrowUp: View {
    var color: Color
    var size: CGFloat = 22
    var body: some View { ArrowUpShape().dotted(color).frame(width: size, height: size) }
}

struct DottedPlus: View {
    var color: Color
    var size: CGFloat = 22
    var body: some View { PlusShape().dotted(color).frame(width: size, height: size) }
}

struct DottedPaperclip: View {
    var color: Color
    var size: CGFloat = 22
    var body: some View { PaperclipShape().dotted(color).frame(width: size, height: size) }
}
