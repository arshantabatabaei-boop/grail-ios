import SwiftUI

/// The background behind every screen: one plain near black with a touch of blue.
struct Backdrop: View {
    var body: some View { Color.night.ignoresSafeArea().accessibilityHidden(true) }
}
