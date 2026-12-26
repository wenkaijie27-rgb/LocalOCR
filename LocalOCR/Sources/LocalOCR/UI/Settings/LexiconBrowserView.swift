import AppKit
import LocalOCRCore
import Observation
import SwiftUI
import UniformTypeIdentifiers

/// Pages of the 领域词库 settings tab: the six layers terms pass through, then where terms come from.
enum LexiconSection: String, CaseIterable, Identifiable {
    case session
    case pinned
    case hits
    case tree
    case pool
    case learned
    case presets
    case sources
    case mine

    var id: String { rawValue }

    var isLayer: Bool {
        switch self {
        case .session, .pinned, .hits, .tree, .pool, .learned: true
        default: false
        }
    }

    func title(_ lang: AppLanguage) -> String {
        switch self {
        case .session: L10n.t("这次用的词", "This job's terms", lang)
        case .pinned: L10n.t("钉住的词", "Pinned terms", lang)
        case .hits: L10n.t("自动挑的相关词", "Related terms", lang)
        case .tree: L10n.t("常用领域词", "Domain terms", lang)
        case .pool: L10n.t("自动纠错", "Automatic correction", lang)
        case .learned: L10n.t("学到的纠错", "Learned corrections", lang)
        case .presets: L10n.t("场景预设", "Scene presets", lang)
        case .sources: L10n.t("词库源", "Term sources", lang)
        case .mine: L10n.t("我的词库", "My lexicons", lang)
        }
    }

    /// Name in the simple view, which tells only three things: this job's terms, domain terms,
    /// automatic correction.
    func simpleTitle(_ lang: AppLanguage) -> String {
        switch self {
        case .session: L10n.t("这次用的词", "This job's terms", lang)
        case .tree: L10n.t("常用领域词", "Domain terms", lang)
        case .pool: L10n.t("自动纠错", "Automatic correction", lang)
        default: title(lang)
        }
    }

    static let simpleLayers: [LexiconSection] = [.session, .tree, .pool]

    var systemImage: String {
        switch self {
        case .session: "text.badge.star"
        case .pinned: "pin.fill"
        case .hits: "bolt.fill"
        case .tree: "list.bullet.indent"
        case .pool: "wand.and.stars"
        case .learned: "graduationcap.fill"
        case .presets: "square.stack.3d.up.fill"
        case .sources: "shippingbox.fill"
        case .mine: "person.text.rectangle.fill"
        }
    }

    var tier: LexiconTier? {
        switch self {
        case .session: .session
        case .pinned: .pinned
        case .hits: .contextHit
        case .tree: .scored
        default: nil
        }
    }

    static func forTier(_ tier: LexiconTier) -> LexiconSection {
        switch tier {
        case .session: .session
        case .pinned: .pinned
        case .contextHit: .hits
        case .scored: .tree
        }
    }
}

enum LexiconSortMode: String, CaseIterable, Identifiable {
    case score
    case termness
    case frequency
    case name

    var id: String { rawValue }

    func title(_ lang: AppLanguage) -> String {
        switch self {
        case .score: L10n.t("按排序分", "By score", lang)
        case .termness: L10n.t("按专业程度", "By termness", lang)
        case .frequency: L10n.t("按词频", "By frequency", lang)
        case .name: L10n.t("按名称", "By name", lang)
        }
    }
}

/// View state for the lexicon pages (no `@State` in views — project rule).
@MainActor
@Observable
final class LexiconBrowserState {
    var section: LexiconSection = .session
    /// Advanced: show the six layers a term passes through instead of the three plain ones.
    var showAllLayers: Bool = UserDefaults.standard.bool(forKey: "lexicon.showAllLayers") {
        didSet { UserDefaults.standard.set(showAllLayers, forKey: "lexicon.showAllLayers") }
    }
    /// Step of the introduction being shown (nil = closed). Opens once by itself.
    var guideStep: Int?
    var guideSeen: Bool = UserDefaults.standard.bool(forKey: "lexicon.guideSeen") {
        didSet { UserDefaults.standard.set(guideSeen, forKey: "lexicon.guideSeen") }
    }
    /// Which model's front budget the bar shows: "whisper" | "vision" | "vlm" | "translation".
    var budgetTarget: String = "whisper"
    /// Tier under the pointer in the budget bar (shows its details).
    var hoveredTier: LexiconTier?
    let termsEditor = SessionTermsEditorState()

    // ④ tree
    var columnPath: [String] = []
    var searchText: String = ""
    var onlySelected: Bool = false
    var hideCommonWords: Bool = false
    var sortMode: LexiconSortMode = .score
    var page: Int = 0
    var anchorEntryID: String?
    var termnessDraft: Double = LexiconTermness.defaultThreshold

    // ① / presets
    var newPresetName: String = ""
    var showNewSceneField = false
    var newPresetIncludesSelection: Bool = false
    var editingPresetID: UUID?
    var presetDraftName: String = ""
    var presetDraftTerms: String = ""
    var presetDraftNote: String = ""

    // ⑥ learned
    var learnWrong: String = ""
    var learnRight: String = ""
    var editingLearnedID: String?
    var learnedDraftRight: String = ""
    var learnedDraftWrong: String = ""

