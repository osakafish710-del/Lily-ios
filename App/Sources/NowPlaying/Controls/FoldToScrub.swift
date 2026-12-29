import SwiftUI

/// Kept as a pass-through for the iOS 26 backport, which has no hinge API to note a folding phone with:
/// `hasHinge` stays false, so Settings never offers fold to scrub and the fold layouts never engage.
struct HingeCheck: ViewModifier {
    func body(content: Content) -> some View {
        content
    }
}
