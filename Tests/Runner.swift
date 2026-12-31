import AppKit

@main
enum Runner {
    @MainActor static func main() async throws {
        let suites: [(String, @MainActor () async throws -> Void)] = [
            ("safe", { try SafetyTests.run() }),
            ("pdfops", { try PDFOpsTests.run() }),
            ("batch", { try await BatchTests.run() }),
            ("catalog", { try CatalogTests.run() }),
            ("pages", { try await PageTests.run() }),
            ("layout", { try LayoutTests.run() }),
            ("notes", { try await AnnotationTests.run() }),
            ("tables", { try TableTests.run() }),
            ("editable", { try SlideTests.run() }),
            ("hybrid", { try HybridTests.run() }),
            ("formats", { try FormatTests.run() }),
            ("inputs", { try InputTests.run() }),
            ("openformats", { try OpenFormatTests.run() }),
            ("officebatch", { try OfficeBatchTests.run() }),
            ("scan", { try ScanTests.run() }),
            ("pictures", { try PictureTests.run() }),
            ("cutout", { try CutoutTests.run() }),
            ("cards", { try CardTests.run() }),
            ("print", { try PrintingTests.run() }),
            ("find", { try await FindTests.run() }),
            ("compare", { try await ComparisonTests.run() }),
            ("visual", { try VisualTests.run() }),
            ("forms", { try await FormTests.run() }),
            ("codes", { try CodeTests.run() }),
            ("unicode", { try UnicodeTests.run() }),
            ("marks", { try MarkTests.run() }),
            ("sections", { try await SectionTests.run() }),
            ("bulk", { try BulkTests.run() }),
            ("continue", { try await ContinueTests.run() }),
            ("native", { try NativeOfficeTests.run() }),
            ("presets", { try await PresetTests.run() }),
            ("budget", { try BudgetTests.run() }),
            ("estimates", { try await CompressionPreviewTests.run() }),
            ("wordlayout", { try WordLayoutTests.run() }),
            ("board", { try await PageBoardTests.run() }),
            ("resources", { try ImageResourceTests.run() }),
            ("clip", { try await ClipTests.run() }),
            ("damage", { try await DamageTests.run() }),
            ("cancel", { try await CancellationTests.run() }),
            ("drops", { try await DropOrderTests.run() }),
            ("svg", { try SVGTests.run() }),
            ("wheel", { try await WheelTests.run() }),
            ("worksheet", { try await WorksheetTests.run() }),
            ("tablevision", { try await TableVisionTests.run() }),
            ("privacy", { try PrivacyTests.run() }),
            ("bundle", { try BundleCheck.run(requireOffice:true) }),
            ("joins", { try await JoinBatchTests.run() }),
            ("proofrun", { try await ProofRunTests.run() }),
            ("large", { try LargeDocumentTests.run() }),
            ("trim", { try await AutoTrimTests.run() }),
            ("transfer", { try await TransferTests.run() }),
            ("nested", { try NestedCompressionTests.run() }),
            ("ranges", { try PageSelectionTests.run() }),
            ("content", { try ContentEditingTests.run() }),
            ("editworkflow", { try await ContentWorkflowTests.run() }),
            ("contentruns", { try ContentRunTests.run() }),
            ("rewrite", { try await BulkRewriteTests.run() }),
            ("scrollpages", { try ScrollPagesTests.run() }),
            ("scrollauto", { try await ScrollPagesTests.workflow() }),
            ("navigate", { try await NavigationTests.run() }),
            ("select", { try SelectionTests.extract() }),
            ("selectflow", { try await SelectionTests.workflow() }),
            ("selectedit", { try await SelectionEditTests.run() }),
            ("filesize", { try await SizeSplitTests.run() }),
            ("area", { try await AreaTests.run() }),
            ("papers", { try await PaperTests.run() }),
            ("paragraph", { try await ParagraphTests.run() }),
            ("parapick", { try await ParagraphPickTests.run() }),
            ("illustrations", { try await IllustrationTests.run() }),
            ("delivery", { try await DeliveryTests.run() }),
            ("review", { try await ReviewTests.run() }),
            ("excerpt", { try ExcerptTests.run() }),
            ("reports", { try ReportTests.run() }),
            ("reportflow", { try await ReportTests.workflow() }),
            ("revisit", { try await RevisitTests.run() }),
            ("index", { try await ReviewIndexTests.run() }),
            ("package", { try PackageTests.run() }),
            ("slim", { try OfficeSlimTests.run() }),
            ("slimflow", { try await SlimFlowTests.run() }),
            ("input", { try IntegerInputTests.run() }),
            ("placed", { try PlacementTests.run() }),
            ("assets", { try AssetTests.run() }),
            ("gallery", { try await GalleryTests.run() }),
            ("assembly", { try AssemblyTests.run() }),
            ("wordnotes", { try WordStoryTests.run() }),
            ("wordboundaries", { try WordBoundaryTests.run() }),
            ("slideassembly", { try SlideAssemblyTests.run() }),
            ("bookassembly", { try BookAssemblyTests.run() }),
            ("assemblyflow", { try await AssemblyFlowTests.run() }),
            ("dragorder", { try DragOrderTests.run() }),
            ("bookreview", { try await BookReviewTests.run() }),
            ("assemblyguards", { try AssemblyGuardTests.run() }),
            ("rowbook", { try RowBookTests.run() }),
            ("rowstack", { try RowStackTests.run() }),
            ("rowpair", { try RowPairTests.run() }),
            ("rowoutput", { try RowOutputTests.run() }),
            ("rowflow", { try await RowFlowTests.run() }),
            ("rowbrowser", { try RowBrowserTests.run() }),
            ("rowkeys", { try RowKeyTests.run() }),
            ("bookmarks", { try BookmarkTests.run() }),
            ("samples", { try await Samples.run() }),
            ("workflow", { try await WorkflowTests.main() }),
            ("engine", { try EngineTests.main() }),
            ("crop", { CropTests.main() }),
            ("word", { try await WordTests.main() }),
            ("effects", { try EffectsTests.main() }),
            ("office", { try OfficeTests.main() }),
            ("text", { try TextTests.main() }),
            ("quick", { try await QuickTests.main() }),
        ]
        let args = Set(CommandLine.arguments.dropFirst())
        let unknown = args.subtracting(suites.map { $0.0 })
        if !unknown.isEmpty {
            FileHandle.standardError.write(Data(("未知测试组 " + unknown.sorted().joined(separator:", ") + "\n").utf8))
            exit(2)
        }
        var passed = 0
        let started = Date()
        for (name, suite) in suites where args.isEmpty || args.contains(name) {
            if name == "samples" && ProcessInfo.processInfo.environment["TOOLKIT_SAMPLES"] != "1" { continue }
            print("▶ \(name)")
            do { try await suite() }
            catch {
                FileHandle.standardError.write(Data("FAIL \(name)  \(error.localizedDescription)\n".utf8))
                exit(1)
            }
            passed += 1
        }
        print("PASS  \(passed) suites  \(String(format: "%.2f", Date().timeIntervalSince(started)))s")
    }
}
