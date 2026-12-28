import SwiftUI

// MARK: - Dynamic Color Extensions
extension Color {
    // Dynamic colors that can be customized through appearance settings
    static var dynamicRed: Color {
        ColorManager.shared.redColor
    }
    
    
    
}

// MARK: - Color Replacement Helper
struct DynamicColorReplacer {
    // Helper to replace hardcoded colors with dynamic ones
    static func replaceColors() {
        // This will trigger a UI refresh when colors change
        ColorManager.shared.refreshColors()
    }
}

// MARK: - Large screens

extension View {
    /// Keeps a page to a readable column on iPad (phones are narrower than
    /// `maxWidth`, so nothing changes there), with the page color filling the
    /// sides.
    func pageColumn(maxWidth: CGFloat = 640, background: Color = Color(hex: "#1D1D1D")) -> some View {
        ZStack {
            background.ignoresSafeArea()
            self.frame(maxWidth: maxWidth)
        }
    }
}

extension View {
    /// A page opened from Settings: a real sheet that follows the finger when
    /// dragged down from anywhere at the top, like Settings itself. Each page
    /// draws its own grab bar, so the system one is hidden.
    func settingsPage() -> some View {
        pageColumn()
            // iPad: a large sheet, not a small card the size of Settings.
            .presentationSizing(.page)
            .presentationDragIndicator(.hidden)
            .presentationBackground(Color(hex: "#1D1D1D"))
    }
}
