import Foundation
import XCTest
@testable import FindraApp

@MainActor
final class SearchViewModelTests: XCTestCase {
    func testTableSortOrderMapsColumnsAndDirection() async {
        let model = SearchViewModel(daemon: SocketDaemonClient(), preferences: PreferencesViewModel())
        XCTAssertEqual(model.tableSortOrder.first?.field, .name)
        XCTAssertEqual(model.tableSortOrder.first?.order, .forward)
        model.tableSortOrder = [FileEntrySortComparator(field: .name, order: .reverse)]
        XCTAssertTrue(model.descending)
        model.entries = [entry(id: 1, path: "/first"), entry(id: 2, path: "/second")]
        model.ownersByID = [1: "z", 2: "a"]
        model.tableSortOrder = [FileEntrySortComparator(field: .owner, order: .forward)]
        XCTAssertEqual(model.entries.first?.id, 2)
        XCTAssertEqual(model.sortBy, .owner)
        XCTAssertFalse(model.descending)
        model.tableSortOrder = [FileEntrySortComparator(field: .owner, order: .reverse)]
        XCTAssertEqual(model.entries.first?.id, 1)
        XCTAssertTrue(model.descending)
        model.tableSortOrder = [FileEntrySortComparator(field: .size, order: .forward)]
        XCTAssertEqual(model.sortBy, .size)
        XCTAssertFalse(model.descending)
        model.tableSortOrder = []
        XCTAssertEqual(model.sortBy, .size)
        // Cancel the pending backend sort before this test finishes.
        model.query = "x"
        await model.runSearch()
    }

    func testPathAbbreviationOnlyCollapsesHomeDirectoryBoundary() {
        let home = "/Users/example"
        XCTAssertEqual(SearchViewModel.abbreviatedPath(home, home: home), "~")
        XCTAssertEqual(SearchViewModel.abbreviatedPath(home + "/Documents", home: home), "~/Documents")
        XCTAssertEqual(SearchViewModel.abbreviatedPath(home + "2/Documents", home: home), home + "2/Documents")
        XCTAssertEqual(SearchViewModel.abbreviatedPath("/tmp", home: home), "/tmp")
        XCTAssertEqual(SearchViewModel.abbreviatedPath(NSHomeDirectory()), "~")
    }

    func testOlderSearchResponseCannotReplaceNewerResults() async {
        let daemon = ControlledSearchDaemon()
        let model = SearchViewModel(daemon: daemon, preferences: PreferencesViewModel())
        let oldEntry = entry(id: 1, path: "/old")
        let newEntry = entry(id: 2, path: "/new")
        model.query = "old"
        let oldSearch = Task { await model.runSearch() }
        await daemon.waitForRequest("old")
        model.query = "new"
        let newSearch = Task { await model.runSearch() }
        await daemon.waitForRequest("new")

        await daemon.respond(to: "new", with: SearchPage(entries: [newEntry], totalMatches: 2, nextCursor: 1))
        await newSearch.value
        await daemon.respond(to: "old", with: SearchPage(entries: [oldEntry], totalMatches: 1, nextCursor: nil))
        await oldSearch.value

        XCTAssertEqual(model.entries, [newEntry])
        XCTAssertEqual(model.selectedEntry, newEntry)
        XCTAssertEqual(model.totalMatches, 2)
        XCTAssertEqual(model.nextCursor, 1)
        XCTAssertFalse(model.isSearching)
        XCTAssertNil(model.errorMessage)
    }

    func testDebouncingSendsOnlyTheLatestQuery() async throws {
        let daemon = ControlledSearchDaemon()
        let model = SearchViewModel(daemon: daemon, preferences: PreferencesViewModel())
        model.query = "old"
        model.searchDebounced()
        model.query = "new"
        model.searchDebounced()
        await daemon.waitForRequest("new")

        let requested = await daemon.requestedPatterns
        XCTAssertEqual(requested, ["new"])
        await daemon.respond(to: "new", with: SearchPage(entries: [], totalMatches: 0, nextCursor: nil))
    }

    func testSelectionNavigationClampsAtListBoundaries() {
        let model = SearchViewModel(daemon: SocketDaemonClient(), preferences: PreferencesViewModel())
        model.selectNext()
        XCTAssertNil(model.selectedEntry)
        model.selectPrevious()
        XCTAssertNil(model.selectedEntry)

        let first = entry(id: 1, path: "/first")
        let last = entry(id: 2, path: "/last")
        model.entries = [first, last]
        model.selectNext()
        XCTAssertEqual(model.selectedEntry, first)
        model.selectPrevious()
        XCTAssertEqual(model.selectedEntry, first)
        model.selectNext()
        XCTAssertEqual(model.selectedEntry, last)
        model.selectNext()
        XCTAssertEqual(model.selectedEntry, last)
        model.selectPrevious()
        XCTAssertEqual(model.selectedEntry, first)

        model.selectedEntry = nil
        model.selectPrevious()
        XCTAssertEqual(model.selectedEntry, last)
        model.entries = []
        model.selectNext()
        XCTAssertNil(model.selectedEntry)
    }

