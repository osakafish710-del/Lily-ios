import SwiftUI

extension AppTab {
    var title: LocalizedStringResource {
        switch self {
        case .home: "Home"
        case .explore: "Explore"
        case .library: "Library"
        case .history: "History"
        case .search: "Search"
        }
    }

    func icon(selected: Bool) -> Icon {
        switch self {
        case .home: selected ? .home : .homeOutline
        case .explore: .explore
        case .library: .library
        case .history: .history
        case .search: .search
        }
    }
}

/// Hibiki's bottom bar: four icons and no words — home, search, library, settings. Explore and History keep
/// their pages (an iPad's rail still lists them, and Start tab can open them) but leave the phone's bar.
/// The bar never shrinks; the mini player sits above it whole.
struct TabBar: View {
    static let height: CGFloat = 56
    static let compactSize: CGFloat = 48
    static let margin: CGFloat = 20
    static let spacing: CGFloat = 10
    private static let pillInset: CGFloat = 4
    private static let railWidth: CGFloat = 88
    private static let railItem: CGFloat = 60

    /// Measured from the leading edge shared with the mini player
    static func firstTabCentre(in barWidth: CGFloat) -> CGFloat {
        let itemWidth = (barWidth - 2 * pillInset) / 4
        return pillInset + itemWidth / 2
    }

    /// The tab in view, as each tab has its own bar
    let tab: AppTab
    /// Down an iPad's leading edge, under the thumb that holds it
    var rail = false

    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme

    var body: some View {
        if rail {
            VStack(spacing: 6) {
                // Scrolls only in a window too short for them all
                ScrollView {
                    VStack(spacing: 6) {
                        ForEach(AppTab.allCases, id: \.self) { item($0).frame(height: Self.railItem) }
                    }
                }
                .scrollBounceBehavior(.basedOnSize)
                .scrollIndicators(.hidden)
                AccountButton(inline: true)
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 8)
            .padding(.vertical, 12)
            .frame(width: Self.railWidth)
            .dynamicTypeSize(...DynamicTypeSize.large)
            .background { theme.panel.ignoresSafeArea() }
            // One group read after the page, and a side column has no need to dodge the keyboard
            .accessibilityElement(children: .contain)
            .accessibilitySortPriority(-1)
            .ignoresSafeArea(.keyboard, edges: .bottom)
        } else if Self.shown(on: tab, in: app) {
            HStack(spacing: 0) {
                item(.home)
                item(.search)
                item(.library)
                settingsItem
            }
            .padding(Self.pillInset)
            .frame(height: Self.height)
            .glassEffect(.regular.interactive(), in: Capsule())
            .buttonStyle(.plain)
            .padding(.horizontal, Self.margin)
            .dynamicTypeSize(...DynamicTypeSize.large)
        }
    }

    private func item(_ page: AppTab) -> some View {
        let selected = page == tab
        let colour = selected ? theme.accent : theme.textSecondary
        let shape = RoundedRectangle(cornerRadius: rail ? 16 : Self.height / 2 - Self.pillInset)
        return Button { select(page) } label: {
            IconView(icon: page.icon(selected: selected), size: 26, colour: colour)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background {
                    if selected { shape.fill(theme.ink.opacity(0.1)) }
                }
                .contentShape(shape)
        }
        .accessibilityLabel(Text(plain: page.title))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var settingsItem: some View {
        let shape = RoundedRectangle(cornerRadius: Self.height / 2 - Self.pillInset)
        return Button { app.sheet = .settings } label: {
            IconView(icon: .gear, size: 26, colour: theme.textSecondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(shape)
        }
        .accessibilityLabel("Settings")
    }

    /// A second tap goes back to the tab's first page, as the system's bar does
    private func select(_ target: AppTab) {
        if target == tab {
            let navigation = app.navigation(for: target)
            // At Search's root a second tap focuses the field instead
            if target == .search, navigation.routes.isEmpty { app.requestedSearch = "" }
            if target == .home { app.reselectedHome() }
            if !navigation.routes.isEmpty { navigation.routes.removeAll() }
        } else if app.tab != target {
            app.tab = target
        }
    }

    /// An iPad's regular width, where the bar would sit mid-screen out of either thumb's reach, never a phone's, the
    /// Duo's wide inner display included
    static func isRail(_ sizeClass: UserInterfaceSizeClass?) -> Bool {
        sizeClass == .regular && Fold.isPad
    }

    /// Not the Duo's, which keeps the system's column, nor over the keyboard
    static func shown(on tab: AppTab, in app: AppModel) -> Bool {
        !app.hasHinge && !(tab == .search && app.searchKeyboardUp)
    }
}
