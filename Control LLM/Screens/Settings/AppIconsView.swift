import SwiftUI
import UIKit

/// Settings > App Icons: pick one of 12 home screen icons, 3 per row.
/// Classic is the app's main icon; the other 11 are alternate icons in the
/// asset catalog named "AppIcon-<name>" (ASSETCATALOG_COMPILER_INCLUDE_ALL_APPICON_ASSETS
/// puts them in the app). Previews are small "IconPreview-<name>" images, since
/// app icon sets can't be loaded as images.
struct AppIconsView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var selected: String? = UIApplication.shared.alternateIconName
    @State private var changing = false

    struct Choice: Identifiable {
        let key: String          // preview and alternate icon suffix
        let title: String
        var id: String { key }
        /// nil means the main icon.
        var iconName: String? { key == "Classic" ? nil : "AppIcon-\(key)" }
    }

    // Order is mixed so no two neighbors share a background color.
    static let choices: [Choice] = [
        Choice(key: "Classic", title: "Classic"),
        Choice(key: "Night", title: "Night"),
        Choice(key: "Paper", title: "Paper"),
        Choice(key: "Pixel", title: "Pixel"),
        Choice(key: "Halftone", title: "Halftone"),
        Choice(key: "Smear", title: "Smear"),
        Choice(key: "Glitch", title: "Glitch"),
        Choice(key: "Scanline", title: "Scanline"),
        Choice(key: "Amber", title: "Amber"),
        Choice(key: "Meter", title: "Meter"),
        Choice(key: "SmearWhite", title: "Smear White"),
        Choice(key: "Crosshatch", title: "Crosshatch")
    ]

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 20), count: 3)

    var body: some View {
        VStack(spacing: 0) {
            header

            ScrollView {
                LazyVGrid(columns: columns, spacing: 24) {
                    ForEach(Self.choices) { choice in
                        tile(choice)
                    }
                }
                .frame(maxWidth: 520)   // keeps tiles phone-sized on iPad
                .padding(.horizontal, 20)
                .padding(.top, 12)
                .padding(.bottom, 40)
                .frame(maxWidth: .infinity)
            }
        }
        .background(Color(hex: "#1D1D1D").ignoresSafeArea())
    }

    private var header: some View {
        VStack(spacing: 0) {
            RoundedRectangle(cornerRadius: 3)
                .fill(ColorManager.shared.whiteTextColor)
                .frame(width: 50, height: 6)
                .padding(.top, 8)
                .padding(.bottom, 12)
                .contentShape(Rectangle())
                .frame(width: 80, height: 40)
                .accessibilityHidden(true)

            HStack {
                HStack(spacing: 8) {
                    DotIconView(points: DotIcons.appIcon, color: ColorManager.shared.greyTextColor, size: 18)
                    Text(NSLocalizedString("APP ICONS", comment: ""))
                        .font(.custom("IBMPlexMono", size: 12))
                        .foregroundColor(ColorManager.shared.greyTextColor)
                }
                .padding(.leading, 20)

                Spacer()

                Button(action: { dismiss() }) {
                    DotIconView(points: DotIcons.xmark, color: ColorManager.shared.whiteTextColor, size: 18)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(PlainButtonStyle())
                .padding(.trailing, 20)
                .accessibilityLabel(NSLocalizedString("Close", comment: ""))
            }
            .padding(.bottom, 10)
        }
    }

    private func tile(_ choice: Choice) -> some View {
        let isOn = selected == choice.iconName
        return Button(action: { pick(choice) }) {
            VStack(spacing: 10) {
                Image("IconPreview-\(choice.key)")
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(1, contentMode: .fit)
                    .clipShape(IconShape())
                    .overlay(
                        IconShape(outset: 5)
                            .stroke(ColorManager.shared.whiteTextColor, lineWidth: isOn ? 2 : 0)
                    )
                    .overlay(alignment: .bottomTrailing) {
                        if isOn {
                            DotIconView(points: DotIcons.checkmark, color: Color(hex: "#1D1D1D"), size: 18)
                                .padding(5)
                                .background(ColorManager.shared.whiteTextColor)
                                .clipShape(RoundedRectangle(cornerRadius: 4))
                                .offset(x: 6, y: 6)
                        }
                    }

                Text(NSLocalizedString(choice.title, comment: "App icon name"))
                    .font(.custom("IBMPlexMono", size: 13))
                    .foregroundColor(isOn ? ColorManager.shared.whiteTextColor : ColorManager.shared.greyTextColor)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .padding(.top, 6)
        }
        .buttonStyle(PlainButtonStyle())
        .allowsHitTesting(!changing)
        .accessibilityLabel(NSLocalizedString(choice.title, comment: "App icon name"))
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private func pick(_ choice: Choice) {
        guard selected != choice.iconName, UIApplication.shared.supportsAlternateIcons else { return }
        changing = true
        UIApplication.shared.setAlternateIconName(choice.iconName) { error in
            DispatchQueue.main.async {
                changing = false
                if error == nil { selected = choice.iconName }
            }
        }
    }
}

/// The home screen icon's rounded square: corner radius about 22.4% of the
/// width, as iOS draws it, so previews match the real icon at any size.
/// `outset` grows the shape outward with the corner radius growing by the
/// same amount, so a selection ring keeps an even gap all the way around.
struct IconShape: Shape {
    var outset: CGFloat = 0

    func path(in rect: CGRect) -> Path {
        let radius = rect.width * 0.2237 + outset
        return RoundedRectangle(cornerRadius: radius, style: .continuous)
            .path(in: rect.insetBy(dx: -outset, dy: -outset))
    }
}
