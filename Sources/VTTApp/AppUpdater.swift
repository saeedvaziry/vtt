import AppKit
import Combine
import Foundation
import Observation
import Sparkle

@MainActor
@Observable
final class AppUpdater {
    let isConfigured: Bool
    private(set) var canCheckForUpdates = false

    var automaticallyChecksForUpdates: Bool {
        get {
            _ = automaticChecksRevision
            return controller?.updater.automaticallyChecksForUpdates ?? false
        }
        set {
            guard let controller else { return }
            controller.updater.automaticallyChecksForUpdates = newValue
            automaticChecksRevision &+= 1
        }
    }

    var currentVersionLabel: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "dev"
        let build = info?["CFBundleVersion"] as? String
        if let build, !build.isEmpty, build != short {
            return "Version \(short) (\(build))"
        }
        return "Version \(short)"
    }

    @ObservationIgnored private var controller: SPUStandardUpdaterController?
    @ObservationIgnored private var cancellables: Set<AnyCancellable> = []
    private var automaticChecksRevision = 0

    init(bundle: Bundle = .main) {
        let feedURL = bundle.object(forInfoDictionaryKey: "SUFeedURL") as? String
        let publicKey = bundle.object(forInfoDictionaryKey: "SUPublicEDKey") as? String
        let isAppBundle = bundle.bundleURL.pathExtension == "app"
        let configured = isAppBundle
            && !(feedURL?.isEmpty ?? true)
            && !(publicKey?.isEmpty ?? true)
        self.isConfigured = configured

        guard configured else { return }

        let controller = SPUStandardUpdaterController(
            startingUpdater: true,
            updaterDelegate: nil,
            userDriverDelegate: nil
        )
        self.controller = controller
        self.canCheckForUpdates = controller.updater.canCheckForUpdates

        controller.updater.publisher(for: \.canCheckForUpdates)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] canCheck in
                self?.canCheckForUpdates = canCheck
            }
            .store(in: &cancellables)
    }

    func checkForUpdates() {
        guard let controller, controller.updater.canCheckForUpdates else { return }
        NSApp.activate(ignoringOtherApps: true)
        controller.checkForUpdates(nil)
    }
}
