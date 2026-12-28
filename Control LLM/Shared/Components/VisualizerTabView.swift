import SwiftUI

/// The avatar chosen in Settings > Appearance. While the phone is speaking in
/// a voice conversation, the avatar turns clearly whiter and eases back
/// after (TARS through its shader, the others with a brightness lift).
struct VisualizerTabView: View {
    var hueShift: Double = 0.0
    var saturationLevel: Double = 1.0
    var brightnessLevel: Double = 1.0
    var speaking = false

    @ObservedObject private var visualizerState = VisualizerStateManager.shared

    var body: some View {
        ZStack {
            switch visualizerState.selectedVisualizerType {
            case .liquid:
                CentralVisualizerView(hueShift: hueShift, saturationLevel: saturationLevel,
                                      brightnessLevel: brightnessLevel)
                    .brightness(speaking ? 0.22 : 0)
            case .particle:
                ParticleVisualizerView()
                    .brightness(speaking ? 0.4 : 0)
            case .flowing:
                FlowingLiquidView(speaking: speaking)
            }
        }
        .animation(.easeInOut(duration: 0.6), value: speaking)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .offset(y: visualizerState.selectedVisualizerType == .liquid ? 0 : -15) // TARS and WOPR move up 15pt
        .allowsHitTesting(false)
    }
}
