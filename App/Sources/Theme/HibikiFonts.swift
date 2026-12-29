import CoreText
import Foundation
import YTMCore

/// Hibiki's bundled faces, downloaded into the app at build time (the push route carries no binaries).
/// Registered once at launch; each face's own name is read from its file, so nothing here guesses a
/// PostScript name. A face that never arrived simply falls back to the system font.
enum HibikiFonts {
    /// Bundled file name to the face's own name, filled by `register()`.
    private(set) static var names: [String: String] = [:]

    static func register() {
        guard names.isEmpty, let root = Bundle.main.resourceURL else { return }
        let keys: [URLResourceKey] = [.isRegularFileKey]
        guard let walk = FileManager.default.enumerator(at: root, includingPropertiesForKeys: keys) else { return }
        for case let url as URL in walk where url.pathExtension.lowercased() == "ttf" || url.pathExtension.lowercased() == "otf" {
            guard url.lastPathComponent.hasPrefix("hibiki_") else { continue }
            CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
            let descriptors = CTFontManagerCreateFontDescriptorsFromURL(url as CFURL) as? [CTFontDescriptor]
            if let name = descriptors?.first.flatMap({ CTFontDescriptorCopyAttribute($0, kCTFontNameAttribute) as? String }) {
                names[url.lastPathComponent] = name
            }
        }
    }

    /// The face to draw `design` in, nil for the system designs and for a bundled face that isn't here.
    static func name(for design: AppFontDesign) -> String? {
        design.bundledFile.flatMap { names[$0] }
    }
}
