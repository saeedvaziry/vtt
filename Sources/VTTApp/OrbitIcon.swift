import AppKit
import SwiftUI

enum OrbitGlyph: String, CaseIterable, Sendable {
    case accessibility, alert, check, circle, copy, cpu, download, history, hourglass, lock
    case microphone, more, play, plus, refresh, search, settings, stop, trash, unlock, volume, waveform, zap
    case checkCircle = "check-circle"
    case chevronRight = "chevron-right"
    case circleArrowDown = "circle-arrow-down"
    case minusCircle = "minus-circle"
    case volumeOff = "volume-off"
    case xCircle = "x-circle"

    @MainActor private static var cache: [OrbitGlyph: NSImage] = [:]

    @MainActor var template: NSImage {
        if let image = Self.cache[self] { return image }
        // The release script flattens the SwiftPM resource bundle into the app.
        #if SWIFT_PACKAGE
        let bundle = Bundle.main.bundleURL.pathExtension == "app" ? Bundle.main : Bundle.module
        #else
        let bundle = Bundle.main
        #endif
        guard let url = bundle.url(forResource: rawValue, withExtension: "pdf", subdirectory: "Icons"),
              let image = NSImage(contentsOf: url) else {
            assertionFailure("Missing Orbit icon: \(rawValue)")
            return NSImage(size: NSSize(width: 24, height: 24))
        }
        image.isTemplate = true
        Self.cache[self] = image
        return image
    }

    // Give each AppKit control its own point size without rasterizing the shared PDF.
    @MainActor func image(size: CGFloat, inset: CGFloat = 0, description: String) -> NSImage {
        let pdf = template
        let image = NSImage(size: NSSize(width: size, height: size), flipped: false) { bounds in
            pdf.draw(in: bounds.insetBy(dx: inset, dy: inset))
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = description
        return image
    }
}

struct OrbitIcon: View {
    let glyph: OrbitGlyph
    let size: CGFloat

    nonisolated init(_ glyph: OrbitGlyph, size: CGFloat = 14) {
        self.glyph = glyph
        self.size = size
    }

    var body: some View {
        Image(nsImage: glyph.template)
            .renderingMode(.template)
            .resizable()
            .scaledToFit()
            .frame(width: size, height: size)
    }
}

extension Label where Title == Text, Icon == OrbitIcon {
    init(_ title: String, orbit glyph: OrbitGlyph, size: CGFloat = 14) {
        self.init { Text(title) } icon: { OrbitIcon(glyph, size: size) }
    }
}

extension Button where Label == SwiftUI.Label<Text, OrbitIcon> {
    init(_ title: String, orbit glyph: OrbitGlyph, role: ButtonRole? = nil, action: @escaping () -> Void) {
        self.init(role: role, action: action) { SwiftUI.Label(title, orbit: glyph) }
    }
}
