//
//  AgeRangeService.swift
//  Control LLM
//
//  Asks Apple for the user's age range each time the app opens, as
//  California's Digital Age Assurance Act (AB 1043, from Jan 1, 2027)
//  requires. The answer stays on the device (UserDefaults) and is not sent
//  anywhere. Nothing in the app changes based on it yet.
//
//  Age gates 13, 16 and 18 give the law's four brackets:
//  under 13, 13–15, 16–17, 18 and over.
//

import SwiftUI
import DeclaredAgeRange

/// The last answer Apple gave, kept only on this device.
enum StoredAgeRange {
    private static let lowerKey = "ageRange.lowerBound"
    private static let upperKey = "ageRange.upperBound"
    private static let statusKey = "ageRange.status"      // "sharing" | "declined"
    private static let dateKey = "ageRange.lastChecked"

    static func saveSharing(lower: Int?, upper: Int?) {
        let d = UserDefaults.standard
        d.set("sharing", forKey: statusKey)
        if let lower { d.set(lower, forKey: lowerKey) } else { d.removeObject(forKey: lowerKey) }
        if let upper { d.set(upper, forKey: upperKey) } else { d.removeObject(forKey: upperKey) }
        d.set(Date(), forKey: dateKey)
    }

    static func saveDeclined() {
        let d = UserDefaults.standard
        d.set("declined", forKey: statusKey)
        d.removeObject(forKey: lowerKey)
        d.removeObject(forKey: upperKey)
        d.set(Date(), forKey: dateKey)
    }
}

/// Attach once to the root view. Asks Apple for the age range when the app opens.
struct AgeRangeRequestModifier: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content.modifier(AgeRangeRequestModifier26())
        } else {
            // Apple's age-range feature doesn't exist before iOS 26; nothing to ask.
            content
        }
    }
}

@available(iOS 26.0, *)
private struct AgeRangeRequestModifier26: ViewModifier {
    @Environment(\.requestAgeRange) private var requestAgeRange

    func body(content: Content) -> some View {
        content.task {
            do {
                switch try await requestAgeRange(ageGates: 13, 16, 18) {
                case .sharing(let range):
                    StoredAgeRange.saveSharing(lower: range.lowerBound, upper: range.upperBound)
                case .declinedSharing:
                    StoredAgeRange.saveDeclined()
                @unknown default:
                    break
                }
            } catch {
                // Not available on this device/account, or the request failed.
                // The app keeps working the same either way.
                NSLog("AgeRange: request failed: \(error.localizedDescription)")
            }
        }
    }
}

extension View {
    func requestsAgeRangeOnOpen() -> some View {
        modifier(AgeRangeRequestModifier())
    }
}
