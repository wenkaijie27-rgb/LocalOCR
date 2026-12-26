import Foundation

// MARK: - Real Blueprint Builders for All 6 Picktype Pipelines

@MainActor
public enum PipelineBlueprintFactory {
    private static func modelName(for role: ModelRole, modelID: String, lang: AppLanguage) -> String {
        let trimmed = modelID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return L10n.t("已停用", "Off", lang)
        }
        if let entry = ModelCatalog.entry(id: trimmed) {
            return entry.localizedName(lang)
        }
        return URL(fileURLWithPath: trimmed).lastPathComponent
    }

    // 1. Video / Audio Subtitles
    public static func subtitles(
        settings: AppSettings,
        ffmpegReady: Bool,
        whisperReady: Bool,
        lexiconCount: Int,
        lang: AppLanguage? = nil
    ) -> PipelineBlueprint {
        let activeLang = lang ?? settings.appLanguage
        let vadOn = !settings.selectedVADModel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let hasHotwords = !settings.subtitleCustomHotwords.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let lexOn = lexiconCount > 0 || hasHotwords
        let proofreadOn = settings.subtitleLLMProofreadMode != .off
        let translateOn = settings.subtitleTranslateMode != .none

        let nodes: [PipelineNodeSpec] = [
            PipelineNodeSpec(
                id: .subExtractAudio,
                titleZh: "提取音轨", titleEn: "Extract Audio",
                summaryZh: "分离 16kHz 单声道语音", summaryEn: "Prepare 16kHz mono speech track",
                detailZh: "从视频或音频中解码出清晰的 16kHz 单声道波形，供后续检测与转写使用。",
                detailEn: "Decodes a clean 16kHz mono waveform from media files for detection and transcription.",
                bypassEffectZh: "核心步骤，无法跳过。", bypassEffectEn: "Core step; cannot be skipped.",
                systemImage: "waveform.path.ecg",
                category: .tool,
                isOptional: false,
                engineLabel: "FFmpeg",
                isReady: ffmpegReady,
                isEnabled: true
            ),
            PipelineNodeSpec(
                id: .subVAD,
                titleZh: "找人声片段", titleEn: "Find Speech",
                summaryZh: "跳过静音与背景噪声", summaryEn: "Skip silence and background noise",
                detailZh: "先找出有人说话的时间段，再分段送去转写，减少静音幻觉并提升长视频稳定性。",
                detailEn: "Detects active speech segments first to prevent hallucinations on silence.",
                bypassEffectZh: "整段音频将直接送去转写。", bypassEffectEn: "The entire audio track goes straight to transcription.",
                systemImage: "waveform.and.magnifyingglass",
                category: .model,
                modelRole: .voiceActivity,
                isOptional: true,
                engineLabel: modelName(for: .voiceActivity, modelID: settings.selectedVADModel, lang: activeLang),
                isReady: vadOn,
                isEnabled: vadOn
            ),
            PipelineNodeSpec(
                id: .subTranscribe,
                titleZh: "语音转文字", titleEn: "Transcribe",
                summaryZh: "将语音转为带时间轴字幕", summaryEn: "Convert speech into timed cues",
                detailZh: "使用当前选定的语音转写模型生成原始字幕文本与时间轴。",
                detailEn: "Runs the selected speech recognition model to produce raw timed subtitle cues.",
                bypassEffectZh: "核心步骤，无法跳过。", bypassEffectEn: "Core step; cannot be skipped.",
                systemImage: "captions.bubble",
                category: .model,
                modelRole: .transcribe,
                isOptional: false,
                engineLabel: modelName(for: .transcribe, modelID: settings.subtitleModel, lang: activeLang),
                isReady: whisperReady,
                isEnabled: true
            ),
            PipelineNodeSpec(
                id: .subLexiconPrompt,
                titleZh: "词库前排提示", titleEn: "Prompt Terms",
                summaryZh: "把人名和术语放到提示最前", summaryEn: "Bias model with key names & terms",
                detailZh: "优先将本次只言片语、常用纠错和领域术语塞入识别提示，提高专有名词命中率。",
                detailEn: "Places session terms, learned fixes, and domain words ahead of the model prompt.",
                bypassEffectZh: "模型仅凭通用词表识别专有名词。", bypassEffectEn: "Uses only the model's general vocabulary.",
                systemImage: "text.badge.star",
                category: .lexicon,
                isOptional: true,
                engineLabel: lexiconCount > 0 ? L10n.t("\(lexiconCount) 词启用", "\(lexiconCount) terms", activeLang) : L10n.t("未启用词库", "No terms", activeLang),
                isReady: true,
                isEnabled: lexOn
            ),
            PipelineNodeSpec(
                id: .subSpeakers,
                titleZh: "区分说话人", titleEn: "Speakers",
                summaryZh: "为每句字幕标出说话人", summaryEn: "Attribute lines to each speaker",
                detailZh: "按声纹聚类区分不同说话人，并在导出字幕或会议纪要时保留说话人标记。",
                detailEn: "Clusters voices across the recording to label speakers in subtitles and minutes.",
                bypassEffectZh: "导出字幕不标注说话人。", bypassEffectEn: "Subtitles are exported without speaker labels.",
                systemImage: "person.2.wave.2",
                category: .model,
                modelRole: .speakers,
                isOptional: true,
                engineLabel: modelName(for: .speakers, modelID: settings.selectedSpeakersModel, lang: activeLang),
                isReady: !settings.selectedSpeakersModel.isEmpty,
                isEnabled: settings.subtitleSpeakerLabels
            ),
            PipelineNodeSpec(
                id: .subPhoneticFix,
                titleZh: "同音快纠", titleEn: "Sound-alike Fix",
                summaryZh: "本地修正读音相近错字", summaryEn: "Fix homophones locally",
                detailZh: "依据词库与历史校对记忆，快速修正读音相近的专有名词拼写错误。",
                detailEn: "Applies fast phonetic matching from the lexicon and past proofreading edits.",
                bypassEffectZh: "保留转写模型的原始拼写。", bypassEffectEn: "Keeps raw spelling from transcription.",
                systemImage: "wand.and.stars.inverse",
                category: .lexicon,
                isOptional: true,
                engineLabel: L10n.t("本地词库规则", "Local lexicon", activeLang),
                isReady: true,
                isEnabled: settings.subtitlePhoneticCorrectionEnabled
            ),
            PipelineNodeSpec(
                id: .subLLMProofread,
                titleZh: "上下文精校", titleEn: "Context Proofread",
                summaryZh: "结合前后句修正术语", summaryEn: "Refine terms using context",
                detailZh: "按需或全文调用语言模型，结合上下句语义统一术语写法与标点断句。",
                detailEn: "Uses a language model on demand or full text to refine terminology and punctuation.",
                bypassEffectZh: "跳过大模型二次精校。", bypassEffectEn: "Skips language-model proofreading.",
                systemImage: "text.magnifyingglass",
                category: .model,
                isOptional: true,
                engineLabel: settings.subtitleProofreadProvider == .customAPI
                    ? settings.customAPIModel
                    : modelName(for: .translateLocal, modelID: settings.effectiveProofreadModel, lang: activeLang),
                isReady: true,
                isEnabled: proofreadOn
            ),
            PipelineNodeSpec(
                id: .subTranslate,
                titleZh: "字幕翻译", titleEn: "Translate",
                summaryZh: "生成译文或双语对照字幕", summaryEn: "Create translated or bilingual cues",
                detailZh: "保留原始时间轴与断句结构，按设定人设和术语表翻译为目标语言。",
                detailEn: "Translates cues while preserving timing and respecting glossary rules.",
                bypassEffectZh: "仅导出原语言字幕文件。", bypassEffectEn: "Exports original-language subtitles only.",
                systemImage: "character.bubble",
                category: .model,
                modelRole: .translateLocal,
                isOptional: true,
                engineLabel: settings.translationEngine.localizedShortLabel(activeLang),
                isReady: true,
                isEnabled: translateOn
            ),
        ]

        return PipelineBlueprint(
            kind: .subtitles,
            titleZh: "视频字幕流水线",
            titleEn: "Subtitle pipeline",
            input: PipelineEndpointDescriptor(
                titleZh: "音视频", titleEn: "Media",
                subtitleZh: "拖入视频/音频", subtitleEn: "Drop media",
                systemImage: "film",
                acceptsFileDrop: true
            ),
            nodes: nodes,
            output: PipelineEndpointDescriptor(
                titleZh: "字幕文件", titleEn: "Subtitles",
                subtitleZh: "SRT / ASS / VTT", subtitleEn: "SRT / ASS / VTT",
                systemImage: "doc.text",
                acceptsFileDrop: false
            )
        )
    }

    // 2. Batch OCR & Comic Translation
    public static func batchOCR(
        settings: AppSettings,
        mlxReady: Bool,
        lexiconCount: Int,
        lang: AppLanguage? = nil
    ) -> PipelineBlueprint {
        let activeLang = lang ?? settings.appLanguage
        let layoutOn = !settings.selectedLayoutModel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let cropOn = !settings.selectedCropTextModel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let inpaintOn = !settings.selectedInpaintModel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let wantComicTr = settings.batchFormats.contains(.translatedPDF) || settings.batchFormats.contains(.translatedCBZ)
        let translateOn = settings.batchTranslateEnabled || wantComicTr
        let lexTMOn = lexiconCount > 0 || settings.translationMemoryEnabled

        let nodes: [PipelineNodeSpec] = [
            PipelineNodeSpec(
                id: .batchIngest,
                titleZh: "页面分流", titleEn: "Page Router",
                summaryZh: "拆分文档页面与漫画归档", summaryEn: "Split PDFs, images & CBZ archives",
                detailZh: "读取输入文件并展开为逐页图像，判断每页适合系统识别还是精细识别。",
                detailEn: "Expands inputs into page images and routes each page to the right engine.",
                bypassEffectZh: "核心步骤，无法跳过。", bypassEffectEn: "Core step; cannot be skipped.",
                systemImage: "rectangle.stack",
                category: .tool,
                isOptional: false,
                engineLabel: settings.batchEngineMode.localizedDisplayName(activeLang),
                isReady: true,
                isEnabled: true
            ),
            PipelineNodeSpec(
                id: .batchLayout,
                titleZh: "版面与气泡", titleEn: "Layout Split",
                summaryZh: "识别栏位、表格与对话框", summaryEn: "Detect columns, tables & bubbles",
                detailZh: "分析复杂页面的阅读顺序、表格公式区域和漫画气泡边界。",
                detailEn: "Analyzes reading order, tables, formulas, and comic speech bubbles.",
                bypassEffectZh: "不做版面分块，直接整页识别。", bypassEffectEn: "Skips layout detection and reads whole pages.",
                systemImage: "square.grid.2x2",
                category: .model,
                modelRole: .layout,
                isOptional: true,
                engineLabel: modelName(for: .layout, modelID: settings.selectedLayoutModel, lang: activeLang),
                isReady: layoutOn,
                isEnabled: layoutOn
            ),
            PipelineNodeSpec(
                id: .batchRecognize,
                titleZh: "主力文字识别", titleEn: "Recognize",
                summaryZh: "提取正文、表格与公式", summaryEn: "Extract body text, tables & math",
                detailZh: "结合系统识别与本地视觉模型完成逐页文字识别，兼顾速度与复杂版面准确度。",
                detailEn: "Combines built-in recognition and local visual models for high-accuracy OCR.",
                bypassEffectZh: "核心步骤，无法跳过。", bypassEffectEn: "Core step; cannot be skipped.",
                systemImage: "doc.text.viewfinder",
                category: .model,
                modelRole: .fineOCR,
                isOptional: false,
                engineLabel: modelName(for: .fineOCR, modelID: settings.selectedVLMModel, lang: activeLang),
                isReady: mlxReady || settings.batchEngineMode == .vision,
                isEnabled: true
            ),
            PipelineNodeSpec(
                id: .batchCropText,
                titleZh: "小字补读", titleEn: "Small Text",
                summaryZh: "重读竖排、拟声与手写小块", summaryEn: "Re-read tiny crops & lettering",
                detailZh: "针对漫画手写、拟声字或模糊小字裁片进行补充识别，降低漏字率。",
                detailEn: "Re-reads small or stylized crops such as comic lettering and sound effects.",
                bypassEffectZh: "仅使用主力识别结果。", bypassEffectEn: "Uses only primary OCR output.",
                systemImage: "text.viewfinder",
                category: .model,
                modelRole: .cropText,
                isOptional: true,
                engineLabel: modelName(for: .cropText, modelID: settings.selectedCropTextModel, lang: activeLang),
                isReady: cropOn,
                isEnabled: cropOn
            ),
            PipelineNodeSpec(
                id: .batchLexiconTM,
                titleZh: "词库与记忆", titleEn: "Glossary & TM",
                summaryZh: "复用译名表与历史译句", summaryEn: "Reuse terminology & past translations",
                detailZh: "先匹配本地翻译记忆缓存，并把已勾选领域术语注入翻译提示。",
                detailEn: "Reuses cached translation memory and injects selected domain terms.",
                bypassEffectZh: "每次独立翻译，不复用译名与缓存。", bypassEffectEn: "Translates fresh without glossary or memory.",
                systemImage: "books.vertical",
                category: .lexicon,
                isOptional: true,
                engineLabel: lexiconCount > 0 ? L10n.t("\(lexiconCount) 词启用", "\(lexiconCount) terms", activeLang) : L10n.t("翻译记忆", "Memory", activeLang),
                isReady: true,
                isEnabled: lexTMOn
            ),
            PipelineNodeSpec(
                id: .batchInpaint,
                titleZh: "擦字补画", titleEn: "Erase & Fill",
                summaryZh: "抹除原字并还原漫画底图", summaryEn: "Remove source text & restore art",
                detailZh: "在做漫画或排版文档原位翻译时，先抹去原文字并修补背景纹理。",
                detailEn: "Erases original lettering and reconstructs background artwork for typesetting.",
                bypassEffectZh: "改用纯底色块覆盖原文字。", bypassEffectEn: "Covers original text with a flat background fill.",
                systemImage: "wand.and.rays",
                category: .model,
                modelRole: .inpaint,
                isOptional: true,
                engineLabel: modelName(for: .inpaint, modelID: settings.selectedInpaintModel, lang: activeLang),
                isReady: inpaintOn,
                isEnabled: inpaintOn
            ),
            PipelineNodeSpec(
                id: .batchTranslate,
                titleZh: "翻译与排版", titleEn: "Translate",
                summaryZh: "译制文档或回填气泡译文", summaryEn: "Translate docs or comic bubbles",
                detailZh: "翻译文本块并在漫画/排版文档中原位排入译文（支持竖排与拟声策略）。",
                detailEn: "Translates blocks and typesets them back into documents or comic bubbles.",
                bypassEffectZh: "仅导出原文识别结果。", bypassEffectEn: "Exports recognized source text only.",
                systemImage: "character.bubble",
                category: .model,
                modelRole: .translateLocal,
                isOptional: true,
                engineLabel: settings.translationEngine.localizedShortLabel(activeLang),
                isReady: true,
                isEnabled: translateOn
            ),
            PipelineNodeSpec(
                id: .batchExport,
                titleZh: "封装导出", titleEn: "Export",
                summaryZh: "输出双层文档与文本文件", summaryEn: "Write searchable PDFs & text",
                detailZh: "按所选格式在原文件旁生成双层可搜索 PDF、Markdown、译制版 PDF 或 CBZ。",
                detailEn: "Writes searchable PDFs, Markdown, or translated editions beside each source.",
                bypassEffectZh: "核心步骤，无法跳过。", bypassEffectEn: "Core step; cannot be skipped.",
                systemImage: "square.and.arrow.up",
                category: .output,
                isOptional: false,
                engineLabel: L10n.t("\(settings.batchFormats.count) 种格式", "\(settings.batchFormats.count) formats", activeLang),
                isReady: true,
                isEnabled: true
            ),
        ]

        return PipelineBlueprint(
            kind: .batchOCR,
            titleZh: "批量识别与漫画流水线",
            titleEn: "Batch OCR & comic pipeline",
            input: PipelineEndpointDescriptor(
                titleZh: "文档 / 漫画", titleEn: "Docs / Comics",
                subtitleZh: "PDF / 图片 / CBZ", subtitleEn: "PDF / Img / CBZ",
                systemImage: "doc.viewfinder",
                acceptsFileDrop: true
            ),
            nodes: nodes,
            output: PipelineEndpointDescriptor(
                titleZh: "成品文件", titleEn: "Outputs",
                subtitleZh: "PDF / MD / CBZ", subtitleEn: "PDF / MD / CBZ",
                systemImage: "folder.badge.gearshape",
                acceptsFileDrop: false
            )
        )
    }

    // 3. Document Format Conversion (Full & Lite)
    public static func documentConvert(
        settings: AppSettings,
        options: DocumentConversionOptions,
        isLite: Bool,
        pandocReady: Bool,
        typstReady: Bool,
        lang: AppLanguage? = nil
    ) -> PipelineBlueprint {
        let activeLang = lang ?? settings.appLanguage
        let translateOn = options.translateMode != .off

        let nodes: [PipelineNodeSpec] = [
            PipelineNodeSpec(
                id: .docParse,
                titleZh: "文档解析", titleEn: "Parse",
                summaryZh: "读取结构、标题、图片与表格", summaryEn: "Extract structure, images & tables",
                detailZh: "根据源格式与所选框架解析文档内容，保留章节、列表、表格及附件包。",
                detailEn: "Parses source files with the selected engine while keeping structure and media.",
                bypassEffectZh: "核心步骤，无法跳过。", bypassEffectEn: "Core step; cannot be skipped.",
                systemImage: "doc.text.magnifyingglass",
                category: .tool,
                isOptional: false,
                engineLabel: options.parseFramework.localizedLabel(activeLang),
                isReady: pandocReady || options.parseFramework == .nativeFast,
                isEnabled: true
            ),
            PipelineNodeSpec(
                id: .docPolish,
                titleZh: "排版精修", titleEn: "Layout Polish",
                summaryZh: "修复断行、层级与表格格式", summaryEn: "Clean line wraps & headings",
                detailZh: "调用语言模型清理扫描件或网页转换后的多余换行、错乱标题和表格。",
                detailEn: "Uses a language model to fix broken paragraphs, headings, and messy tables.",
                bypassEffectZh: "直接保留原始解析结构。", bypassEffectEn: "Keeps raw parsed Markdown structure.",
                systemImage: "sparkles",
                category: .model,
                isOptional: true,
                engineLabel: isLite ? L10n.t("云端接口", "Cloud API", activeLang) : L10n.t("本地/云端精修", "Local / Cloud", activeLang),
                isReady: true,
                isEnabled: options.aiPolishLayout
            ),
            PipelineNodeSpec(
                id: .docTranslate,
                titleZh: "转换并翻译", titleEn: "Translate",
                summaryZh: "生成译文或双语对照文档", summaryEn: "Produce translated or bilingual text",
                detailZh: "跳过代码块与分隔线，逐段翻译正文并按所选模式重组输出。",
                detailEn: "Translates prose blocks while preserving code fences and layout.",
                bypassEffectZh: "保持文档原语言导出。", bypassEffectEn: "Exports the document in its source language.",
                systemImage: "character.bubble",
                category: .model,
                isOptional: true,
                engineLabel: options.translateMode.localizedLabel(activeLang),
                isReady: true,
                isEnabled: translateOn
            ),
            PipelineNodeSpec(
                id: .docExport,
                titleZh: "排版导出", titleEn: "Render Export",
                summaryZh: "生成目标格式与矢量分页", summaryEn: "Build target format & pages",
                detailZh: "通过原生排版引擎、Pandoc 或 Typst 输出印刷级 PDF、EPUB3、Word 等。",
                detailEn: "Renders print-ready PDF, EPUB3, DOCX, HTML, or Markdown.",
                bypassEffectZh: "核心步骤，无法跳过。", bypassEffectEn: "Core step; cannot be skipped.",
                systemImage: "doc.richtext",
                category: .output,
                isOptional: false,
                engineLabel: typstReady && options.outputFormat == .pdf && options.pdfEngine == .typst
                    ? "Typst"
                    : options.outputFormat.shortBadge,
                isReady: true,
                isEnabled: true
            ),
        ]

        return PipelineBlueprint(
            kind: .documentConvert,
            titleZh: "文档转换流水线",
            titleEn: "Document conversion pipeline",
            input: PipelineEndpointDescriptor(
                titleZh: "源文档", titleEn: "Source",
                subtitleZh: "MD / PDF / Word", subtitleEn: "MD / PDF / DOCX",
                systemImage: "doc.badge.plus",
                acceptsFileDrop: true
            ),
            nodes: nodes,
            output: PipelineEndpointDescriptor(
                titleZh: "目标文档", titleEn: "Result",
                subtitleZh: options.outputFormat.shortBadge, subtitleEn: options.outputFormat.shortBadge,
                systemImage: "doc.checkmark",
                acceptsFileDrop: false
            )
        )
    }

    // 4. Media Format Conversion (Full & Lite)
    public static func mediaConvert(
        options: MediaConversionOptions,
        ffmpegReady: Bool,
        hwAccelReady: Bool,
        lang: AppLanguage
    ) -> PipelineBlueprint {
        let trimOn = options.trimStartSeconds != nil || options.trimEndSeconds != nil
        let isCopy = options.videoEncoder == .streamCopy && !options.container.isAudioOnly

        let transcodeSummaryZh = isCopy ? L10n.t("无损直拷原始流", "Remux streams losslessly", .zhHans) : L10n.t("按设定画质与音质重新编码", "Encode with target video & audio", .zhHans)
        let transcodeSummaryEn = isCopy ? "Remux streams losslessly" : "Encode with target video & audio"

        let nodes: [PipelineNodeSpec] = [
            PipelineNodeSpec(
                id: .mediaProbe,
                titleZh: "媒体探针", titleEn: "Inspect",
                summaryZh: "读取编码、分辨率、帧率与时长", summaryEn: "Read codec, size, FPS & duration",
                detailZh: "先解析源文件的音视频轨道元数据，用于估算体积与选择最佳转码参数。",
                detailEn: "Probes container and stream metadata to estimate size and optimal flags.",
                bypassEffectZh: "核心步骤，无法跳过。", bypassEffectEn: "Core step; cannot be skipped.",
                systemImage: "info.circle",
                category: .tool,
                isOptional: false,
                engineLabel: "ffprobe",
                isReady: ffmpegReady,
                isEnabled: true
            ),
            PipelineNodeSpec(
                id: .mediaTrim,
                titleZh: "区间裁切", titleEn: "Trim",
                summaryZh: "按起止时间截取片段", summaryEn: "Cut by start and end timestamps",
                detailZh: "仅截取指定时间区间内的画面与声音，缩短后续转码耗时。",
                detailEn: "Extracts only the chosen time range before transcoding.",
                bypassEffectZh: "保留完整音视频时长。", bypassEffectEn: "Keeps the full media duration.",
                systemImage: "scissors",
                category: .tool,
                isOptional: true,
                engineLabel: trimOn ? L10n.t("已设区间", "Range set", lang) : L10n.t("未裁切", "Full length", lang),
                isReady: ffmpegReady,
                isEnabled: trimOn
            ),
            PipelineNodeSpec(
                id: .mediaTranscode,
                titleZh: "编码转码", titleEn: "Transcode",
                summaryZh: transcodeSummaryZh,
                summaryEn: transcodeSummaryEn,
                detailZh: "支持 Apple 硬件加速、无损换壳、帧率分辨率调整及音频响度归一化。",
                detailEn: "Supports hardware acceleration, lossless remux, scaling, and loudness normalization.",
                bypassEffectZh: "核心步骤，无法跳过。", bypassEffectEn: "Core step; cannot be skipped.",
                systemImage: isCopy ? "arrow.left.arrow.right" : "cpu",
                category: .tool,
                isOptional: false,
                engineLabel: isCopy
                    ? L10n.t("无损换壳", "Remux", lang)
                    : (hwAccelReady ? L10n.t("硬件加速", "HW Accel", lang) : "FFmpeg"),
                isReady: ffmpegReady,
                isEnabled: true
            ),
            PipelineNodeSpec(
                id: .mediaMux,
                titleZh: "封装输出", titleEn: "Package",
                summaryZh: "写入目标容器并校验完成", summaryEn: "Write container and verify",
                detailZh: "将处理后的画面与音轨重新封装进目标容器格式，不覆盖原文件。",
                detailEn: "Muxes processed streams into the selected container without overwriting input.",
                bypassEffectZh: "核心步骤，无法跳过。", bypassEffectEn: "Core step; cannot be skipped.",
                systemImage: "shippingbox",
                category: .output,
                isOptional: false,
                engineLabel: options.container.fileExtension.uppercased(),
                isReady: ffmpegReady,
                isEnabled: true
            ),
        ]

        return PipelineBlueprint(
            kind: .mediaConvert,
            titleZh: "音视频转码流水线",
            titleEn: "Media conversion pipeline",
            input: PipelineEndpointDescriptor(
                titleZh: "源文件", titleEn: "Media",
                subtitleZh: "MP4 / MOV / WAV", subtitleEn: "MP4 / MOV / WAV",
                systemImage: "film.stack",
                acceptsFileDrop: true
            ),
            nodes: nodes,
            output: PipelineEndpointDescriptor(
                titleZh: "转码成品", titleEn: "Output",
                subtitleZh: options.container.fileExtension.uppercased(), subtitleEn: options.container.fileExtension.uppercased(),
                systemImage: "checkmark.seal",
                acceptsFileDrop: false
            )
        )
    }

    // 5. Screenshot OCR (Full: 4 nodes incl. local refine; Lite: 3 nodes)
    public static func screenshotOCR(
        settings: AppSettings,
        isLite: Bool,
        mlxReady: Bool,
        lang: AppLanguage? = nil
    ) -> PipelineBlueprint {
        let activeLang = lang ?? settings.appLanguage
        var nodes: [PipelineNodeSpec] = [
            PipelineNodeSpec(
                id: .shotFreeze,
                titleZh: "定格屏幕", titleEn: "Freeze Screen",
                summaryZh: "留住弹出菜单与悬停提示", summaryEn: "Keep menus & tooltips visible",
                detailZh: "按下快捷键瞬间先抓取当前画面定格，避免点击时下拉菜单或气泡收起。",
                detailEn: "Captures the frame instantly so open menus and popovers stay frozen while selecting.",
                bypassEffectZh: "直接拉起实时框选截屏。", bypassEffectEn: "Uses live interactive region capture.",
                systemImage: "snowflake",
                category: .tool,
                isOptional: true,
                engineLabel: "ScreenCaptureKit",
                isReady: true,
                isEnabled: settings.freezeScreenOnCapture
            ),
            PipelineNodeSpec(
                id: .shotVision,
                titleZh: "系统快速识字", titleEn: "Built-in OCR",
                summaryZh: "立即提取文字并写入剪贴板", summaryEn: "Read text fast and copy",
                detailZh: "调用 macOS 原生识别框架在本地快速读出截图文字，结果先复制到剪贴板。",
                detailEn: "Uses macOS Vision to extract text locally and copy it right away.",
                bypassEffectZh: "核心步骤，无法跳过。", bypassEffectEn: "Core step; cannot be skipped.",
                systemImage: "eye",
                category: .model,
                isOptional: false,
                engineLabel: "Apple Vision",
                isReady: true,
                isEnabled: true
            ),
        ]

        if !isLite {
            nodes.append(
                PipelineNodeSpec(
                    id: .shotFineMLX,
                    titleZh: "本地精细重识", titleEn: "Fine Refine",
                    summaryZh: "复杂表格公式二次精读", summaryEn: "Re-read tables & formulas",
                    detailZh: "当截图包含表格、公式或竖排混排时，自动升级本地大模型重写并更新剪贴板。",
                    detailEn: "Automatically upgrades complex layouts, tables, or math to the local fine OCR model.",
                    bypassEffectZh: "只使用系统快速识别结果。", bypassEffectEn: "Uses only built-in Vision OCR output.",
                    systemImage: "sparkles.rectangle.stack",
                    category: .model,
                    modelRole: .fineOCR,
                    isOptional: true,
                    engineLabel: modelName(for: .fineOCR, modelID: settings.selectedVLMModel, lang: activeLang),
                    isReady: mlxReady,
                    isEnabled: settings.routingMode != .visionOnly
                )
            )
        }

        nodes.append(
            PipelineNodeSpec(
                id: .shotTranslate,
                titleZh: "即时翻译", titleEn: "Translate",
                summaryZh: "在悬浮窗和弹窗显示译文", summaryEn: "Show translation in HUD & popover",
                detailZh: "识别完成后同步翻译为目标语言，可选将译文直接写入剪贴板。",
                detailEn: "Translates recognized text into your target language and optionally copies it.",
                bypassEffectZh: "识别后仅保留原文。", bypassEffectEn: "Keeps recognized source text only.",
                systemImage: "character.bubble",
                category: .model,
                modelRole: isLite ? nil : .translateLocal,
                isOptional: true,
                engineLabel: settings.translationEngine.localizedShortLabel(activeLang),
                isReady: true,
                isEnabled: settings.autoTranslateScreenshot
            )
        )

        return PipelineBlueprint(
            kind: .screenshotOCR,
            titleZh: "截屏识别流水线",
            titleEn: "Screenshot OCR pipeline",
            input: PipelineEndpointDescriptor(
                titleZh: "屏幕 / 图片", titleEn: "Capture / Img",
                subtitleZh: "截屏或拖入图片", subtitleEn: "Capture or drop",
                systemImage: "viewfinder",
                acceptsFileDrop: true
            ),
            nodes: nodes,
            output: PipelineEndpointDescriptor(
                titleZh: "剪贴板", titleEn: "Clipboard",
                subtitleZh: "原文 / 译文", subtitleEn: "Text / Tr",
                systemImage: "doc.on.clipboard",
                acceptsFileDrop: false
            )
        )
    }

    // 6. Lexicon 6-Layer Architecture Pipeline
    public static func lexiconLayers(
        sessionTermCount: Int,
        learnedCount: Int,
        pinnedCount: Int,
        domainCount: Int,
        budgetUsed: Int,
        budgetLimit: Int,
        postCorrectEnabled: Bool,
        lang: AppLanguage
    ) -> PipelineBlueprint {
        let nodes: [PipelineNodeSpec] = [
            PipelineNodeSpec(
                id: .lexSessionTerms,
                titleZh: "这次用的词", titleEn: "Session Terms",
                summaryZh: "临时输入的人名与项目缩写", summaryEn: "Ad-hoc names & acronyms",
                detailZh: "当前任务专属词汇，拥有最高优先级，最先进入识别与翻译提示。",
                detailEn: "Highest-priority terms entered for this specific video, meeting, or document.",
                bypassEffectZh: "本层为空时自动跳过。", bypassEffectEn: "Skipped automatically when empty.",
                systemImage: "text.badge.star",
                category: .lexicon,
                isOptional: true,
                engineLabel: L10n.t("\(sessionTermCount) 词", "\(sessionTermCount) terms", lang),
                isReady: true,
                isEnabled: sessionTermCount > 0
            ),
            PipelineNodeSpec(
                id: .lexLearned,
                titleZh: "个人纠错记忆", titleEn: "Learned Fixes",
                summaryZh: "记住你在校对里改过的词", summaryEn: "Past proofreading corrections",
                detailZh: "每次在字幕校对中修改过的错字都会记在本层，下次自动优先纠正。",
                detailEn: "Automatically records mistakes you corrected while proofreading.",
                bypassEffectZh: "不应用历史个人纠错记录。", bypassEffectEn: "Skips remembered personal edits.",
                systemImage: "brain.head.profile",
                category: .lexicon,
                isOptional: true,
                engineLabel: L10n.t("\(learnedCount) 条", "\(learnedCount) items", lang),
                isReady: true,
                isEnabled: learnedCount > 0
            ),
            PipelineNodeSpec(
                id: .lexPinned,
                titleZh: "置顶常用词", titleEn: "Pinned Terms",
                summaryZh: "固定排在前排的核心专名", summaryEn: "Always-prioritized core names",
                detailZh: "被你置顶的高频词汇不受领域词挤占，长期稳居提示前排。",
                detailEn: "Pinned vocabulary stays near the front of every model prompt.",
                bypassEffectZh: "不保留额外置顶优先权。", bypassEffectEn: "No extra pinning priority.",
                systemImage: "pin",
                category: .lexicon,
                isOptional: true,
                engineLabel: L10n.t("\(pinnedCount) 词", "\(pinnedCount) terms", lang),
                isReady: true,
                isEnabled: pinnedCount > 0
            ),
            PipelineNodeSpec(
                id: .lexDomainPacks,
                titleZh: "领域词库", titleEn: "Domain Packs",
                summaryZh: "已勾选的开源或自建词树", summaryEn: "Checked domain lexicon folders",
                detailZh: "按行业和子文件夹组织的术语集合，按相关度补足剩余提示名额。",
                detailEn: "Hierarchical industry glossaries that fill remaining prompt space.",
                bypassEffectZh: "仅使用个人词，不读取领域包。", bypassEffectEn: "Uses personal terms without domain packs.",
                systemImage: "books.vertical",
                category: .lexicon,
                isOptional: true,
                engineLabel: L10n.t("\(domainCount) 词", "\(domainCount) terms", lang),
                isReady: true,
                isEnabled: domainCount > 0
            ),
            PipelineNodeSpec(
                id: .lexBudgetGate,
                titleZh: "提示名额闸门", titleEn: "Prompt Budget",
                summaryZh: "按上限分流前排与后纠错", summaryEn: "Split front prompt & post pool",
                detailZh: "模型提示长度有限：装得下的放前面引导识别，装不下的自动转入后置纠错池。",
                detailEn: "Fits the top-priority words inside the prompt limit and sends the rest to post-correction.",
                bypassEffectZh: "核心机制，无法跳过。", bypassEffectEn: "Core mechanism; cannot be skipped.",
                systemImage: "gauge.with.needle",
                category: .tool,
                isOptional: false,
                engineLabel: "\(budgetUsed) / \(budgetLimit)",
                isReady: true,
                isEnabled: true
            ),
            PipelineNodeSpec(
                id: .lexPostCorrect,
                titleZh: "后置纠错池", titleEn: "Post Correct",
                summaryZh: "识别后再修正同音与形近词", summaryEn: "Fix look-alike & sound-alike errors",
                detailZh: "即使词量超过提示上限，也会在识别完成后兜底修正读音和字形相近的错写。",
                detailEn: "Catches overflow terms after recognition via phonetic and spelling similarity.",
                bypassEffectZh: "超出提示名额的词不再生效。", bypassEffectEn: "Overflow terms won't be corrected after recognition.",
                systemImage: "wand.and.stars",
                category: .lexicon,
                isOptional: true,
                engineLabel: L10n.t("音近 / 形近", "Phonetic / Edit", lang),
                isReady: true,
                isEnabled: postCorrectEnabled
            ),
        ]

        return PipelineBlueprint(
            kind: .lexiconLayers,
            titleZh: "领域词库六层管道",
            titleEn: "Lexicon 6-layer pipeline",
            input: PipelineEndpointDescriptor(
                titleZh: "词库来源", titleEn: "Sources",
                subtitleZh: "词包与手输", subtitleEn: "Packs & notes",
                systemImage: "tray.full",
                acceptsFileDrop: false
            ),
            nodes: nodes,
            output: PipelineEndpointDescriptor(
                titleZh: "各引擎共用", titleEn: "All Engines",
                subtitleZh: "字幕 / 识字 / 翻译", subtitleEn: "Sub / OCR / Tr",
                systemImage: "arrow.triangle.branch",
                acceptsFileDrop: false
            )
        )
    }
}
