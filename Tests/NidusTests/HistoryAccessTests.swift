//
//  HistoryAccessTests.swift
//  Nidus
//
//  0.8.3 review: a history file or folder that can't be read for a while
//  must never cost a session.
//

import Foundation
import Testing
@testable import Nidus

@MainActor
@Suite("History: losing access for a while costs no session")
struct HistoryAccessTests {
    private func folder() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("history-access-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    @Test func aFolderThatCantBeOpenedIsNotANewHistory() throws {
        let dir = try folder()
        let fallback = try folder()
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: dir.path)
            try? FileManager.default.removeItem(at: dir)
            try? FileManager.default.removeItem(at: fallback)
        }
        let url = dir.appendingPathComponent("history.json")
        let old = StatsTests.entry(0, minutes: 25)
        let seed = FocusHistory(url: url)
        seed.append(old)
        seed.flush()

        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: dir.path)
        let history = FocusHistory(url: url, fallbackDirectory: fallback)
        #expect(history.awaitingRead, "a folder that can't be opened is not a missing file")
        let new = StatsTests.entry(1, minutes: 30)
        history.append(new)
        history.flush()
        #expect(history.saveFailed, "the waiting session shows as not saved")

        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: dir.path)
        history.retrySave()
        history.flush()
        #expect(!history.saveFailed)
        #expect(FocusHistory(url: url).sessions.map(\.id) == [old.id, new.id])
    }

    @Test func aWaitingSessionIsSavedByTheRetryWithNoOtherEdit() throws {
        let dir = try folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("history.json")
        let old = StatsTests.entry(0, minutes: 25)
        let seed = FocusHistory(url: url)
        seed.append(old)
        seed.flush()
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: url.path)

        let history = FocusHistory(url: url)
        var told: [Bool] = []
        history.onSaveOutcome { told.append($0) }
        let new = StatsTests.entry(1, minutes: 30)
        history.append(new)
        #expect(history.saveFailed)
        #expect(told == [false], "the controller hears at once, so it schedules a retry")

        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: url.path)
        // What the controller's retry does: no edit in between.
        if history.saveFailed { history.retrySave() }
        history.flush()
        #expect(FocusHistory(url: url).sessions.map(\.id) == [old.id, new.id])
    }

    @Test func atQuitWaitingSessionsAreKeptAsideAndJoinedInLater() throws {
        let dir = try folder()
        let fallback = try folder()
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: dir.path)
            try? FileManager.default.removeItem(at: dir)
            try? FileManager.default.removeItem(at: fallback)
        }
        let url = dir.appendingPathComponent("history.json")
        let old = StatsTests.entry(0, minutes: 25)
        let seed = FocusHistory(url: url)
        seed.append(old)
        seed.flush()

        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: dir.path)
        let history = FocusHistory(url: url, fallbackDirectory: fallback)
        let new = StatsTests.entry(1, minutes: 30)
        history.append(new)
        let kept = history.preserveUnsaved()
        history.flush()
        #expect(kept?.deletingLastPathComponent().standardizedFileURL == fallback.standardizedFileURL,
                "the folder beside it can't be written, so Caches holds them")

        // Access comes back; the next launch joins them in, once.
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: dir.path)
        let relaunched = FocusHistory(url: url, fallbackDirectory: fallback)
        relaunched.flush()
        #expect(relaunched.sessions.map(\.id) == [old.id, new.id])
        #expect(FocusHistory(url: url).sessions.map(\.id) == [old.id, new.id])
        let left = (try? FileManager.default.contentsOfDirectory(atPath: fallback.path)) ?? []
        #expect(left.isEmpty, "the kept-aside file goes once it is in the history")
    }

    @Test func onlyAMissingFileReadsAsMissing() throws {
        let dir = try folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let absent = dir.appendingPathComponent("nothing.json")
        do { _ = try Data(contentsOf: absent); Issue.record("read a file that isn't there") }
        catch { #expect(FocusHistory.isMissing(error)) }

        let locked = dir.appendingPathComponent("locked.json")
        try Data("{}".utf8).write(to: locked)
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: locked.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: locked.path) }
        do { _ = try Data(contentsOf: locked); Issue.record("read a file with no permission") }
        catch { #expect(!FocusHistory.isMissing(error)) }
    }
}
