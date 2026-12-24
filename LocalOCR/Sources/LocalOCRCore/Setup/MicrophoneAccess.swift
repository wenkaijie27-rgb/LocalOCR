import AppKit
import AVFoundation

/// Microphone permission. Reading `current` never asks; only `request()` shows the system question.
public enum MicrophoneAccess: Equatable, Sendable {
    case notAsked
    case granted
    case denied

    public static var current: MicrophoneAccess {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: .granted
        case .notDetermined: .notAsked
        default: .denied
        }
    }

    /// Asks when the user was never asked; otherwise returns the earlier answer.
    public static func request() async -> Bool {
        switch current {
        case .granted: true
        case .denied: false
        case .notAsked: await AVCaptureDevice.requestAccess(for: .audio)
        }
    }

    @MainActor
    public static func openSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone") {
            NSWorkspace.shared.open(url)
        }
    }
}
