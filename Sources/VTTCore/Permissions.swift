import AVFoundation
import AppKit
import ApplicationServices
import Foundation

public struct PermissionStatus: Sendable, Equatable {
    public let microphoneGranted: Bool
    public let accessibilityGranted: Bool

    public var allGranted: Bool {
        microphoneGranted && accessibilityGranted
    }

    public init(microphoneGranted: Bool, accessibilityGranted: Bool) {
        self.microphoneGranted = microphoneGranted
        self.accessibilityGranted = accessibilityGranted
    }
}

public enum Permissions {
    public static func current() -> PermissionStatus {
        let mic = AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
        let ax = AXIsProcessTrusted()
        return PermissionStatus(microphoneGranted: mic, accessibilityGranted: ax)
    }

    public static func requestMicrophone() async -> Bool {
        let status = AVCaptureDevice.authorizationStatus(for: .audio)
        switch status {
        case .authorized:
            return true
        case .notDetermined:
            return await AVCaptureDevice.requestAccess(for: .audio)
        default:
            openMicrophoneSettings()
            return false
        }
    }

    public static func requestAccessibility(prompt: Bool = true) -> Bool {
        let options = ["AXTrustedCheckOptionPrompt": prompt] as CFDictionary
        let trusted = AXIsProcessTrustedWithOptions(options)
        if !trusted && !prompt {
            openAccessibilitySettings()
        }
        return trusted
    }

    public static func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    public static func openMicrophoneSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone") {
            NSWorkspace.shared.open(url)
        }
    }
}
