//
//  DottedIcons.swift
//  Control LLM
//
//  Every icon is a set of dots drawn at one diameter. Dots are placed per
//  segment so each corner gets a dot and the dots in between are spaced
//  evenly, instead of a stroke dash pattern that drifts around the outline and
//  leaves uneven corners. Coordinates are on a 22-point canvas and scale with
//  the icon's size. Rules for adding icons: docs/design/dot-icons.md.
//

import SwiftUI

enum DotIcon {
    /// Canvas the coordinates are written on.
    static let canvas: CGFloat = 22
    /// Dot diameter on that canvas. Shared by every icon so all dots match.
    static let dot: CGFloat = 1.9
    /// Target distance between dot centers.
    static let pitch: CGFloat = 3
}

/// Builds dot positions from lines and arcs.
struct DotPath {
    private(set) var points: [CGPoint] = []

    mutating func line(_ a: CGPoint, _ b: CGPoint, pitch: CGFloat = DotIcon.pitch) {
        let len = hypot(b.x - a.x, b.y - a.y)
        let n = max(1, Int((len / pitch).rounded()))
        for i in 0...n {
            let t = CGFloat(i) / CGFloat(n)
            add(CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t))
        }
    }

    /// Angles in degrees, 0 = right, 90 = down (screen coordinates).
    mutating func arc(center c: CGPoint, radius r: CGFloat, from a0: CGFloat, to a1: CGFloat,
                      pitch: CGFloat = DotIcon.pitch) {
        let sweep = (a1 - a0) * .pi / 180
        let n = max(1, Int((abs(sweep) * r / pitch).rounded()))
        for i in 0...n {
            let a = a0 * .pi / 180 + sweep * CGFloat(i) / CGFloat(n)
            add(CGPoint(x: c.x + r * cos(a), y: c.y + r * sin(a)))
        }
    }

    /// `count` dots evenly around a full circle, the first at `start` degrees.
    mutating func ring(center c: CGPoint, radius r: CGFloat, count: Int, start: CGFloat = -90) {
        for i in 0..<count {
            let a = (start + 360 * CGFloat(i) / CGFloat(count)) * .pi / 180
            add(CGPoint(x: c.x + r * cos(a), y: c.y + r * sin(a)))
        }
    }

    /// A sine wave from x0 to x1 around `y`, dots evenly spaced along its
    /// length (not its width), so the slopes don't look sparser than the peaks.
    mutating func wave(from x0: CGFloat, to x1: CGFloat, y: CGFloat, amplitude: CGFloat,
                       periods: CGFloat, pitch: CGFloat = DotIcon.pitch) {
        let samples = 2000
        var pts: [CGPoint] = []
        var length: [CGFloat] = [0]
        for i in 0...samples {
            let t = CGFloat(i) / CGFloat(samples)
            let p = CGPoint(x: x0 + (x1 - x0) * t, y: y - amplitude * sin(2 * .pi * periods * t))
            if let last = pts.last { length.append(length.last! + hypot(p.x - last.x, p.y - last.y)) }
            pts.append(p)
        }
        let total = length.last!
        let n = max(1, Int((total / pitch).rounded()))
        var j = 0
        for k in 0...n {
            let target = total * CGFloat(k) / CGFloat(n)
            while j < length.count - 1 && length[j + 1] < target { j += 1 }
            add(pts[j])
        }
    }

    /// A single dot.
    mutating func dot(_ p: CGPoint) { add(p) }

    /// Rotates every dot so far around the canvas center.
    mutating func rotate(_ degrees: CGFloat) {
        let a = degrees * .pi / 180
        let c = DotIcon.canvas / 2
        points = points.map {
            let x = $0.x - c, y = $0.y - c
            return CGPoint(x: c + x * cos(a) - y * sin(a), y: c + x * sin(a) + y * cos(a))
        }
    }

    /// Skips a dot that lands on one already placed (shared corners).
    private mutating func add(_ p: CGPoint) {
        if points.contains(where: { hypot($0.x - p.x, $0.y - p.y) < DotIcon.pitch * 0.45 }) { return }
        points.append(p)
    }
}

