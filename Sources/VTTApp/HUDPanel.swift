import AppKit
import Observation
import SwiftUI
import VTTCore

@MainActor @Observable
private final class HUDPresentation {
    enum State: Equatable {
        case idle
        case listening(locked: Bool)
        case error(String)
    }

    var state: State?
}

/// A stable, click-through hosting surface leaves room for errors and spring overshoot.
/// The visible glass resizes inside it, so changing phases never moves the bottom anchor.
@MainActor
final class HUDPanel: NSPanel {
    private static let panelSize = NSSize(width: 360, height: 86)
    private static let defaultCollectionBehavior: NSWindow.CollectionBehavior = [
        .canJoinAllSpaces,
        .fullScreenAuxiliary,
        .stationary,
        .ignoresCycle,
    ]

    private let controller: AppController
    private let presentation = HUDPresentation()
    private var dismissal: Task<Void, Never>?

    init(controller: AppController) {
        self.controller = controller
        super.init(contentRect: NSRect(origin: .zero, size: Self.panelSize),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        level = .statusBar
        collectionBehavior = Self.defaultCollectionBehavior
        backgroundColor = .clear
        isOpaque = false
        hasShadow = false
        hidesOnDeactivate = false
        ignoresMouseEvents = true
        isReleasedWhenClosed = false
        animationBehavior = .none
        installHostingView()
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    private func installHostingView() {
        let host = NSHostingView(rootView: DictationHUD(controller: controller, presentation: presentation))
        host.sizingOptions = []
        contentView = host
        setContentSize(Self.panelSize)
    }

    func reposition() {
        let pointer = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(pointer) }
            ?? NSScreen.main
            ?? NSScreen.screens.first
        guard let bounds = screen?.visibleFrame else { return }
        setFrameOrigin(NSPoint(x: (bounds.midX - frame.width / 2).rounded(), y: bounds.minY + 10))
    }

    func restoreIfNeeded(rebuildHost: Bool = false) {
        guard presentation.state != nil else { return }
        collectionBehavior = Self.defaultCollectionBehavior
        level = .statusBar
        if rebuildHost || !isVisible {
            installHostingView()
        }
        reposition()
        orderFrontRegardless()
    }

    func present(_ phase: DictationPhase, showIdle: Bool) {
        let next: HUDPresentation.State? = switch phase {
        case .idle: showIdle ? .idle : nil
        case .listening(let locked): .listening(locked: locked)
        case .error(let message): .error(message)
        case .transcribing, .done, .cancelled: nil
        }
        let needsShow = next != nil && (!isVisible || !isOnActiveSpace)
        guard presentation.state != next || needsShow else { return }
        dismissal?.cancel()
        dismissal = nil
        if let next {
            let wasHidden = !isVisible
            if wasHidden {
                // Rebuild the SwiftUI glass host when reopening from hidden so a stale
                // backdrop/render context after repeated orderOut cycles or wake never persists.
                installHostingView()
            }
            if wasHidden || needsShow || presentation.state == nil || presentation.state == .idle {
                reposition()
            }
            orderFrontRegardless()
            presentation.state = next
        } else {
            presentation.state = nil
            dismissal = Task { [weak self] in
                do { try await Task.sleep(for: .milliseconds(450)) } catch { return }
                guard !Task.isCancelled, let self, self.presentation.state == nil else { return }
                self.dismissal = nil
                self.orderOut(nil)
            }
        }
    }
}

private struct DictationHUD: View {
    let controller: AppController
    let presentation: HUDPresentation
    @State private var mounted = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let transition = Animation.spring(duration: 0.26, bounce: 0.05)

    var body: some View {
        ZStack(alignment: .bottom) {
            Color.clear
            if mounted, let phase = presentation.state {
                stateContent(phase)
                    .padding(.horizontal, phase == .idle ? 8 : 13)
                    .frame(minHeight: phase == .idle ? 13 : 32)
                    .fixedSize()
                    // Keep the content inside the glass effect so the backdrop never samples the bars.
                    .glassEffect(.regular, in: Capsule())
                    .padding(.bottom, 12)
                    .transition(reduceMotion ? .opacity : .scale(scale: 0.82, anchor: .bottom)
                        .combined(with: .opacity))
            }
        }
        .animation(reduceMotion ? .linear(duration: 0.14) : transition, value: presentation.state)
        .animation(reduceMotion ? nil : transition, value: mounted)
        .onAppear { mounted = true }
    }

    @ViewBuilder
    private func stateContent(_ phase: HUDPresentation.State) -> some View {
        switch phase {
        case .idle:
            Capsule().fill(.primary.opacity(0.55)).frame(width: 24, height: 2)
                .accessibilityLabel("Ready")
        case .listening(let locked):
            HStack(spacing: 8) {
                if locked {
                    OrbitIcon(.lock, size: 11).opacity(0.8)
                }
                Spectrum(controller: controller, presentation: presentation)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(locked ? "Hands-free dictation" : "Listening")
        case .error(let message):
            Label {
                Text(message)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: 270, alignment: .leading)
            } icon: {
                OrbitIcon(.alert)
            }
            .font(.callout)
            .padding(.vertical, 6)
        }
    }
}

/// Sample once per display update, only while listening. AudioCapture already smooths the FFT.
private struct Spectrum: View {
    let controller: AppController
    let presentation: HUDPresentation

    var body: some View {
        TimelineView(.animation) { _ in
            // SwiftUI can keep the outgoing timeline alive during the dismissal transition.
            let levels: AudioLevelSnapshot = if case .listening = presentation.state {
                controller.currentAudioLevels()
            } else {
                .silent
            }
            Canvas { context, size in
                let width: CGFloat = 2.5
                let radius = CGSize(width: width / 2, height: width / 2)
                var bars = Path()
                for (index, band) in levels.bands.enumerated() {
                    let amplitude = CGFloat(0.84 * band + 0.16 * levels.rms)
                    let height = width + (size.height - width) * amplitude
                    let rect = CGRect(x: CGFloat(index) * (width + 2), y: (size.height - height) / 2,
                                      width: width, height: height)
                    bars.addRoundedRect(in: rect, cornerSize: radius)
                }
                context.opacity = 0.72 + 0.28 * Double(levels.peak)
                context.fill(bars, with: .foreground)
            }
        }
        .frame(width: 106, height: 18)
    }
}
