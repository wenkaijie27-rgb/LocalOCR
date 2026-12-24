import AppKit
import Observation
import UserNotifications

/// Work that runs long enough for the user to go and do something else.
public enum LongJob: String, CaseIterable, Sendable {
    case batch
    case subtitle

    public func title(_ lang: AppLanguage) -> String {
        switch self {
        case .batch: L10n.t("批量识别", "Batch OCR", lang)
        case .subtitle: L10n.t("生成字幕", "Subtitles", lang)
        }
    }
}

public enum JobPhase: Equatable, Sendable {
    case idle
    case running
    /// The job went through every file; `failed` of them did not work.
    case finished(failed: Int, total: Int)
    case failed(String)
    case cancelled
}

/// Posts the system notification of a finished job. Tests pass their own.
@MainActor
public protocol JobNotifying: AnyObject {
    /// Asks for permission if the user was never asked. Whatever they answer, the job goes on.
    func requestPermissionIfNeeded()
    func post(job: LongJob, title: String, body: String)
}

/// Remembers which long job failed until the user has seen it or starts it again, and tells the user
/// about a finished or failed job when LocalOCR is not in front.
@MainActor
@Observable
public final class JobWatcher {
    public private(set) var unseenFailures: [LongJob: String] = [:]

    @ObservationIgnored private var phases: [LongJob: JobPhase] = [:]
    @ObservationIgnored private let notifier: JobNotifying
    @ObservationIgnored private let language: () -> AppLanguage
    @ObservationIgnored private let isAppActive: () -> Bool
    /// Whether the window with this job's result is in front right now.
    @ObservationIgnored private let isShowing: (LongJob) -> Bool

    public init(
        notifier: JobNotifying,
        language: @escaping () -> AppLanguage,
        isAppActive: @escaping () -> Bool = { NSApp.isActive },
        isShowing: @escaping (LongJob) -> Bool
    ) {
        self.notifier = notifier
        self.language = language
        self.isAppActive = isAppActive
        self.isShowing = isShowing
    }

    /// The failure the status bar shows.
    public var firstUnseenFailure: (job: LongJob, message: String)? {
        LongJob.allCases.lazy.compactMap { job in self.unseenFailures[job].map { (job, $0) } }.first
    }

    public func update(_ job: LongJob, _ phase: JobPhase) {
        let previous = phases[job] ?? .idle
        phases[job] = phase
        let lang = language()
        func t(_ zh: String, _ en: String) -> String { L10n.t(zh, en, lang) }

        switch phase {
        case .idle, .cancelled:
            unseenFailures[job] = nil
        case .running:
            guard previous != .running else { return }
            unseenFailures[job] = nil
            notifier.requestPermissionIfNeeded()
        case .finished(let failed, let total):
            guard previous == .running else { return }
            if failed > 0 {
                let text = t("\(total) 个文件里有 \(failed) 个失败", "\(failed) of \(total) files failed")
                report(job, failure: text, title: t("\(job.title(lang))：有文件失败", "\(job.title(lang)): some files failed"))
            } else if !isAppActive() {
                notifier.post(job: job, title: t("\(job.title(lang))完成", "\(job.title(lang)) finished"), body: t("\(total) 个文件都处理完了", total == 1 ? "1 file is done" : "All \(total) files are done"))
            }
        case .failed(let message):
            report(job, failure: message, title: t("\(job.title(lang))失败", "\(job.title(lang)) failed"))
        }
    }

    private func report(_ job: LongJob, failure: String, title: String) {
        let active = isAppActive()
        if !(active && isShowing(job)) { unseenFailures[job] = failure }
        if !active { notifier.post(job: job, title: title, body: failure) }
    }

    /// Call when a window comes to the front or switches page.
    public func markShownJobsSeen() {
        for job in LongJob.allCases where unseenFailures[job] != nil && isShowing(job) {
            unseenFailures[job] = nil
        }
    }
}

public extension JobWatcher {
    func update(batch state: BatchJobState, items: [BatchQueueItem]) {
        switch state {
        case .idle: update(.batch, .idle)
        case .starting, .running: update(.batch, .running)
        case .completed(_, let total, _, _, _, _):
            update(.batch, .finished(failed: items.filter { if case .error = $0.status { true } else { false } }.count, total: total))
        case .cancelled: update(.batch, .cancelled)
        case .failed(let message): update(.batch, .failed(message))
        }
    }

    func update(subtitle state: SubtitleJobState) {
        switch state {
        case .idle: update(.subtitle, .idle)
        case .running: update(.subtitle, .running)
        case .completed(let done, let total, _, _): update(.subtitle, .finished(failed: max(0, total - done), total: total))
        case .cancelled: update(.subtitle, .cancelled)
        case .failed(let message): update(.subtitle, .failed(message))
        }
    }
}

/// macOS notifications; a click opens the job's window.
@MainActor
public final class SystemJobNotifier: NSObject, JobNotifying, UNUserNotificationCenterDelegate {
    private let open: @MainActor (LongJob) -> Void
    /// nil when not running from an app bundle, where the notification center is not available.
    private let center: UNUserNotificationCenter?

    public init(open: @escaping @MainActor (LongJob) -> Void) {
        self.open = open
        self.center = Bundle.main.bundleURL.pathExtension == "app" ? .current() : nil
        super.init()
        center?.delegate = self
    }

    public func requestPermissionIfNeeded() {
        // The system only shows its question once; later calls just return the earlier answer.
        center?.requestAuthorization(options: [.alert, .sound]) { @Sendable _, _ in }
    }

    public func post(job: LongJob, title: String, body: String) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.userInfo = ["job": job.rawValue]
        center?.add(UNNotificationRequest(identifier: "job-\(job.rawValue)", content: content, trigger: nil)) { @Sendable _ in }
    }

    public nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let job = (response.notification.request.content.userInfo["job"] as? String).flatMap(LongJob.init(rawValue:))
        Task { @MainActor [weak self] in
            if let job { self?.open(job) }
        }
        completionHandler()
    }
}