/// Draws a set of dots at the shared diameter.
struct DotIconView: View {
    let points: [CGPoint]
    var color: Color
    var size: CGFloat = 22

    var body: some View {
        Canvas { ctx, canvasSize in
            let s = canvasSize.width / DotIcon.canvas
            let d = DotIcon.dot * s
            for p in points {
                let rect = CGRect(x: p.x * s - d / 2, y: p.y * s - d / 2, width: d, height: d)
                ctx.fill(Path(ellipseIn: rect), with: .color(color))
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

// MARK: - Icon shapes

enum DotIcons {
    static let c = CGPoint(x: 11, y: 11)

    /// Screensaver: a plain ring.
    static let circle: [CGPoint] = {
        var p = DotPath()
        p.ring(center: c, radius: 9, count: 18)
        return p.points
    }()

    /// Settings: 6 identical teeth, each built the same way and rotated into
    /// place, around a 6-dot hole set between the teeth.
    static let gear: [CGPoint] = {
        let teeth = 6
        let rOuter: CGFloat = 10, rRoot: CGFloat = 7
        let topHalf: CGFloat = 9, rootHalf: CGFloat = 20   // degrees from the tooth's center line
        let period = 360 / CGFloat(teeth)
        func pt(_ r: CGFloat, _ deg: CGFloat) -> CGPoint {
            let a = deg * .pi / 180
            return CGPoint(x: c.x + r * cos(a), y: c.y + r * sin(a))
        }
        var p = DotPath()
        for i in 0..<teeth {
            let mid = -90 + period * CGFloat(i)
            p.line(pt(rRoot, mid - rootHalf), pt(rOuter, mid - topHalf))
            p.arc(center: c, radius: rOuter, from: mid - topHalf, to: mid + topHalf)
            p.line(pt(rOuter, mid + topHalf), pt(rRoot, mid + rootHalf))
            p.arc(center: c, radius: rRoot, from: mid + rootHalf, to: mid + period - rootHalf)
        }
        p.ring(center: c, radius: 2.8, count: teeth, start: -90 + period / 2)
        return p.points
    }()

    /// Attach: three straight runs joined by two round bends, leaning right.
    static let paperclip: [CGPoint] = {
        var p = DotPath()
        p.line(CGPoint(x: 11, y: 7), CGPoint(x: 11, y: 15))
        p.arc(center: CGPoint(x: 13.5, y: 15), radius: 2.5, from: 180, to: 0)
        p.line(CGPoint(x: 16, y: 15), CGPoint(x: 16, y: 6))
        p.arc(center: CGPoint(x: 11, y: 6), radius: 5, from: 0, to: -180)
        p.line(CGPoint(x: 6, y: 6), CGPoint(x: 6, y: 16))
        p.rotate(40)
        return p.points
    }()

    /// Send: a straight shaft with a 45° head.
    static let arrowUp: [CGPoint] = {
        var p = DotPath()
        p.line(CGPoint(x: 11, y: 3), CGPoint(x: 11, y: 19))
        p.line(CGPoint(x: 5, y: 9), CGPoint(x: 11, y: 3))
        p.line(CGPoint(x: 11, y: 3), CGPoint(x: 17, y: 9))
        return p.points
    }()

    /// Stop: a square.
    static let stop: [CGPoint] = {
        var p = DotPath()
        let a: CGFloat = 6.5, b: CGFloat = 15.5
        p.line(CGPoint(x: a, y: a), CGPoint(x: b, y: a))
        p.line(CGPoint(x: b, y: a), CGPoint(x: b, y: b))
        p.line(CGPoint(x: b, y: b), CGPoint(x: a, y: b))
        p.line(CGPoint(x: a, y: b), CGPoint(x: a, y: a))
        return p.points
    }()

    /// Copy: a front square and the visible corner of the one behind it, all
    /// on one 3-point grid.
    static let copy: [CGPoint] = {
        var p = DotPath()
        // front
        p.line(CGPoint(x: 8, y: 8), CGPoint(x: 20, y: 8))
        p.line(CGPoint(x: 20, y: 8), CGPoint(x: 20, y: 20))
        p.line(CGPoint(x: 20, y: 20), CGPoint(x: 8, y: 20))
        p.line(CGPoint(x: 8, y: 20), CGPoint(x: 8, y: 8))
        // back, only the part that shows
        p.line(CGPoint(x: 14, y: 5), CGPoint(x: 14, y: 2))
        p.line(CGPoint(x: 14, y: 2), CGPoint(x: 2, y: 2))
        p.line(CGPoint(x: 2, y: 2), CGPoint(x: 2, y: 14))
        p.line(CGPoint(x: 2, y: 14), CGPoint(x: 5, y: 14))
        return p.points
    }()

    // MARK: Settings

    private static func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }

    private static func square(_ p: inout DotPath, _ a: CGFloat, _ b: CGFloat) {
        p.line(pt(a, a), pt(b, a)); p.line(pt(b, a), pt(b, b))
        p.line(pt(b, b), pt(a, b)); p.line(pt(a, b), pt(a, a))
    }

    static let chevronRight: [CGPoint] = {
        var p = DotPath(); p.line(pt(8, 5), pt(14, 11)); p.line(pt(14, 11), pt(8, 17)); return p.points
    }()

    static let chevronDown: [CGPoint] = {
        var p = DotPath(); p.line(pt(5, 8), pt(11, 14)); p.line(pt(11, 14), pt(17, 8)); return p.points
    }()

    static let chevronUp: [CGPoint] = {
        var p = DotPath(); p.line(pt(5, 14), pt(11, 8)); p.line(pt(11, 8), pt(17, 14)); return p.points
    }()

    /// Close.
    static let xmark: [CGPoint] = {
        var p = DotPath(); p.line(pt(5, 5), pt(17, 17)); p.line(pt(17, 5), pt(5, 17)); return p.points
    }()

    static let checkmark: [CGPoint] = {
        var p = DotPath(); p.line(pt(3, 12), pt(8, 17)); p.line(pt(8, 17), pt(19, 6)); return p.points
    }()

    /// Report: a flag on a pole.
    static let flag: [CGPoint] = {
        var p = DotPath()
        p.line(pt(5, 3), pt(5, 20))
        p.line(pt(5, 4), pt(17, 4)); p.line(pt(17, 4), pt(13, 8.5)); p.line(pt(13, 8.5), pt(17, 13)); p.line(pt(17, 13), pt(5, 13))
        return p.points
    }()

    /// External link.
    static let arrowUpRight: [CGPoint] = {
        var p = DotPath()
        p.line(pt(5, 17), pt(17, 5)); p.line(pt(8, 5), pt(17, 5)); p.line(pt(17, 5), pt(17, 14))
        return p.points
    }()

    /// Models: a terminal window with a prompt.
    static let terminal: [CGPoint] = {
        var p = DotPath()
        p.line(pt(2, 4), pt(20, 4)); p.line(pt(20, 4), pt(20, 18))
        p.line(pt(20, 18), pt(2, 18)); p.line(pt(2, 18), pt(2, 4))
        p.line(pt(6, 8), pt(9, 11)); p.line(pt(9, 11), pt(6, 14))
        p.line(pt(11, 14), pt(14, 14))
        return p.points
    }()

    /// Appearance: an eye, two arcs and a pupil.
    static let eye: [CGPoint] = {
        var p = DotPath()
        let r: CGFloat = 9.75, sweep: CGFloat = 22.6
        p.arc(center: pt(11, 14.75), radius: r, from: 180 + sweep, to: 360 - sweep)
        p.arc(center: pt(11, 7.25), radius: r, from: sweep, to: 180 - sweep)
        p.ring(center: c, radius: 2.6, count: 6)
        return p.points
    }()

    /// FAQ: a question mark in a ring.
    static let questionCircle: [CGPoint] = {
        var p = DotPath()
        p.ring(center: c, radius: 9, count: 18)
        p.arc(center: pt(11, 8.5), radius: 2.8, from: 180, to: 360)
        p.arc(center: pt(11, 8.5), radius: 2.8, from: 0, to: 60)
        p.line(pt(12.4, 10.9), pt(11, 13))
        p.dot(pt(11, 16))
        return p.points
    }()

    /// Credits: a page with lines of text.
    static let page: [CGPoint] = {
        var p = DotPath()
        p.line(pt(5, 2), pt(17, 2)); p.line(pt(17, 2), pt(17, 20))
        p.line(pt(17, 20), pt(5, 20)); p.line(pt(5, 20), pt(5, 2))
        // Two short lines set between the border's dot columns, so the page
        // doesn't read as a grid.
        p.line(pt(9, 8), pt(13, 8)); p.line(pt(9, 13), pt(13, 13))
        return p.points
    }()

    /// App Icons: an icon tile (square with cut corners) holding a small ring.
    static let appIcon: [CGPoint] = {
        var p = DotPath()
        p.line(pt(6, 2), pt(16, 2)); p.line(pt(20, 6), pt(20, 16))
        p.line(pt(16, 20), pt(6, 20)); p.line(pt(2, 16), pt(2, 6))
        p.line(pt(16, 2), pt(20, 6)); p.line(pt(20, 16), pt(16, 20))
        p.line(pt(6, 20), pt(2, 16)); p.line(pt(2, 6), pt(6, 2))
        p.ring(center: c, radius: 4.2, count: 9)
        return p.points
    }()

    /// Manage models: three list rows with a bullet each.
    static let list: [CGPoint] = {
        var p = DotPath()
        for y: CGFloat in [5, 11, 17] {
            p.dot(pt(3, y))
            p.line(pt(8, y), pt(19, y))
        }
        return p.points
    }()

    /// Download: an arrow into a square.
    static let download: [CGPoint] = {
        var p = DotPath()
        square(&p, 2, 20)
        p.line(pt(11, 6), pt(11, 15)); p.line(pt(7, 11), pt(11, 15)); p.line(pt(11, 15), pt(15, 11))
        return p.points
    }()

    /// Downloading (tap to stop): a square around a filled center.
    static let downloading: [CGPoint] = {
        var p = DotPath()
        square(&p, 2, 20)
        square(&p, 8, 14)
        p.dot(c)
        return p.points
    }()

    /// Queued: a square around clock hands.
    static let queued: [CGPoint] = {
        var p = DotPath()
        square(&p, 2, 20)
        p.line(pt(11, 11), pt(11, 6)); p.line(pt(11, 11), pt(15, 11))
        return p.points
    }()

    static let checkbox: [CGPoint] = {
        var p = DotPath(); square(&p, 2, 20); return p.points
    }()

    static let checkboxChecked: [CGPoint] = {
        var p = DotPath()
        square(&p, 2, 20)
        p.line(pt(6, 11), pt(9, 14)); p.line(pt(9, 14), pt(16, 7))
        return p.points
    }()

    // MARK: Avatars

    /// MYCROFT (liquid blob): a ring around a small core.
    static let avatarLiquid: [CGPoint] = {
        var p = DotPath()
        p.ring(center: c, radius: 8.5, count: 18)
        p.ring(center: c, radius: 3, count: 6)
        return p.points
    }()

    /// WOPR (particles): a 4×4 grid of lights.
    static let avatarParticle: [CGPoint] = {
        var p = DotPath()
        for x: CGFloat in [5, 9, 13, 17] { for y: CGFloat in [5, 9, 13, 17] { p.dot(pt(x, y)) } }
        return p.points
    }()

    /// TARS (flowing): four tall slabs.
    static let avatarFlowing: [CGPoint] = {
        var p = DotPath()
        for x: CGFloat in [5, 9, 13, 17] { p.line(pt(x, 4), pt(x, 18)) }
        return p.points
    }()

    /// Voice: a wave, one and a half periods. Used for both dictation in the
    /// text box and talking on the avatar screen, so "wave" always means voice.
    static let wave: [CGPoint] = {
        var p = DotPath()
        p.wave(from: 2, to: 20, y: 11, amplitude: 4.5, periods: 1.5)
        return p.points
    }()
}
