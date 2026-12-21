import BriefRelayCore
import BriefRelayTestSupport
import Foundation
import Testing

@Suite("Domain models")
struct DomainModelTests {
    @Test("Event keys reject empty and oversized identifiers")
    func eventKeyValidation() {
        let stream = SyntheticData.stream()
        #expect(throws: DomainValidationError.emptyIdentifier(field: "externalID")) {
            try SourceEventKey(stream: stream, externalID: "").validate()
        }
        #expect(throws: DomainValidationError.emptyIdentifier(field: "streamID")) {
            try StreamKey(sourceID: SyntheticData.sourceID, accountID: "a", streamID: "").validate()
        }
        let oversized = String(repeating: "x", count: 1025)
        #expect(throws: DomainValidationError.identifierTooLong(field: "externalID", maxBytes: 1024)) {
            try SourceEventKey(stream: stream, externalID: oversized).validate()
        }
    }

    @Test("Checkpoint scopes contain only their own events")
    func scopeContainment() {
        let streamOne = SyntheticData.stream(1)
        let streamTwo = SyntheticData.stream(2)
        let otherSource = SyntheticData.stream(1, sourceID: SyntheticData.otherSourceID)

        let streamScope = CheckpointScope.stream(streamOne)
        #expect(streamScope.contains(SyntheticData.event(1, in: streamOne).key))
        #expect(!streamScope.contains(SyntheticData.event(1, in: streamTwo).key))

        let accountScope = CheckpointScope.account(sourceID: SyntheticData.sourceID, accountID: SyntheticData.accountID)
        #expect(accountScope.contains(SyntheticData.event(1, in: streamOne).key))
        #expect(accountScope.contains(SyntheticData.event(1, in: streamTwo).key))
        #expect(!accountScope.contains(SyntheticData.event(1, in: otherSource).key))
    }

    @Test("Batches reject events outside their scope")
    func batchScopeValidation() {
        let batch = CollectionBatch(
            scope: .stream(SyntheticData.stream(1)),
            baseCursor: nil,
            events: [SyntheticData.event(1, in: SyntheticData.stream(1)), SyntheticData.event(2, in: SyntheticData.stream(2))],
            nextCursor: SyntheticData.cursor(1)
        )
        #expect(throws: DomainValidationError.eventOutsideScope(index: 1)) { try batch.validate() }
    }

    @Test("The default analysis policy denies external processing")
    func defaultPolicyIsRestrictive() throws {
        let policy = AnalysisPolicy.default
        #expect(policy.mode == .disabled)
        #expect(policy.externalAIPermission == .notDecided)
        #expect(!policy.permitsExternalProcessing)

        let allowedButDisabled = AnalysisPolicy(mode: .disabled, contextPolicy: .none, externalAIPermission: .allowed)
        #expect(!allowedButDisabled.permitsExternalProcessing)

        let enabled = AnalysisPolicy(mode: .classificationOnly, contextPolicy: .onDemand, externalAIPermission: .allowed)
        #expect(enabled.permitsExternalProcessing)
    }

    @Test("Bounded context windows must be within limits")
    func contextWindowValidation() {
        #expect(throws: DomainValidationError.invalidContextWindow) {
            try ContextPolicy.boundedAutomatic(maxEvents: 0).validate()
        }
        #expect(throws: DomainValidationError.invalidContextWindow) {
            try ContextPolicy.boundedAutomatic(maxEvents: ContextPolicy.maxContextEvents + 1).validate()
        }
        #expect(throws: Never.self) { try ContextPolicy.boundedAutomatic(maxEvents: 20).validate() }
    }

    @Test("Cursor and content locator descriptions are redacted")
    func redactedDescriptions() {
        let locator = ContentLocator(version: 1, opaque: Data("synthetic-secret-locator".utf8))
        let cursor = Cursor(version: 2, data: Data("synthetic-secret-cursor".utf8))
        for text in [String(describing: locator), String(reflecting: locator), String(describing: cursor), String(reflecting: cursor)] {
            #expect(!text.contains("synthetic-secret"))
        }
    }

    @Test("Profile names are validated")
    func profileNameValidation() {
        let valid = Profile(name: "Personal", kind: .personal, createdAt: SyntheticData.fixedDate)
        #expect(throws: Never.self) { try valid.validate() }
        for name in ["", "   ", " Padded", String(repeating: "n", count: Profile.maxNameLength + 1)] {
            let profile = Profile(name: name, kind: .custom, createdAt: SyntheticData.fixedDate)
            #expect(throws: DomainValidationError.invalidProfileName) { try profile.validate() }
        }
    }
}