    func testOwnersLoadOnlyOnDemandAndReuseCachedResult() async throws {
        let defaults = UserDefaults(suiteName: "FindraOwnerTests-\(UUID().uuidString)")!
        let model = SearchViewModel(daemon: SocketDaemonClient(), preferences: PreferencesViewModel(defaults: defaults))
        let visible = entry(id: 1, path: "/dev/null")
        let hidden = entry(id: 2, path: "/dev/zero")
        model.entries = [visible, hidden]
        try await Task.sleep(for: .milliseconds(40))
        XCTAssertTrue(model.ownersByID.isEmpty)

        model.ensureOwnerLoaded(for: visible)
        model.ensureOwnerLoaded(for: visible)
        for _ in 0..<200 where model.ownersByID[visible.id] == nil {
            try await Task.sleep(for: .milliseconds(5))
        }
        let cached = try XCTUnwrap(model.ownersByID[visible.id])
        XCTAssertNotEqual(cached, "-")
        XCTAssertNil(model.ownersByID[hidden.id])

        model.ensureOwnerLoaded(for: entry(id: visible.id, path: "/nonexistent-\(UUID().uuidString)"))
        try await Task.sleep(for: .milliseconds(60))
        XCTAssertEqual(model.ownersByID[visible.id], cached)
    }

    func testOwnerCacheIsBoundedAndKeepsCurrentResults() async throws {
        let defaults = UserDefaults(suiteName: "FindraOwnerTests-\(UUID().uuidString)")!
        let model = SearchViewModel(daemon: SocketDaemonClient(), preferences: PreferencesViewModel(defaults: defaults))
        let current = entry(id: 0, path: "/dev/null")
        model.entries = [current]
        model.ensureOwnerLoaded(for: current)
        for _ in 0..<200 where model.ownersByID[current.id] == nil {
            try await Task.sleep(for: .milliseconds(5))
        }
        for id in UInt64(1)...5_100 {
            model.ensureOwnerLoaded(for: entry(id: id, path: nil))
        }
        for _ in 0..<400 where model.ownersByID.count < 5_000 {
            try await Task.sleep(for: .milliseconds(5))
        }
        try await Task.sleep(for: .milliseconds(30))
        XCTAssertEqual(model.ownersByID.count, 5_000)
        XCTAssertNotNil(model.ownersByID[current.id])
    }

    private func entry(id: UInt64, path: String?) -> FileEntry {
        FileEntry(id: id, parentId: 0, name: "file", path: path, size: 0,
                  modifiedAt: 0, createdAt: 0, kind: .file, volumeId: 0)
    }
}

private actor ControlledSearchDaemon: DaemonClient {
    private var responses: [String: CheckedContinuation<SearchPage, Error>] = [:]
    private var waiters: [String: CheckedContinuation<Void, Never>] = [:]
    private(set) var requestedPatterns: Set<String> = []

    func searchPage(_ query: SearchQuery) async throws -> SearchPage {
        requestedPatterns.insert(query.pattern)
        waiters.removeValue(forKey: query.pattern)?.resume()
        return try await withCheckedThrowingContinuation { responses[query.pattern] = $0 }
    }

    func waitForRequest(_ pattern: String) async {
        guard !requestedPatterns.contains(pattern) else { return }
        await withCheckedContinuation { waiters[pattern] = $0 }
    }

    func respond(to pattern: String, with page: SearchPage) {
        responses.removeValue(forKey: pattern)?.resume(returning: page)
    }

    nonisolated func statusUpdates() -> AsyncThrowingStream<IndexStats, Error> {
        AsyncThrowingStream { $0.finish() }
    }

    func status() async throws -> IndexStats { throw DaemonClientError.unexpectedResponse }
    func search(_ query: SearchQuery) async throws -> [FileEntry] { throw DaemonClientError.unexpectedResponse }
    func config() async throws -> ConfigSnapshot { throw DaemonClientError.unexpectedResponse }
    func rebuildIndex(path: String) async throws { throw DaemonClientError.unexpectedResponse }
    func addIndexPath(_ path: String) async throws { throw DaemonClientError.unexpectedResponse }
    func removeIndexPath(_ path: String) async throws { throw DaemonClientError.unexpectedResponse }
    func addExcludedPath(_ path: String) async throws { throw DaemonClientError.unexpectedResponse }
    func removeExcludedPath(_ path: String) async throws { throw DaemonClientError.unexpectedResponse }
    func stopDaemon() async throws { throw DaemonClientError.unexpectedResponse }
}
