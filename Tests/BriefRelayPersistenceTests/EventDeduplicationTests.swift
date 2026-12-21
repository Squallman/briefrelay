import BriefRelayCore
@testable import BriefRelayPersistence
import BriefRelayTestSupport
import Foundation
import GRDB
import Testing

@Suite("Event deduplication")
struct EventDeduplicationTests {
    private func makeDatabase(_ layout: StorageLayout) async throws -> ProfileDatabase {
        let database = try ProfileDatabase.open(layout: layout, profileID: ProfileID())
        try await database.sources.register(SyntheticData.source())
        return database
    }

    @Test("Re-committing the same events stores nothing new")
    func recommitIsIdempotent() async throws {
        try await withTemporaryStorage { layout in
            let store = try await makeDatabase(layout).eventReferences
            let scope = CheckpointScope.stream(SyntheticData.stream())
            let events = (1...3).map { SyntheticData.event($0) }

            let first = try await store.commit(CollectionBatch(scope: scope, baseCursor: nil, events: events, nextCursor: SyntheticData.cursor(3)))
            #expect(first.insertedCount == 3)
            #expect(first.duplicateCount == 0)

            // A retry after an interruption re-reads the same events from an overlap window.
            let retry = try await store.commit(CollectionBatch(scope: scope, baseCursor: SyntheticData.cursor(3), events: events, nextCursor: SyntheticData.cursor(3)))
            #expect(retry.insertedCount == 0)
            #expect(retry.duplicateCount == 3)
            #expect(try await store.eventCount() == 3)
        }
    }

    @Test("Duplicates within one batch are stored once")
    func duplicatesWithinBatch() async throws {
        try await withTemporaryStorage { layout in
            let store = try await makeDatabase(layout).eventReferences
            let event = SyntheticData.event(1)
            let result = try await store.commit(CollectionBatch(
                scope: .stream(SyntheticData.stream()),
                baseCursor: nil,
                events: [event, event, SyntheticData.event(2)],
                nextCursor: SyntheticData.cursor(2)
            ))
            #expect(result.insertedCount == 2)
            #expect(result.duplicateCount == 1)
        }
    }

    @Test("The same external ID in different streams or sources is distinct")
    func identityIncludesStreamAndSource() async throws {
        try await withTemporaryStorage { layout in
            let database = try await makeDatabase(layout)
            try await database.sources.register(SyntheticData.source(SyntheticData.otherSourceID))
            let store = database.eventReferences

            let streams = [
                SyntheticData.stream(1),
                SyntheticData.stream(2),
                SyntheticData.stream(1, sourceID: SyntheticData.otherSourceID),
            ]
            for stream in streams {
                let result = try await store.commit(CollectionBatch(
                    scope: .stream(stream),
                    baseCursor: nil,
                    events: [SyntheticData.event(externalID: "shared-id", in: stream)],
                    nextCursor: SyntheticData.cursor(1)
                ))
                #expect(result.insertedCount == 1)
            }
            #expect(try await store.eventCount() == 3)
        }
    }

    @Test("Stored references round-trip without changes")
    func roundTrip() async throws {
        try await withTemporaryStorage { layout in
            let store = try await makeDatabase(layout).eventReferences
            let stream = SyntheticData.stream()
            var event = SyntheticData.event(7)
            event.threadRef = "synthetic-thread-1"
            event.sourceTimestamp = nil
            try await store.commit(CollectionBatch(scope: .stream(stream), baseCursor: nil, events: [event], nextCursor: SyntheticData.cursor(7)))

            let stored = try await store.events(in: stream)
            #expect(stored == [event])
        }
    }

    @Test("Event references have no columns for message content")
    func noContentColumns() async throws {
        try await withTemporaryStorage { layout in
            let database = try await makeDatabase(layout)
            let columns = try await database.writer.read { db in
                try db.columns(in: "source_event").map(\.name)
            }
            let forbidden = ["body", "text", "content", "subject", "snippet", "preview", "message"]
            for column in columns where column != "content_locator" && column != "content_locator_version" {
                #expect(!forbidden.contains { column.contains($0) }, "Unexpected column: \(column)")
            }
        }
    }
}
