import LocalOCRCore
import SwiftUI

struct OnboardingView: View {
    @Bindable var settings: AppSettings
    let downloadManager: ModelDownloadManager
    let uiState: UIInteractionState
    let onFinish: () -> Void

    private var installedIDs: Set<String> {
        Set(uiState.discoveredModels.vlmModels.map(\.id) + uiState.discoveredModels.layoutModels.map(\.id))
    }

    private var missingSelectedRepos: [String] {
        ModelCatalog.recommendedItems
            .map(\.id)
            .filter { uiState.selectedOnboardingRepos.contains($0) && !installedIDs.contains($0) }
    }

    var body: some View {
        GlassEffectContainer(spacing: 14) {
            VStack(alignment: .leading, spacing: 14) {
                headerSection

                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("按需下载高精度 MLX 模型（GitHub 安装包不含任何重型模型）")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)

                        ForEach(ModelCatalog.recommendedItems) { item in
                            modelRow(item)
                        }
                    }
                    .padding(.vertical, 2)
                }

                Toggle("使用国内镜像加速下载 (hf-mirror.com)", isOn: $settings.useHFMirror)
                    .font(.callout)

                if downloadManager.isDownloading || !downloadManager.statusMessage.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        if let progress = downloadManager.progress {
                            ProgressView(value: progress)
                        }
                        Text(downloadManager.statusMessage)
                            .font(.caption)
                            .foregroundStyle(downloadManager.lastError != nil ? Color.red : Color.secondary)
                            .lineLimit(2)
                    }
                    .padding(10)
                    .glassEffect(.clear, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }

                footerButtons
            }
            .padding(20)
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var headerSection: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(LinearGradient(colors: [.cyan, .indigo], startPoint: .topLeading, endPoint: .bottomTrailing))
                    .frame(width: 48, height: 48)
                Image(systemName: "text.viewfinder")
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(.white)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text("欢迎使用 LocalOCR")
                    .font(.title3.weight(.bold))
                Text("内置 Apple Vision 已可零配置秒识纯文本；下载推荐的 MLX 模型后，即可解锁表格 Markdown、公式与双层 PDF 批量识别。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func modelRow(_ item: CatalogModelItem) -> some View {
        let isInstalled = installedIDs.contains(item.id)
        let isSelected = uiState.selectedOnboardingRepos.contains(item.id)

        return Button {
            guard !isInstalled && !downloadManager.isDownloading else { return }
            if isSelected {
                uiState.selectedOnboardingRepos.remove(item.id)
            } else {
                uiState.selectedOnboardingRepos.insert(item.id)
            }
        } label: {
            HStack(spacing: 10) {
                Image(systemName: isInstalled ? "checkmark.seal.fill" : (isSelected ? "checkmark.circle.fill" : "circle"))
                    .font(.system(size: 16))
                    .foregroundStyle(isInstalled ? Color.green : (isSelected ? Color.accentColor : Color.secondary))

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(item.displayName)
                            .font(.callout.weight(.semibold))
                        if item.isRecommendedDefault {
                            Text("推荐")
                                .font(.caption2.weight(.semibold))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1)
                                .background(.tint.opacity(0.18), in: Capsule())
                        }
                    }
                    Text(item.description)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }

                Spacer()

                Text(isInstalled ? "已安装" : item.sizeDescription)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(isInstalled ? Color.green : Color.secondary)
            }
            .padding(11)
            .glassEffect(.clear, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private var footerButtons: some View {
        HStack {
            if downloadManager.isDownloading {
                Button("取消下载") {
                    downloadManager.cancel()
                }
                .buttonStyle(.glass)
            } else if !missingSelectedRepos.isEmpty {
                Button {
                    downloadManager.download(
                        repoIDs: missingSelectedRepos,
                        ocrBasePath: settings.ocrBasePath,
                        useMirror: settings.useHFMirror
                    ) {
                        uiState.refreshModels(ocrBasePath: settings.ocrBasePath)
                    }
                } label: {
                    Label("一键下载所选模型 (\(missingSelectedRepos.count))", systemImage: "arrow.down.circle.fill")
                }
                .buttonStyle(.glassProminent)
            }

            Spacer()

            Button(missingSelectedRepos.isEmpty ? "开始使用 LocalOCR" : "稍后再说，先用 Vision") {
                settings.hasCompletedOnboarding = true
                onFinish()
            }
            .buttonStyle(.glass)
        }
    }
}