    // sources
    var sourceCategory: TermPackCategory = .all
    var sourceSearch: String = ""
    /// Languages shown on the source page; nil = the languages the user works in (from settings).
    var sourceLanguages: Set<String>?
    var expandedDomain: String?
    var repoURL: String = ""
    var repoFiles: [GitHubRepoFile] = []
    var repoSelected: Set<String> = []
    var repoScanning = false
    var repoError: String?
    var sourceOnlyInstalled: Bool = false
    var sourceOnlyLicensed: Bool = false
    var linkURL: String = ""
    var linkName: String = ""
    var linkCategory: TermPackCategory = .custom
    var showPasteComposer: Bool = false
    var pasteName: String = ""
    var pasteContent: String = ""

    // mine
    var selectedGlossaryID: UUID?
    var glossaryNameDraft: String = ""
    var glossaryNameEditingID: UUID?
    var newGlossaryName: String = ""
    var glossarySearch: String = ""
    var newTermSource: String = ""
    var newTermTarget: String = ""
    var editingGlossaryEntryID: UUID?
    var entryDraftSource: String = ""
    var entryDraftTarget: String = ""
}

/// 领域词库: a budget bar on top, then the layers a term passes through on the left
/// (click one to see and edit it) and where terms come from (sources, own tables, scene presets).
struct LexiconBrowserView: View {
    @Bindable var settings: AppSettings
    let lexiconStore: LexiconStore
    let termPackManager: TermPackManager
    let glossaryStore: GlossaryStore
    let state: LexiconBrowserState
    let actions: DestructiveActionCenter
    var pipelineUI: PipelineStripUIState? = nil
    let onLexiconChanged: () -> Void

    static let pageSize = 200
    var lang: AppLanguage { settings.appLanguage }
    func t(_ zh: String, _ en: String) -> String { L10n.t(zh, en, lang) }

    var body: some View {
        let _ = termPackManager.revision
        let _ = glossaryStore.revision
        VStack(alignment: .leading, spacing: 12) {
            budgetCard
            if let pipelineUI {
                lexiconPipelineStrip(ui: pipelineUI)
            }
            if let notice = lexiconStore.lastNotice {
                noticeBanner(notice)
            }
            HStack(alignment: .top, spacing: 16) {
                sectionList
                    .frame(width: 196)
                VStack(alignment: .leading, spacing: 12) {
                    sectionDetail
                }
                .frame(maxWidth: .infinity, alignment: .topLeading)
            }
        }
        .sheet(isPresented: Binding(get: { state.guideStep != nil }, set: { if !$0 { closeGuide() } })) {
            LexiconGuideView(lang: lang, step: Binding(get: { state.guideStep ?? 0 }, set: { state.guideStep = $0 }), onClose: closeGuide)
        }
        .onAppear {
            if !state.guideSeen { state.guideStep = 0 }
            lexiconStore.reloadLibraryIfChanged()
            lexiconStore.ensureFresh()
            state.termnessDraft = lexiconStore.termnessThreshold
        }
        .onChange(of: termPackManager.revision) { _, _ in lexiconStore.ensureFresh() }
        .onChange(of: glossaryStore.revision) { _, _ in lexiconStore.ensureFresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            if lexiconStore.reloadLibraryIfChanged() {
                actions.note(t("已重新读取在 Finder 中修改过的词库文件", "Reloaded files changed in Finder"))
            }
        }
    }

    func openTier(_ tier: LexiconTier) {
        let target = LexiconSection.forTier(tier)
        state.section = state.showAllLayers || LexiconSection.simpleLayers.contains(target) ? target : .tree
    }

    func closeGuide() {
        state.guideStep = nil
        state.guideSeen = true
    }

    @ViewBuilder
    var sectionDetail: some View {
        switch state.section {
        case .pool where !state.showAllLayers:
            poolSection
            learnedSection
        case .session: sessionSection
        case .pinned: pinnedSection
        case .hits: hitsSection
        case .tree: treeSection
        case .pool: poolSection
        case .learned: learnedSection
        case .presets: presetsSection
        case .sources: sourcesSection
        case .mine: mineSection
        }
    }

