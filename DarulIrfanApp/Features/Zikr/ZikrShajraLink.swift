import SwiftUI

/// The Zikr tab's way to the Shajra, under the ayah (owner, 30 October 2026:
/// "Chain of Transmission/Shajra Silsila Naqshbandia Owaisia, and similar in
/// Urdu"; in Urdu it reads as the chart's own title). It opens `ShajraView`
/// in the tab's own stack.
///
/// The Zikr tab's gold glass entry (`ZikrGoldEntry`, shared with
/// Self-accountability (Muhasba)) with the Silsila's seal on its orb.
struct ZikrShajraLink: View {
    var body: some View {
        ZikrGoldEntry(
            titleKey: "Chain of Transmission",
            subtitleKey: "Shajra Silsila Naqshbandia Owaisiah"
        ) {
            DISealEmblem(diameter: 32, glow: false)
        } destination: {
            ShajraView()
        }
    }
}
