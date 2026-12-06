import AppKit
import Foundation

public enum FeedbackSoundKind: CaseIterable, Sendable {
    case captureShutter
    case ocrComplete
    case copyClick
    case error
}

@MainActor
public final class SoundFeedbackService {
    public static let shared = SoundFeedbackService()

    private var pools: [FeedbackSoundKind: [NSSound]] = [:]
    private var nextIndex: [FeedbackSoundKind: Int] = [:]

    private init() {
        pools[.captureShutter] = buildPool(candidates: [
            "/System/Library/Components/CoreAudio.component/Contents/SharedSupport/SystemSounds/system/Screen Capture.aif",
            "/System/Library/Components/CoreAudio.component/Contents/SharedSupport/SystemSounds/system/Shutter.aif",
        ], fallbackName: "Tink")

        pools[.ocrComplete] = buildPool(candidates: [
            "/System/Library/Sounds/Glass.aiff",
        ], fallbackName: "Glass")

        pools[.copyClick] = buildPool(candidates: [
            "/System/Library/Sounds/Pop.aiff",
        ], fallbackName: "Pop")

        pools[.error] = buildPool(candidates: [
            "/System/Library/Sounds/Basso.aiff",
        ], fallbackName: "Basso")
    }

    public func play(_ kind: FeedbackSoundKind, enabled: Bool) {
        guard enabled else { return }
        guard let pool = pools[kind], !pool.isEmpty else {
            if kind == .error { NSSound.beep() }
            return
        }
        let idx = nextIndex[kind] ?? 0
        nextIndex[kind] = (idx + 1) % pool.count
        let sound = pool[idx]
        sound.stop()
        sound.currentTime = 0
        sound.play()
    }

    private func buildPool(candidates: [String], fallbackName: String) -> [NSSound] {
        var template: NSSound?
        for path in candidates {
            if FileManager.default.fileExists(atPath: path),
               let sound = NSSound(contentsOfFile: path, byReference: true) {
                template = sound
                break
            }
        }
        if template == nil {
            template = NSSound(named: NSSound.Name(fallbackName))
        }
        guard let base = template else { return [] }
        var list: [NSSound] = []
        for _ in 0..<4 {
            if let copy = base.copy() as? NSSound {
                list.append(copy)
            }
        }
        if list.isEmpty {
            list.append(base)
        }
        return list
    }
}
