//
//  StatsExportExclusionTests.swift
//  Nidus
//
//  0.8.3 review: Stats' JSON (and CSV) export leaves out apps excluded from
//  Activity, as Activity's own export does, and the saved history keeps them.
//

import Foundation
import Testing
@testable import Nidus

@Suite("Stats export applies Activity's exclusions")
struct StatsExportExclusionTests {
    private func session() -> SessionEntry {
        let start = Date(timeIntervalSinceReferenceDate: 800_000_000)
        let hidden = "com.example.Secret"
        return SessionEntry(
            start: start, end: start.addingTimeInterval(1800), focused: 1800, planned: 1800, outcome: .completed,
            foreground: [hidden: 600, "com.microsoft.Word": 1200],
            names: [hidden: "Secret App", "com.microsoft.Word": "Word"],
            activity: [FocusActivity(appID: hidden, appName: "Secret App", site: "secret.example", title: "Private plan", seconds: 600),
                       FocusActivity(appID: "com.microsoft.Word", appName: "Word", title: "Chapter 2", seconds: 1200)],
            activitySegments: [FocusActivitySegment(start: start, end: start.addingTimeInterval(600), appID: hidden,
                                                    appName: "Secret App", site: "secret.example", title: "Private plan",
                                                    url: "https://secret.example/plan"),
                               FocusActivitySegment(start: start.addingTimeInterval(600), end: start.addingTimeInterval(1800),
                                                    appID: "com.microsoft.Word", appName: "Word", title: "Chapter 2")])
    }

    @Test func theJSONHoldsNothingOfAnExcludedApp() throws {
        let original = session()
        let exported = original.hiding(["com.example.Secret"])
        let text = String(decoding: try HistoryExport.json([exported]), as: UTF8.self)
        for leak in ["Secret App", "Private plan", "secret.example", "com.example.Secret"] {
            #expect(!text.contains(leak), "\(leak) is not in the file")
        }
        #expect(text.contains("Chapter 2"))
        #expect(original.activity?.count == 2, "the saved history is left as it was")
    }

    @Test func aNameStillUsedByABlockStays() {
        var entry = session()
        entry.blocks = ["com.example.Secret": 2]
        #expect(entry.hiding(["com.example.Secret"]).names["com.example.Secret"] == "Secret App")
    }
}
