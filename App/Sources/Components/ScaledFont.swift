import SwiftUI
import YTMCore

extension View {
    /// The system font at `size` points at the default text size, scaled with the reader's choice, in the design
    /// Settings picks.
    func scaledFont(_ size: CGFloat, weight: Font.Weight = .regular) -> some View {
        modifier(ScaledFont(size: size, weight: weight))
    }

    /// The small capitals over a page's title
    func headerLabel(_ colour: Color) -> some View {
        scaledFont(12, weight: .bold).tracking(1.2).textCase(.uppercase).foregroundStyle(colour)
    }

    /// A page's heavy title, drawn a touch tighter
    func pageTitle(_ size: CGFloat) -> some View {
        scaledFont(size, weight: .heavy).tracking(size * -0.02)
    }

    /// Stops short of the accessibility sizes, which would overflow the fixed-height pills, badges and rows. Needed on
    /// each modal too, as each takes the system's size afresh.
    func cappedTypeSize() -> some View {
        dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }
}

extension AppFontDesign {
    /// As SwiftUI names it, for the few places that size a font themselves rather than through `scaledFont`.
    /// A bundled face keeps the standard design as its fallback for glyphs it lacks, Japanese under Zen Dots.
    var systemDesign: Font.Design {
        switch self {
        case .rounded: .rounded
        case .serif, .shipporiMincho, .kaiseiDecol: .serif
        case .standard, .mplusRounded, .dotGothic, .rampart, .yuseiMagic, .zenDots: .default
        }
    }

    /// The font at `size`, in the bundled face where Settings picks one that arrived.
    func font(size: CGFloat, weight: Font.Weight) -> Font {
        if let name = HibikiFonts.name(for: self) {
            return .custom(name, size: size).weight(weight)
        }
        return .system(size: size, weight: weight, design: systemDesign)
    }
}

private struct ScaledFont: ViewModifier {
    /// Optional, as the odd card in a window of its own has no app model over it and keeps the standard design.
    @Environment(AppModel.self) private var app: AppModel?
    @ScaledMetric private var size: CGFloat
    let weight: Font.Weight

    init(size: CGFloat, weight: Font.Weight) {
        _size = ScaledMetric(wrappedValue: size, relativeTo: Self.style(for: size))
        self.weight = weight
    }

    func body(content: Content) -> some View {
        content.font((app?.fontDesign ?? .standard).font(size: size, weight: weight))
    }

    /// The system style of about `size`, so titles grow more gently than body text, as Apple's do.
    private static func style(for size: CGFloat) -> Font.TextStyle {
        switch size {
        case ..<12: .caption2
        case ..<13: .caption
        case ..<15: .footnote
        case ..<16: .subheadline
        case ..<17: .callout
        case ..<20: .body
        case ..<22: .title3
        case ..<28: .title2
        case ..<34: .title
        default: .largeTitle
        }
    }
}
