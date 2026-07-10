//
//  DottedGear.swift
//  Control LLM
//
//  A gear outline stroked with dots, to visually rhyme with the SF Symbol
//  `circle.dotted` used for the screensaver toggle. (SF Symbols has no dotted
//  gear, so we draw one.)
//

import SwiftUI

struct GearShape: Shape {
    var teeth: Int = 8
    var toothDepth: CGFloat = 0.30

    func path(in rect: CGRect) -> Path {
        var p = Path()
        let c = CGPoint(x: rect.midX, y: rect.midY)
        let rOuter = min(rect.width, rect.height) / 2
        let rInner = rOuter * (1 - toothDepth)
        let steps = teeth * 2
        for i in 0..<steps {
            let a = (CGFloat(i) / CGFloat(steps)) * 2 * .pi - .pi / 2
            let r = (i % 2 == 0) ? rOuter : rInner
            let pt = CGPoint(x: c.x + r * cos(a), y: c.y + r * sin(a))
            if i == 0 { p.move(to: pt) } else { p.addLine(to: pt) }
        }
        p.closeSubpath()

        let holeR = rOuter * 0.34
        p.addEllipse(in: CGRect(x: c.x - holeR, y: c.y - holeR, width: holeR * 2, height: holeR * 2))
        return p
    }
}

struct DottedGear: View {
    var color: Color
    var size: CGFloat = 22

    var body: some View {
        GearShape(teeth: 8, toothDepth: 0.30)
            .stroke(color, style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: [0.1, 3.0]))
            .frame(width: size, height: size)
    }
}
