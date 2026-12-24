import LocalOCRCore

extension AppLifecycle {
    /// What the top of the popover points out: a failed job, a new version (appUpdater), the LAN service being open.
    func popoverNotices() -> [PopoverNotice] {
        let lang = settings.appLanguage
        var found: [PopoverNotice] = []
        for job in LongJob.allCases {
            guard let message = jobWatcher.unseenFailures[job] else { continue }
            found.append(PopoverNotice(
                id: "job-\(job.rawValue)", symbol: "exclamationmark.triangle.fill",
                text: "\(L10n.t("\(job.title(lang))失败", "\(job.title(lang)) failed", lang)) · \(message)", tone: .warning
            ) { [weak self] in self?.showWindow(for: job) })
        }
        if let update = PopoverNotice.update(appUpdater.state, lang: lang, open: { [weak self] in self?.showUpdateSettings() }) {
            found.append(update)
        }
        if lanProxy.isRunning {
            found.append(PopoverNotice(
                id: "lan", symbol: "wifi",
                text: L10n.t("局域网服务已开启 · \(lanProxy.listenURL ?? "")", "LAN service is on · \(lanProxy.listenURL ?? "")", lang)
            ) { [weak self] in self?.showSettingsWindow(tab: .lan) })
        }
        return found
    }
}
