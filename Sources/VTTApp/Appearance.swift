import AppKit
import SwiftUI
import VTTCore

extension View {
    @ViewBuilder
    func glassButton(prominent: Bool) -> some View {
        if prominent {
            buttonStyle(.glassProminent)
        } else {
            buttonStyle(.glass)
        }
    }
}

struct AppMark: View {
    let size: CGFloat

    private static let artwork = Bundle.main.url(forResource: "AppIcon", withExtension: "icns")
        .flatMap { NSImage(contentsOf: $0) }

    var body: some View {
        Group {
            if let artwork = Self.artwork {
                Image(nsImage: artwork).resizable()
            } else {
                // A bare SwiftPM executable has no packaged ICNS.
                OrbitIcon(.waveform, size: size * 0.52)
                    .foregroundStyle(Color(white: 0.15))
                    .frame(width: size * 0.82, height: size * 0.82)
                    .background(Color(white: 0.97), in: .rect(cornerRadius: size * 0.2))
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

struct Keycap: View {
    let hotkey: DictationHotkey

    var body: some View {
        Text(hotkey.shortSymbol)
            .font(.system(size: 14, weight: .medium))
            .padding(.horizontal, 8)
            .frame(minWidth: 30, minHeight: 25)
            .background(.quaternary.opacity(0.55), in: .rect(cornerRadius: 7))
            .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(.primary.opacity(0.12), lineWidth: 1))
            .accessibilityLabel(hotkey.displayName)
            .help("Hold \(hotkey.displayName) to dictate")
    }
}

struct Tag: View {
    let text: String
    var body: some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(.primary.opacity(0.06), in: .rect(cornerRadius: 5))
            .fixedSize()
    }
}

struct PreferenceGroup<Content: View>: View {
    var title: String?
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let title {
                Text(title)
                    .font(.headline)
                    .padding(.leading, 3)
                    .accessibilityAddTraits(.isHeader)
            }
            VStack(alignment: .leading, spacing: 0) { content }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 15)
                .background(Color(nsColor: .controlBackgroundColor).opacity(0.55), in: .rect(cornerRadius: 12))
        }
    }
}

struct PreferenceRow<Accessory: View>: View {
    let title: String
    var detail: String?
    @ViewBuilder let accessory: Accessory

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                if let detail {
                    Text(detail).font(.callout).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
            accessory
        }
        .padding(.vertical, 8)
        .frame(minHeight: 40)
    }
}

struct PreferenceToggle: View {
    let title: String
    var detail: String?
    @Binding var isOn: Bool

    var body: some View {
        PreferenceRow(title: title, detail: detail) {
            Toggle(title, isOn: $isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
        }
    }
}

struct InlineError: View {
    let message: String

    var body: some View {
        Label { Text(message) } icon: { OrbitIcon(.alert).foregroundStyle(.orange) }
            .font(.callout)
            .fixedSize(horizontal: false, vertical: true)
            .textSelection(.enabled)
    }
}
