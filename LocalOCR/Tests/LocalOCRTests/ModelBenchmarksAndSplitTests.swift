import Foundation
import Testing
@testable import LocalOCRCore

@Suite("Phase 2 · Split model pages, sub-roles & third-party benchmarks")
struct ModelBenchmarksAndSplitTests {
    @Test("Bundled benchmarks.json validates cleanly and covers every recommended curated model")
    func bundledBenchmarksValidAndCoverRecommended() throws {
        let doc = try #require(ModelBenchmarkCatalog.bundled)
        #expect(doc.validationErrors().isEmpty)
        #expect(!doc.sources.isEmpty)
        #expect(!doc.entries.isEmpty)

        for model in CuratedModelCatalog.entries where model.isRecommendedDefault {
            let bench = ModelBenchmarkCatalog.benchmark(for: model)
            #expect(bench != nil, "Missing benchmark for recommended model \(model.role.rawValue) | \(model.id)")
        }
    }

    @Test("Quantized MLX variants are marked as base-weight references while full-precision originals are not")
    func quantizedBaseWeightFlag() {
        let quant = ModelEntry(
            id: "mlx-community/PaddleOCR-VL-1.6-5bit",
            displayName: "PaddleOCR-VL-1.6-5bit",
            englishDisplayName: "PaddleOCR-VL-1.6-5bit",
            role: .fineOCR,
            source: .hfRepo,
            sizeDescription: "~774 MB",
            description: "test",
            englishDescription: "test"
        )
        let full = ModelEntry(
            id: "PaddlePaddle/PaddleOCR-VL-1.6",
            displayName: "PaddleOCR-VL-1.6",
            englishDisplayName: "PaddleOCR-VL-1.6",
            role: .fineOCR,
            source: .hfRepo,
            sizeDescription: "~1.9 GB",
            description: "test",
            englishDescription: "test"
        )
        let qBench = ModelBenchmarkCatalog.benchmark(for: quant)
        let fBench = ModelBenchmarkCatalog.benchmark(for: full)
        #expect(qBench?.isQuantizedBaseReference == true)
        #expect(fBench?.isQuantizedBaseReference == false)
        #expect(qBench?.primarySource.id == "omnidocbench")
    }

    @Test("Longest matching pattern wins for versioned families and primarySources returns valid leaderboard links")
    func longestPatternMatchAndSources() {
        let v16 = ModelEntry(
            id: "mlx-community/PaddleOCR-VL-1.6-5bit",
            displayName: "PaddleOCR-VL-1.6",
            englishDisplayName: "PaddleOCR-VL-1.6",
            role: .fineOCR,
            source: .hfRepo,
            sizeDescription: "",
            description: "",
            englishDescription: ""
        )
        let v18 = ModelEntry(
            id: "mlx-community/PaddleOCR-VL-1.8-bf16",
            displayName: "PaddleOCR-VL-1.8",
            englishDisplayName: "PaddleOCR-VL-1.8",
            role: .fineOCR,
            source: .hfRepo,
            sizeDescription: "",
            description: "",
            englishDescription: ""
        )
        #expect((ModelBenchmarkCatalog.benchmark(for: v18)?.entry.primaryScore ?? 0) > (ModelBenchmarkCatalog.benchmark(for: v16)?.entry.primaryScore ?? 0))

        let sources = ModelBenchmarkCatalog.primarySources(for: .transcribe)
        #expect(sources.contains { $0.id == "aishell1" })
        #expect(sources.contains { $0.id == "open_asr" })
        #expect(sources.allSatisfy { $0.linkURL != nil })
    }

    @Test("ModelSortMode exposes localized titles and benchmarks resolve every role's leaderboard source")
    func sortModesAndAllRoleSources() {
        #expect(ModelSortMode.allCases.count == 4)
        for mode in ModelSortMode.allCases {
            #expect(!mode.localizedTitle(.zhHans).isEmpty)
            #expect(!mode.localizedTitle(.en).isEmpty)
            #expect(mode.localizedTitle(.zhHans) != mode.localizedTitle(.en))
        }
        for role in ModelRole.allCases where !role.isComingSoon {
            #expect(!ModelBenchmarkCatalog.primarySources(for: role).isEmpty, "No benchmark source for role \(role.rawValue)")
        }
    }
}
