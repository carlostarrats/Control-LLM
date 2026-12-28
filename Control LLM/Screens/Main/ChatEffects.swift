//
//  ChatEffects.swift
//  Control LLM
//
//  The chat page's text effects: a bend under the finger and a pixel smear
//  when pulling past a page's end or flipping pages. Shaders are in
//  Shared/Shaders/ChatTextShaders.metal. Both are skipped with Reduce Motion.
//

import SwiftUI
import UIKit

/// The smear a page flip applies, passed down to the page so the effect is
/// drawn on the page's text rather than on the scroll view around it.
struct PageSmear: Equatable {
    var amount: CGFloat = 0
    var direction: CGFloat = 1
}

extension EnvironmentValues {
    @Entry var pageSmear = PageSmear()
}

/// The page flip: slides the page, fades it and drives its smear. Animatable
/// so the smear follows the slide frame by frame.
struct PageMotion: ViewModifier, Animatable {
    var progress: CGFloat
    var offset: CGFloat
    var direction: CGFloat
    /// The outgoing page fades out in the first third of the move, so the two
    /// pages never visibly overlap.
    var leaving = false

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(progress, offset) }
        set { progress = newValue.first; offset = newValue.second }
    }

    func body(content: Content) -> some View {
        content
            .offset(y: offset)
            .opacity(leaving ? max(0, 1 - Double(progress) * 3) : 1 - Double(progress))
            .environment(\.pageSmear, PageSmear(amount: progress, direction: direction))
    }
}

/// Both effects switch on together and stay on for a whole gesture (at zero
/// strength they draw the text as is): turning a shader on and off mid-gesture
/// makes SwiftUI rebuild the layer, which shows as a stutter. TouchBendLayer
/// decides when they're on.
struct ChatTextEffects: ViewModifier {
    var touch: CGPoint
    var bend: CGFloat
    var smear: CGFloat
    var direction: CGFloat
    var enabled: Bool

    func body(content: Content) -> some View {
        content
            .distortionEffect(
                ShaderLibrary.controlBend(.float2(touch), .float(bend), .float(130)),
                maxSampleOffset: CGSize(width: 16, height: 16),
                isEnabled: enabled)
            .layerEffect(
                ShaderLibrary.controlSmear(.float(smear), .float(direction)),
                maxSampleOffset: CGSize(width: 8, height: 110),
                isEnabled: enabled)
    }
}

/// Reports where a finger is on the view (nil when it lifts), without getting
/// in the way of scrolling or buttons: it recognizes alongside every other
/// gesture and never cancels touches.
struct TouchPointGesture: UIGestureRecognizerRepresentable {
    var onChange: (CGPoint?) -> Void

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UILongPressGestureRecognizer {
        let g = UILongPressGestureRecognizer()
        g.minimumPressDuration = 0
        g.allowableMovement = .greatestFiniteMagnitude
        g.cancelsTouchesInView = false
        g.delaysTouchesBegan = false
        g.delaysTouchesEnded = false
        g.delegate = context.coordinator
        return g
    }

    func handleUIGestureRecognizerAction(_ recognizer: UILongPressGestureRecognizer, context: Context) {
        switch recognizer.state {
        case .began, .changed: onChange(context.converter.localLocation)
        default: onChange(nil)
        }
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizer(_ g: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
    }
}
