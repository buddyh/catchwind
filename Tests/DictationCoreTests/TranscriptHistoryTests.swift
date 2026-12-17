import Foundation
import Testing
@testable import DictationCore

private func entry(_ text: String, at seconds: TimeInterval = 0) -> TranscriptEntry {
    TranscriptEntry(date: Date(timeIntervalSince1970: 1_800_000_000 + seconds), text: text,
                    audioSeconds: 3.2, modelName: "Cohere Transcribe 2 Nano", milliseconds: 41)
}

private func tempFile() -> URL {
    FileManager.default.temporaryDirectory
        .appendingPathComponent("history-\(UUID().uuidString)", isDirectory: true)
        .appendingPathComponent("history.json")
}

private func mode(of url: URL) throws -> Int {
    let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
    return (attributes[.posixPermissions] as? NSNumber)?.intValue ?? -1
}

@Suite struct TranscriptHistoryTests {
    @Test func appendPutsNewestFirst() {
        var history = TranscriptHistory()
        history.append(entry("first", at: 0))
        history.append(entry("second", at: 1))
        #expect(history.entries.map(\.text) == ["second", "first"])
        #expect(history.newest?.text == "second")
    }

    @Test func appendIgnoresBlankText() {
        var history = TranscriptHistory()
        let added = history.append(entry("  \n "))
        #expect(!added)
        #expect(history.isEmpty)
    }

    @Test func keepsOnlyTheNewestUpToTheLimit() {
        var history = TranscriptHistory()
        for i in 0..<105 { history.append(entry("item \(i)", at: Double(i))) }
        #expect(history.entries.count == 100)
        #expect(history.entries.first?.text == "item 104")
        #expect(history.entries.last?.text == "item 5")
    }

    @Test func initTrimsToTheLimit() {
        let entries = (0..<5).map { entry("item \($0)") }
        #expect(TranscriptHistory(entries: entries, limit: 3).entries.count == 3)
    }

    @Test func deleteRemovesOnlyThatEntry() {
        var history = TranscriptHistory()
        let a = entry("a"), b = entry("b")
        history.append(a)
        history.append(b)
        let deleted = history.delete(id: a.id)
        #expect(deleted)
        #expect(history.entries == [b])
        let deletedAgain = history.delete(id: a.id)
        #expect(!deletedAgain)
        #expect(history.entry(id: b.id) == b)
    }

    @Test func clearEmptiesTheList() {
        var history = TranscriptHistory()
        history.append(entry("a"))
        history.clear()
        #expect(history.isEmpty)
    }

    @Test func missingFileLoadsEmpty() {
        let file = TranscriptHistoryFile(url: tempFile())
        #expect(file.load().isEmpty)
    }

    @Test func saveThenLoadRoundTrips() throws {
        let file = TranscriptHistoryFile(url: tempFile())
        var history = TranscriptHistory()
        history.append(entry("hello there", at: 0.25))
        history.append(TranscriptEntry(text: "no model", audioSeconds: 1, modelName: nil, milliseconds: 9))
        try file.save(history)
        let loaded = file.load()
        #expect(loaded.entries.map(\.text) == ["no model", "hello there"])
        #expect(loaded.entries[1] == history.entries[1])
        #expect(loaded.entries[0].modelName == nil)
    }

    @Test func savedFileIsPrivateToTheUser() throws {
        let url = tempFile()
        let file = TranscriptHistoryFile(url: url)
        var history = TranscriptHistory()
        history.append(entry("secret"))
        try file.save(history)
        #expect(try mode(of: url) & 0o777 == 0o600)
        // A second save replaces the file and keeps it private.
        history.append(entry("more"))
        try file.save(history)
        #expect(try mode(of: url) & 0o777 == 0o600)
        #expect(file.load().entries.count == 2)
    }

    @Test func saveLeavesNoTemporaryFiles() throws {
        let url = tempFile()
        let file = TranscriptHistoryFile(url: url)
        var history = TranscriptHistory()
        history.append(entry("a"))
        try file.save(history)
        try file.save(history)
        let names = try FileManager.default.contentsOfDirectory(atPath: url.deletingLastPathComponent().path)
        #expect(names == ["history.json"])
    }

    @Test func corruptFileIsMovedAsideAndLoadsEmpty() throws {
        let url = tempFile()
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("{ not json".utf8).write(to: url)
        let file = TranscriptHistoryFile(url: url)

        #expect(file.load().isEmpty)
        #expect(!FileManager.default.fileExists(atPath: url.path))
        let aside = file.setAsideFiles()
        #expect(aside.count == 1)
        #expect(try Data(contentsOf: aside[0]) == Data("{ not json".utf8))

        // New entries save normally after that.
        var history = TranscriptHistory()
        history.append(entry("fresh"))
        try file.save(history)
        #expect(file.load().entries.map(\.text) == ["fresh"])
    }

    @Test func loadTrimsAnOversizedFile() throws {
        let url = tempFile()
        try TranscriptHistoryFile(url: url, limit: 10)
            .save(TranscriptHistory(entries: (0..<10).map { entry("item \($0)") }, limit: 10))
        #expect(TranscriptHistoryFile(url: url, limit: 4).load().entries.count == 4)
    }

    @Test func removeDeletesTheFileAndSetAsideCopies() throws {
        let url = tempFile()
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("garbage".utf8).write(to: url)
        let file = TranscriptHistoryFile(url: url)
        _ = file.load()
        var history = TranscriptHistory()
        history.append(entry("a"))
        try file.save(history)

        try file.remove()
        #expect(!FileManager.default.fileExists(atPath: url.path))
        #expect(file.setAsideFiles().isEmpty)
        try file.remove() // removing twice is fine
    }

    @Test func removeDeletesLeftoverTempFiles() throws {
        let url = tempFile()
        let file = TranscriptHistoryFile(url: url)
        var history = TranscriptHistory()
        _ = history.append(TranscriptEntry(text: "hello", audioSeconds: 1, modelName: nil, milliseconds: 10))
        try file.save(history)
        let leftover = url.deletingLastPathComponent().appendingPathComponent(".\(url.lastPathComponent).ABC.tmp")
        try Data("secret".utf8).write(to: leftover)
        try file.remove()
        #expect(!FileManager.default.fileExists(atPath: url.path))
        #expect(!FileManager.default.fileExists(atPath: leftover.path))
    }

    @Test func removeReportsAFileItCannotDelete() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("history-locked-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("history.json")
        let file = TranscriptHistoryFile(url: url)
        var history = TranscriptHistory()
        _ = history.append(TranscriptEntry(text: "private", audioSeconds: 1, modelName: nil, milliseconds: 10))
        try file.save(history)
        // A folder that can't be written: deleting inside it fails.
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: dir.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: dir.path) }
        #expect(throws: (any Error).self) { try file.remove() }
    }

    @Test func removeReportsAFolderItCannotList() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("history-unlisted-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let file = TranscriptHistoryFile(url: dir.appendingPathComponent("history.json"))
        try FileManager.default.setAttributes([.posixPermissions: 0o300], ofItemAtPath: dir.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: dir.path) }
        #expect(throws: (any Error).self) { try file.remove() }
    }
}
