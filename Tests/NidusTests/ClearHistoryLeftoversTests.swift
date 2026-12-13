//
//  ClearHistoryLeftoversTests.swift
//  Nidus
//
//  0.8.3 review: Clear history removes names from the session file's
//  backup, from an end that could still be undone, and from the copies
//  Nidus set aside.
//

import Foundation
import Testing
@testable import Nidus

@MainActor
@Suite("Clear history leaves no names behind")
struct ClearHistoryLeftoversTests {
    private func folder() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("clear-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func holds(_ url: URL, _ text: String) -> Bool {
        guard let data = try? Data(contentsOf: url) else { return false }
        return String(decoding: data, as: UTF8.self).contains(text)
    }

    @Test func theBackupAndAnUndoableEndAreCleared() throws {
        let dir = try folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let clock = TestClock()
        let store = FileSessionStore(url: dir.appendingPathComponent("session.json"), now: { clock.now })
        let engine = SessionEngine(store: store, now: { clock.now })
        engine.start(plan(30))
        engine.initializeActivity()
        clock.advance(2)
        engine.recordActivity(appID: "app.word", appName: "Word", title: "Secret draft", seconds: 2)
        engine.checkpoint()
        clock.advance(2)
        engine.recordActivity(appID: "app.word", appName: "Word", title: "Secret draft", seconds: 2)
        engine.checkpoint()
        engine.end()
        #expect(engine.canUndoEnd)
        #expect(holds(store.backupURL, "Secret draft"), "the backup is the save before the end")

        engine.clearCurrentActivity()
        #expect(!engine.canUndoEnd, "undoing would bring back what was cleared")
        #expect(!engine.undoEnd())
        #expect(!holds(store.backupURL, "Secret draft"))
        #expect(!holds(store.url, "Secret draft"))
    }

    @Test func turningNamesOffAlsoScrubsTheBackupAndTheUndoableEnd() throws {
        let dir = try folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let clock = TestClock()
        let store = FileSessionStore(url: dir.appendingPathComponent("session.json"), now: { clock.now })
        let engine = SessionEngine(store: store, now: { clock.now })
        engine.start(plan(30))
        engine.initializeActivity()
        clock.advance(2)
        engine.recordActivity(appID: "app.word", appName: "Word", title: "Secret draft", seconds: 2)
        engine.checkpoint()
        clock.advance(2)
        engine.checkpoint()
        engine.end()
        engine.removeCurrentActivityTitles()
        #expect(!holds(store.backupURL, "Secret draft"))
        #expect(engine.undoEnd())
        #expect(engine.session?.activitySegments?.allSatisfy { $0.title == nil } == true)
    }

    @Test func setAsideCopiesAreRemoved() throws {
        let dir = try folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let historyURL = dir.appendingPathComponent("history.json")
        let history = FocusHistory(url: historyURL)
        history.append(StatsTests.entry(0, minutes: 25))
        history.flush()
        let unreadable = dir.appendingPathComponent("history.unreadable-1.json")
        let pending = dir.appendingPathComponent("history.pending-2.json")
        let session = dir.appendingPathComponent("session.unreadable-3.json")
        let other = dir.appendingPathComponent("notes.json")
        for file in [unreadable, pending, session, other] { try Data("Secret draft".utf8).write(to: file) }

        #expect(history.clear().isEmpty)
        history.flush()
        let store = FileSessionStore(url: dir.appendingPathComponent("session.json"))
        #expect(store.removeSetAsideCopies().isEmpty)
        for file in [historyURL, unreadable, pending, session] {
            #expect(!FileManager.default.fileExists(atPath: file.path), "\(file.lastPathComponent) is gone")
        }
        #expect(FileManager.default.fileExists(atPath: other.path), "a file Nidus didn't set aside stays")
    }

    @Test func daysSetAsideAsUnreadableAreRemovedWithTheDays() throws {
        let dir = try folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let day = dir.appendingPathComponent("2026-12-01.json")
        let corrupt = dir.appendingPathComponent("2026-12-01.json.corrupt-1765000000")
        let other = dir.appendingPathComponent("readme.json.corrupt-1")
        for file in [day, corrupt, other] { try Data("Secret draft".utf8).write(to: file) }
        let store = ActivityDayStore(directory: dir)
        store.enqueue(.clear)
        store.flush()
        #expect(!FileManager.default.fileExists(atPath: day.path))
        #expect(!FileManager.default.fileExists(atPath: corrupt.path))
        #expect(FileManager.default.fileExists(atPath: other.path))
    }
}