    private func noticeBanner(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "info.circle.fill").foregroundStyle(.tint)
            Text(text)
                .font(.caption)
                .fixedSize(horizontal: false, vertical: true)
            Spacer()
            Button(t("知道了", "Got it")) { lexiconStore.lastNotice = nil }
                .controlSize(.small)
        }
        .padding(12)
        .background(Color.accentColor.opacity(0.10), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    // MARK: - Budget bar (always visible)

    var budgetSpecs: [(id: String, label: String, spec: TermInjectionSpec)] {
        [
            ("whisper", t("Whisper 字幕", "Whisper"), .whisper(modelID: settings.subtitleModel)),
            ("vision", t("截图 OCR (Vision)", "OCR (Vision)"), .appleVision),
            ("vlm", t("MLX 精识别", "MLX VLM"), .vlm(modelID: settings.selectedVLMModel)),
            ("translation", t("翻译", "Translation"), .translation(engineKey: settings.translationEngine.backendKey, modelID: settings.selectedTranslationModel)),
        ]
    }

    static func tierColor(_ tier: LexiconTier) -> Color { LexiconPalette.tier(tier) }

    private func lexiconPipelineStrip(ui: PipelineStripUIState) -> some View {
        let current = budgetSpecs.first { $0.id == state.budgetTarget } ?? budgetSpecs[0]
        let scope = LexiconStore.scope(for: current.spec)
        let session = SessionTermsCodec.canonicalTerms(settings.subtitleCustomHotwords)
        let alloc = lexiconStore.previewAllocation(for: current.spec, scope: scope, sessionTerms: session)
        let learnedCount = lexiconStore.stats.values.reduce(0) { $0 + $1.learnedVariants.count }
        let pinnedCount = lexiconStore.selection.pinned.count
        let domainCount = lexiconStore.selectedCount(scope: scope)
        let bp = PipelineBlueprintFactory.lexiconLayers(
            sessionTermCount: session.count,
            learnedCount: learnedCount,
            pinnedCount: pinnedCount,
            domainCount: domainCount,
            budgetUsed: alloc.used,
            budgetLimit: max(1, current.spec.capacity),
            postCorrectEnabled: settings.subtitlePhoneticCorrectionEnabled,
            lang: lang
        )
        return InteractivePipelineView(
            blueprint: bp,
            snapshot: .idle,
            uiState: ui,
            lang: lang,
            hoverStyle: settings.buttonHoverStyle,
            onToggleNode: { stage, enabled in
                if stage == .lexPostCorrect {
                    settings.subtitlePhoneticCorrectionEnabled = enabled
                }
            }
        ) { node in
            VStack(alignment: .leading, spacing: DS.Space.s) {
                if let target = lexiconSection(for: node.id) {
                    Button(t("切换到此层查看", "Open this layer")) {
                        if !LexiconSection.simpleLayers.contains(target), target.isLayer {
                            state.showAllLayers = true
                        }
                        state.section = target
                        ui.closeConfig()
                    }
                    .controlSize(.small)
                }
                if node.id == .lexPostCorrect {
                    Toggle(t("启用音近自动纠错", "Enable phonetic correction"), isOn: $settings.subtitlePhoneticCorrectionEnabled)
                        .controlSize(.small)
                }
            }
        }
    }

    private func lexiconSection(for stage: PipelineStageID) -> LexiconSection? {
        switch stage {
        case .lexSessionTerms: .session
        case .lexLearned: .learned
        case .lexPinned: .pinned
        case .lexDomainPacks: .tree
        case .lexPostCorrect: .pool
        default: nil
        }
    }

    private var budgetCard: some View {
        let current = budgetSpecs.first { $0.id == state.budgetTarget } ?? budgetSpecs[0]
        let scope = LexiconStore.scope(for: current.spec)
        let session = SessionTermsCodec.canonicalTerms(settings.subtitleCustomHotwords)
        let alloc = lexiconStore.previewAllocation(for: current.spec, scope: scope, sessionTerms: session)
        let showBar = current.spec.capacity > 0 && !current.spec.isPerSegment

        return SettingsCard(
            t("每个模型的提示名额", "Prompt room per model"),
            info: t("识别前，模型的提示里只放得下有限的词（Whisper 约 224 token）。条上每段颜色是一类词占的名额；鼠标移到色块上看具体是哪些词，点色块或图例打开那一类。放不下的勾选词不会浪费，识别完以后会用来自动纠错。",
                    "Before recognition a model's prompt holds a limited number of terms (Whisper about 224 tokens). Each colour is one kind of term; hover a segment to see its terms, click it or the legend to open that kind. Checked terms that don't fit are used to correct the output afterwards.")
        ) {
            VStack(alignment: .leading, spacing: DS.Space.m) {
                OptionButtons(
                    t("看哪个模型", "Model"),
                    options: budgetSpecs.map { .init($0.id, $0.label) },
                    selection: Binding(get: { state.budgetTarget }, set: { state.budgetTarget = $0 })
                )

                if showBar {
                    budgetBar(alloc)
                    budgetLegend(alloc)
                }

                HStack(spacing: DS.Space.xs) {
                    HelpText(budgetSummary(current.spec, alloc))
                    InfoButton(budgetDetail(current.spec, alloc))
                }
            }
        }
        .searchTarget(t("每个模型的提示名额", "Prompt room per model"))
    }

    private func budgetBar(_ alloc: LexiconAllocation) -> some View {
        let usage = alloc.usageByTier
        let capacity = max(1, alloc.capacity)
        let unit = unitLabel(alloc.spec.unit)
        let tiers = LexiconTier.allCases.filter { (usage[$0] ?? 0) > 0 }
        return VStack(alignment: .leading, spacing: DS.captionGap) {
            HStack(spacing: DS.Space.s) {
                GeometryReader { geo in
                    HStack(spacing: 2) { // ui-lint: allow hairline gap between bar segments
                        ForEach(tiers, id: \.self) { tier in
                            let used = usage[tier] ?? 0
                            let hovered = state.hoveredTier == tier
                            RoundedRectangle(cornerRadius: DS.Radius.small, style: .continuous)
                                .fill(Self.tierColor(tier).opacity(state.hoveredTier == nil || hovered ? 1 : 0.45))
                                .overlay(RoundedRectangle(cornerRadius: DS.Radius.small, style: .continuous).stroke(Color.primary.opacity(hovered ? 0.55 : 0), lineWidth: 1))
                                .frame(width: max(4, (geo.size.width - CGFloat(tiers.count) * 2) * CGFloat(min(1, Double(used) / Double(capacity)))))
                                .onHover { inside in
                                    if inside { state.hoveredTier = tier } else if state.hoveredTier == tier { state.hoveredTier = nil }
                                }
                                .onTapGesture { openTier(tier) }
                        }
                        RoundedRectangle(cornerRadius: DS.Radius.small, style: .continuous).fill(LexiconPalette.track)
                    }
                }
                .frame(height: 12)
                Text(t("已用 \(alloc.used) / \(alloc.capacity) \(unit)", "\(alloc.used) / \(alloc.capacity) \(unit) used"))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .fixedSize()
            }
            budgetHoverDetail(alloc, unit: unit)
        }
    }

    /// The line under the bar: details of the segment under the pointer, or a hint.
    private func budgetHoverDetail(_ alloc: LexiconAllocation, unit: String) -> some View {
        let capacity = max(1, alloc.capacity)
        return Group {
            if let tier = state.hoveredTier, let used = alloc.usageByTier[tier] {
                let terms = alloc.terms(in: tier)
                let pct = Int((Double(used) / Double(capacity) * 100).rounded())
                HStack(alignment: .firstTextBaseline, spacing: DS.Space.s) {
                    Circle().fill(Self.tierColor(tier)).frame(width: 8, height: 8)
                    Text(LexiconPalette.plainTitle(tier, lang)).font(.caption.weight(.semibold))
                    Text(t("\(terms.count) 个词 · 约 \(used) \(unit) · 占 \(pct)%", "\(terms.count) terms · ≈\(used) \(unit) · \(pct)%"))
                        .font(.caption.monospacedDigit())
                    Text(terms.prefix(6).joined(separator: "、") + (terms.count > 6 ? t(" 等", " …") : ""))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            } else {
                Text(t("鼠标移到色块上看是哪些词", "Hover a segment to see its terms"))
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
        }
        .frame(height: 16, alignment: .leading)
    }

    private func budgetLegend(_ alloc: LexiconAllocation) -> some View {
        let usage = alloc.usageByTier
        return HStack(spacing: DS.Space.m) {
            ForEach(LexiconTier.allCases, id: \.self) { tier in
                Button {
                    openTier(tier)
                } label: {
                    HStack(spacing: DS.Space.xs) {
                        Circle().fill(Self.tierColor(tier)).frame(width: 8, height: 8)
                        Text("\(state.showAllLayers ? LexiconSection.forTier(tier).title(lang) : LexiconPalette.plainTitle(tier, lang)) \(usage[tier] ?? 0)")
                            .font(.caption)
                    }
                }
                .buttonStyle(.plain)
            }
            HStack(spacing: DS.Space.xs) {
                Circle().fill(Color.primary.opacity(0.15)).frame(width: 8, height: 8)
                Text(t("剩余 \(max(0, alloc.capacity - alloc.used))", "Free \(max(0, alloc.capacity - alloc.used))"))
                    .font(.caption)
            }
            Spacer()
        }
        .foregroundStyle(.secondary)
    }

    func unitLabel(_ unit: TermBudgetUnit) -> String {
        switch unit {
        case .tokens, .tokensPerSegment: "token"
        case .entries, .entriesPerSegment: t("条", "entries")
        }
    }

    /// One line under the bar.
    private func budgetSummary(_ spec: TermInjectionSpec, _ alloc: LexiconAllocation) -> String {
        switch spec.channel {
        case .none:
            return t("这个模型不用提示词，勾选的词只用于纠错", "No prompt; checked terms only correct the output")
        case .mtTermTemplate, .llmGlossary:
            return t("每段只带这一段里出现的词", "Each segment carries only the terms it mentions")
        case .whisperPrompt, .vlmPromptHint, .visionCustomWords:
            return t("提示里 \(alloc.frontTerms.count) 个词，另外 \(alloc.rearEntries.count) 个用于纠错", "\(alloc.frontTerms.count) in the prompt, \(alloc.rearEntries.count) for correction")
        }
    }

    /// The full explanation behind the ⓘ next to that line.
    private func budgetDetail(_ spec: TermInjectionSpec, _ alloc: LexiconAllocation) -> String {
        let name = spec.displayName
        let unit = unitLabel(spec.unit)
        switch spec.channel {
        case .none:
            return t(
                "\(name) 不接受提示词：已勾选的 \(alloc.selectedCount) 个词只在识别完以后用来自动纠错\(spec.modelID == "google" || spec.modelID == "microsoft" ? "；翻译前会先把原文里的术语换成指定译法" : "")。",
                "\(name) takes no prompt: all \(alloc.selectedCount) checked terms are only used to correct the output."
            )
        case .mtTermTemplate, .llmGlossary:
            return t(
                "\(name) 每段只带这一段里出现的词，每段最多 \(spec.capacity) \(unit)，所以没有固定名单。可用的词 \(alloc.selectedCount) 个。译文漏掉术语时会自动重译。",
                "\(name) gets only the terms each segment mentions (≤\(spec.capacity) \(unit) per segment); \(alloc.selectedCount) usable terms. Missing terms trigger a retry."
            )
        case .whisperPrompt, .vlmPromptHint, .visionCustomWords:
            return t(
                "已勾选 \(alloc.selectedCount) 个词，其中 \(alloc.frontTerms.count) 个放在提示里（\(alloc.used)/\(alloc.capacity) \(unit)），其余 \(alloc.rearEntries.count) 个在识别完以后用来自动纠错，不限数量。「自动挑的相关词」只在识别真实内容时才有，这里预览为 0。",
                "\(alloc.selectedCount) checked: \(alloc.frontTerms.count) in the prompt (\(alloc.used)/\(alloc.capacity) \(unit)), \(alloc.rearEntries.count) used for correction afterwards (unlimited). Live hits only appear on real content."
            )
        }
    }

    // MARK: - Section list

    private var sectionList: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(state.showAllLayers ? t("词经过的六层（从先到后）", "The six layers, in order") : t("词库做三件事", "What the lexicon does"))
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.leading, 8)
                .padding(.bottom, 4)
            ForEach(state.showAllLayers ? LexiconSection.allCases.filter(\.isLayer) : LexiconSection.simpleLayers) { section in
                sectionRow(section)
            }
            Divider().padding(.vertical, 8)
            Text(t("词从哪里来", "Where terms come from"))
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.leading, 8)
                .padding(.bottom, 4)
            ForEach(LexiconSection.allCases.filter { !$0.isLayer }) { section in
                sectionRow(section)
            }
            Divider().padding(.vertical, 8)
            VStack(alignment: .leading, spacing: 8) {
                Toggle(t("显示全部六层", "Show all six layers"), isOn: Binding(
                    get: { state.showAllLayers },
                    set: { on in
                        state.showAllLayers = on
                        if !on, !LexiconSection.simpleLayers.contains(state.section), state.section.isLayer {
                            state.section = state.section == .learned ? .pool : .tree
                        }
                    }
                ))
                .toggleStyle(.checkbox)
                .font(.caption)
                .help(t("把「钉住的词」「命中的词」「学到的纠错」也单独列出来，看清每个词按什么顺序放进提示", "List pinned, live hits and learned separately to see the order terms take"))
                Button {
                    state.guideStep = 0
                } label: {
                    Label(t("再看一遍介绍", "Show the introduction"), systemImage: "questionmark.circle")
                        .font(.caption)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.tint)
                Button {
                    UserLibrary.openFolder(lexiconStore.libraryURL)
                } label: {
                    Label(t("在 Finder 中打开资料库", "Open library in Finder"), systemImage: "folder")
                        .font(.caption)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.tint)
                .help(lexiconStore.libraryURL.path)
            }
            .padding(.leading, 8)
        }
    }

    private func sectionCount(_ section: LexiconSection) -> String {
        switch section {
        case .session: "\(SessionTermsCodec.canonicalTerms(settings.subtitleCustomHotwords).count)"
        case .pinned: "\(lexiconStore.selection.pinned.count)"
        case .hits: "\(Set(lexiconStore.recentHits.map(\.entryID)).count)"
        case .tree: compactCount(lexiconStore.selectedCount())
        case .pool: state.showAllLayers ? compactCount(lexiconStore.selectedCount()) : "\(lexiconStore.learnedCorrections.count)"
        case .learned: "\(lexiconStore.learnedCorrections.count)"
        case .presets: "\(lexiconStore.scenePresets.count)"
        case .sources: "\(termPackManager.installedPacks.count)"
        case .mine: "\(glossaryStore.profiles.count)"
        }
    }

    private func sectionRow(_ section: LexiconSection) -> some View {
        let selected = state.section == section
        return Button {
            state.section = section
        } label: {
            HStack(spacing: 8) {
                Image(systemName: section.systemImage)
                    .font(.system(size: 11))
                    .frame(width: 16)
                    .foregroundStyle(selected ? Color.white : (section.tier.map(Self.tierColor) ?? Color.accentColor))
                Text(state.showAllLayers ? section.title(lang) : section.simpleTitle(lang))
                    .font(.callout.weight(selected ? .semibold : .regular))
                    .lineLimit(1)
                Spacer(minLength: 2)
                Text(sectionCount(section))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(selected ? Color.white.opacity(0.85) : Color.secondary)
            }
            .padding(.horizontal, 8)
            .frame(height: 28)
            .background(selected ? Color.accentColor : Color.clear, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .foregroundStyle(selected ? Color.white : Color.primary)
            .contentShape(Rectangle())
        }
        .accessibilityAddTraits(selected ? [.isSelected] : [])
        .buttonStyle(.plain)
    }

    // MARK: - ① Session terms

    private var sessionSection: some View {
        sessionEditorCard
    }

    private var sessionEditorCard: some View {
        let active = lexiconStore.activeScenePreset

        return card(title: t("这次用的词", "This job's terms"), info: t("这次会议、视频或文档里特有的人名、产品名和缩写。它们排在提示的最前面，模型听到或看到时更容易写对。可以存成场景，下次直接切换。", "Names, products and abbreviations specific to this meeting, video or document. They go first in the prompt. Save them as a scene to switch back later.")) {
            VStack(alignment: .leading, spacing: DS.Space.l) {
                HStack(spacing: DS.Space.s) {
                    Text(t("场景", "Scene"))
                    scenePresetMenu
                    if let active {
                        Button(t("存回「\(active.name)」", "Save into \"\(active.name)\"")) {
                            lexiconStore.overwriteScenePreset(active.id, sessionTerms: settings.subtitleCustomHotwords)
                            actions.note(t("已更新场景「\(active.name)」", "Updated \"\(active.name)\""))
                        }
                        .disabled(active.sessionTerms == settings.subtitleCustomHotwords.trimmingCharacters(in: .whitespacesAndNewlines) && active.selection == nil)
                    }
                    Spacer()
                    Menu {
                        Button(t("存为新场景…", "Save as new scene…")) { state.showNewSceneField = true }
                        Button(t("管理场景…", "Manage scenes…")) { state.section = .presets }
                        Divider()
                        Button(t("清空这次用的词", "Clear this job's terms")) {
                            let previous = settings.subtitleCustomHotwords
                            settings.subtitleCustomHotwords = ""
                            actions.offerUndo(UndoableDeletion(message: t("已清空这次用的词", "Cleared this job's terms")) {
                                settings.subtitleCustomHotwords = previous
                                return true
                            })
                        }
                        .disabled(settings.subtitleCustomHotwords.isEmpty)
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .help(t("更多场景操作", "More scene actions"))
                }

                if state.showNewSceneField {
                    HStack(spacing: DS.Space.s) {
                        TextField(t("新场景名称（如 产品周会）", "New scene name"), text: Binding(get: { state.newPresetName }, set: { state.newPresetName = $0 }))
                            .textFieldStyle(.roundedBorder)
                            .frame(maxWidth: 220)
                            .onSubmit { saveNewScene() }
                        Toggle(t("连同领域词的勾选", "With domain checks"), isOn: Binding(get: { state.newPresetIncludesSelection }, set: { state.newPresetIncludesSelection = $0 }))
                            .toggleStyle(.checkbox)
                        Spacer()
                        Button(t("取消", "Cancel")) { state.showNewSceneField = false }
                        Button(t("保存", "Save")) { saveNewScene() }
                            .buttonStyle(.borderedProminent)
                            .disabled(state.newPresetName.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }

                SessionTermsEditor(
                    text: $settings.subtitleCustomHotwords,
                    state: state.termsEditor,
                    settings: settings,
                    lexiconStore: lexiconStore
                )
            }
        }
    }

    private func saveNewScene() {
        let preset = lexiconStore.createScenePreset(name: state.newPresetName, sessionTerms: settings.subtitleCustomHotwords, includeSelection: state.newPresetIncludesSelection)
        state.newPresetName = ""
        state.showNewSceneField = false
        actions.note(t("已保存场景「\(preset.name)」", "Saved \"\(preset.name)\""))
    }

    var scenePresetMenu: some View {
        Menu {
            if lexiconStore.scenePresets.isEmpty {
                Text(t("还没有场景预设", "No presets yet"))
            }
            ForEach(lexiconStore.scenePresets) { preset in
                Button(preset.selection == nil ? preset.name : "\(preset.name) · \(t("含勾选", "with selection"))") {
                    applyScene(preset.id)
                }
            }
            if lexiconStore.activeScenePresetID != nil {
                Divider()
                Button(t("不使用场景", "No scene")) { lexiconStore.clearActiveScenePreset() }
            }
        } label: {
            Text(lexiconStore.activeScenePreset?.name ?? t("未选择", "None"))
        }
        .fixedSize()
    }

    func applyScene(_ id: UUID) {
        let previousTerms = settings.subtitleCustomHotwords
        let previousSelection = lexiconStore.selection
        guard let preset = lexiconStore.applyScenePreset(id) else { return }
        settings.subtitleCustomHotwords = preset.sessionTerms
        onLexiconChanged()
        actions.offerUndo(UndoableDeletion(message: t("已切换到场景「\(preset.name)」", "Switched to \"\(preset.name)\"")) {
            settings.subtitleCustomHotwords = previousTerms
            lexiconStore.replaceSelection(previousSelection)
            lexiconStore.clearActiveScenePreset()
            return true
        })
    }

    // MARK: - ② Pinned

    private var pinnedSection: some View {
        let pinned = lexiconStore.pinnedEntries.sorted { $0.term.localizedStandardCompare($1.term) == .orderedAscending }
        return card(title: t("钉住的词", "Pinned terms"), info: t("钉住的词每次都会放进提示里，排在命中的词和勾选的领域词前面，会挤占它们的位置。语音转文字建议少钉或不钉。在常用领域词的词表里点图钉或右键即可钉住。", "Pinned terms always go into the prompt, before live hits and domain terms, and take their room. For speech, pin few or none. Pin from the domain term list (pin icon or right-click).")) {
            VStack(alignment: .leading, spacing: 8) {
                if pinned.isEmpty {
                    emptyNote(t("现在没有钉住的词。", "Nothing pinned."))
                } else {
                    HStack {
                        Text(t("共 \(pinned.count) 个", "\(pinned.count) pinned")).font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        Button(t("全部取消钉住", "Unpin all")) {
                            let ids = lexiconStore.selection.pinned
                            lexiconStore.unpin(ids)
                            onLexiconChanged()
                            actions.offerUndo(UndoableDeletion(message: t("已取消钉住 \(ids.count) 个词", "Unpinned \(ids.count)")) {
                                lexiconStore.pin(lexiconStore.tree.entries.filter { ids.contains($0.id) })
                                return true
                            })
                        }
                        .controlSize(.small)
                    }
                    VStack(spacing: 4) {
                        ForEach(pinned) { entry in
                            pinnedRow(entry)
                        }
                    }
                }
            }
        }
    }

    private func pinnedRow(_ entry: LexiconEntry) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "pin.fill").foregroundStyle(.orange).font(.caption)
            Text(entry.term).font(.callout)
            Text(folderName(of: entry)).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
            Spacer()
            Button(t("取消钉住", "Unpin")) {
                lexiconStore.unpin([entry.id])
                onLexiconChanged()
            }
            .controlSize(.small)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 6))
    }

    func folderName(of entry: LexiconEntry) -> String {
        var names: [String] = []
        for depth in 1...max(1, entry.path.count) where !entry.path.isEmpty {
            if let node = lexiconStore.tree.node(LexiconSelection.nodeKey(Array(entry.path.prefix(depth)))) {
                names.append(node.name)
            }
        }
        return names.joined(separator: " › ")
    }

    // MARK: - ③ Live hits

    private var hitsSection: some View {
        var seen = Set<String>()
        let unique = lexiconStore.recentHits.filter { seen.insert($0.entryID).inserted }
        return card(title: t("自动挑的相关词", "Related terms"), info: t("识别时，在已经识别出来的内容里真的出现过的勾选词。它们和当前内容最相关，所以优先放进提示。只在识别真实内容时才有。", "Checked terms that actually appear in what has been recognised so far. They are the most relevant, so they go into the prompt first. Only present during real recognition.")) {
            VStack(alignment: .leading, spacing: 8) {
                if unique.isEmpty {
                    emptyNote(t("还没有命中记录：做一次截图识别或翻译后再来看。", "No hits yet: run an OCR or translation first."))
                } else {
                    VStack(spacing: 4) {
                        ForEach(unique.prefix(150)) { hit in
                            hitRow(hit)
                        }
                    }
                }
            }
        }
    }

    private func hitRow(_ hit: LexiconHitRecord) -> some View {
        let entry = lexiconStore.tree.entries.first { $0.id == hit.entryID }
        let pinned = lexiconStore.selection.pinned.contains(hit.entryID)
        return HStack(spacing: 8) {
            Image(systemName: "bolt.fill").foregroundStyle(.green).font(.caption2)
            Text(hit.term).font(.callout)
            Text("\(hit.source) · \(hit.date.formatted(date: .omitted, time: .shortened))")
                .font(.caption2)
                .foregroundStyle(.secondary)
            Spacer()
            if let entry {
                Button(pinned ? t("已钉住", "Pinned") : t("钉住", "Pin")) {
                    lexiconStore.togglePin(entry)
                    onLexiconChanged()
                }
                .controlSize(.small)
                .disabled(pinned)
                Button(t("取消勾选", "Uncheck")) {
                    lexiconStore.setEntry(entry, selected: false)
                    onLexiconChanged()
                }
                .controlSize(.small)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 6))
    }

    // MARK: - ⑤ Correction pool

    private var poolSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            poolOverviewCard
            recentFixesCard
        }
    }

    private var poolOverviewCard: some View {
        card(title: t("自动纠错", "Automatic correction"), info: t("识别完以后，把读音或字形相近的错写改成词库里的写法。所有勾选的词都参与，不限数量，也不占提示名额。", "After recognition, look-alike and sound-alike mistakes are changed to the lexicon's spelling. Every checked term takes part, without limit and without using prompt room.")) {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(budgetSpecs, id: \.id) { item in
                    let alloc = lexiconStore.previewAllocation(for: item.spec, scope: LexiconStore.scope(for: item.spec))
                    HStack {
                        Text(item.label).font(.callout).frame(width: 150, alignment: .leading)
                        Text(t("参与纠错 \(compactCount(alloc.selectedCount)) 词", "\(compactCount(alloc.selectedCount)) terms in the pool"))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                        Spacer()
                    }
                }
                Divider()
                Toggle(t("字幕与会议转写：按读音自动纠错", "Subtitles & meetings: fix by sound"), isOn: $settings.subtitlePhoneticCorrectionEnabled)
                    .toggleStyle(.checkbox)
                HelpText(t("截图和翻译的纠错一直开启，只改把握很大的", "OCR and translation checks are always on, high confidence only"))
            }
        }
    }

    private var recentFixesCard: some View {
        card(title: t("最近自动改过的地方", "Recent automatic fixes")) {
            VStack(alignment: .leading, spacing: 8) {
                if lexiconStore.recentCorrections.isEmpty {
                    emptyNote(t("本次打开 App 以来还没有自动改过的地方。", "No automatic fixes since launch."))
                } else {
                    ForEach(lexiconStore.recentCorrections.prefix(80)) { record in
                        HStack(spacing: 8) {
                            Text(record.original).strikethrough().foregroundStyle(.red)
                            Image(systemName: "arrow.right").font(.caption2).foregroundStyle(.secondary)
                            Text(record.replacement).foregroundStyle(.green)
                            Text("\(record.source) · \(record.date.formatted(date: .omitted, time: .shortened))")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                            Spacer()
                            Button(t("以后别这样改", "Never do this")) {
                                lexiconStore.blockCorrection(original: record.original, replacement: record.replacement)
                                actions.note(t("以后不会再把「\(record.original)」改成「\(record.replacement)」", "Will no longer change \"\(record.original)\" to \"\(record.replacement)\""))
                            }
                            .controlSize(.small)
                        }
                        .font(.callout)
                    }
                }
                if !lexiconStore.blockedCorrections.isEmpty {
                    Divider().opacity(0.3)
                    Text(t("已禁止的改法（点箭头恢复）", "Blocked fixes (click to allow again)")).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    WrappingFlowLayout(horizontalSpacing: 6, verticalSpacing: 6) {
                        ForEach(lexiconStore.blockedCorrections.sorted(), id: \.self) { key in
                            HStack(spacing: 4) {
                                Text(key).font(.caption2)
                                Button {
                                    lexiconStore.unblockCorrection(key)
                                } label: {
                                    Image(systemName: "arrow.uturn.backward.circle").font(.caption2)
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Color.primary.opacity(0.06), in: Capsule())
                        }
                    }
                }
            }
        }
    }

    // MARK: - ⑥ Learned

    private var learnedSection: some View {
        let rows = lexiconStore.learnedCorrections
        return card(title: t("学到的纠错", "Learned corrections"), info: t("你在字幕校对里改过的错写会记在这里，以后所有模型识别出同样的错写都会自动改对。可以编辑、删除或导出。", "Mistakes you fixed while proofreading. From now on every model's output gets them corrected automatically. Edit, delete or export them here.")) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    HelpText(t("来自字幕校对和手动添加", "From proofreading and manual entries"))
                    InfoButton(t("来自字幕校对窗口、这次用的词里的「错 → 对」和下面的手动添加。文件在资料库的 \(UserLibrary.learnedFileName)，在 Finder 里改了会自动重新读取。", "From proofreading, wrong → right session terms and manual entries. File: Library/\(UserLibrary.learnedFileName); edits in Finder are reloaded."))
                    Spacer()
                    Button(t("在 Finder 中显示", "Reveal")) { UserLibrary.reveal(lexiconStore.learnedFileURL) }
                        .controlSize(.small)
                    Button(t("导出…", "Export…")) { exportLearned() }
                        .controlSize(.small)
                        .disabled(rows.isEmpty)
                }

                HStack(spacing: 8) {
                    TextField(t("识别错的写法（如 温凯街）", "Wrong form"), text: Binding(get: { state.learnWrong }, set: { state.learnWrong = $0 }))
                        .textFieldStyle(.roundedBorder)
                    Image(systemName: "arrow.right").font(.caption).foregroundStyle(.secondary)
                    TextField(t("正确写法（如 温开杰）", "Correct form"), text: Binding(get: { state.learnRight }, set: { state.learnRight = $0 }))
                        .textFieldStyle(.roundedBorder)
                    Button(t("添加", "Add")) {
                        let wrong = state.learnWrong
                        if let entry = lexiconStore.learnCorrection(wrong: wrong, right: state.learnRight) {
                            actions.note(t("已记住：\(wrong) → \(entry.term)", "Learned: \(wrong) → \(entry.term)"))
                            state.learnWrong = ""
                            state.learnRight = ""
                            onLexiconChanged()
                        }
                    }
                    .controlSize(.small)
                    .disabled(state.learnRight.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }

                if rows.isEmpty {
                    emptyNote(t("还没有学到的纠错。在字幕校对里改一个词并勾选「同时记进领域词库」，就会出现在这里。", "Nothing learned yet."))
                } else {
                    VStack(spacing: 4) {
                        ForEach(rows) { row in
                            learnedRow(row)
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func learnedRow(_ row: LearnedCorrection) -> some View {
        if state.editingLearnedID == row.id {
            HStack(spacing: 8) {
                TextField(t("错写（逗号分隔）", "Wrong forms (comma separated)"), text: Binding(get: { state.learnedDraftWrong }, set: { state.learnedDraftWrong = $0 }))
                    .textFieldStyle(.roundedBorder)
                Image(systemName: "arrow.right").font(.caption).foregroundStyle(.secondary)
                TextField(t("正确写法", "Correct"), text: Binding(get: { state.learnedDraftRight }, set: { state.learnedDraftRight = $0 }))
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 150)
                Button(t("保存", "Save")) {
                    let wrong = state.learnedDraftWrong.components(separatedBy: CharacterSet(charactersIn: ",，、;；\n"))
                    lexiconStore.updateLearned(row.id, right: state.learnedDraftRight, wrong: wrong)
                    state.editingLearnedID = nil
                    onLexiconChanged()
                }
                .controlSize(.small)
                Button(t("取消", "Cancel")) { state.editingLearnedID = nil }
                    .controlSize(.small)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Color.accentColor.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
        } else {
            HStack(spacing: 8) {
                Text(row.wrong.isEmpty ? "—" : row.wrong.joined(separator: "、"))
                    .foregroundStyle(.red.opacity(0.85))
                    .lineLimit(2)
                Image(systemName: "arrow.right").font(.caption).foregroundStyle(.secondary)
                Text(row.right).fontWeight(.medium)
                if row.isNewTerm {
                    Text(t("新词", "new term")).font(.caption2).padding(.horizontal, 4).padding(.vertical, 0).background(Color.accentColor.opacity(0.15), in: Capsule())
                }
                Spacer()
                Text(row.updatedAt.formatted(date: .abbreviated, time: .omitted)).font(.caption2).foregroundStyle(.secondary)
                Button {
                    state.editingLearnedID = row.id
                    state.learnedDraftRight = row.right
                    state.learnedDraftWrong = row.wrong.joined(separator: "，")
                } label: {
                    Image(systemName: "pencil")
                }
                .buttonStyle(.borderless)
                .help(t("编辑", "Edit"))
                Button {
                    actions.offerUndo(lexiconStore.deleteLearned([row.id]))
                    onLexiconChanged()
                } label: {
                    Image(systemName: "trash")
                }
                .buttonStyle(.borderless)
                .help(t("删除（可撤销）", "Delete (undoable)"))
            }
            .font(.callout)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 6))
        }
    }

    private func exportLearned() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = UserLibrary.learnedFileName
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try lexiconStore.exportLearned(to: url)
            actions.note(t("已导出到 \(url.lastPathComponent)", "Exported to \(url.lastPathComponent)"))
        } catch {
            actions.note(error.localizedDescription)
        }
    }

    // MARK: - Shared helpers

    func card<Content: View>(title: String, info: String? = nil, @ViewBuilder content: () -> Content) -> some View {
        SettingsCard(title, info: info, content: content)
            .searchTarget(title)
    }

    func emptyNote(_ text: String) -> some View {
        HelpText(text)
            .padding(.vertical, DS.Space.xs)
    }

    /// 18,749 → 1.9万 / 18.7k.
    func compactCount(_ n: Int) -> String {
        if n < 10_000 { return n.formatted() }
        return t(String(format: "%.1f万", Double(n) / 10_000), String(format: "%.1fk", Double(n) / 1_000))
    }

    static func checkboxSymbol(_ state: LexiconNodeState) -> String {
        switch state {
        case .all: "checkmark.square.fill"
        case .partial: "minus.square.fill"
        case .none: "square"
        }
    }
}
