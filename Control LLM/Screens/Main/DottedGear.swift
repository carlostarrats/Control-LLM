//
//  DottedGear.swift
//  Control LLM
//
//  The settings gear. Its dots are defined in DottedIcons.swift with the other
//  icons so they share one dot size.
//

import SwiftUI

struct DottedGear: View {
    var color: Color
    var size: CGFloat = 22

    var body: some View {
        DotIconView(points: DotIcons.gear, color: color, size: size)
    }
}
