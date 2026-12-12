import AtelierCore
import Foundation
import Testing

@testable import AtelierDesigner

/// `CallAccounting.settlement(of:)`, the one rule every loop of calls settles by, and `Billing.words`.
struct CallSettlementTests {
    private func record(_ failure: GenerationRecord.Failure?) -> GenerationRecord {
        GenerationRecord(model: "scripted", path: "direct", startedAt: Date(), latencySeconds: 1, failure: failure)
    }

    @Test func aSuccessIsSettledSucceeded() {
        #expect(CallAccounting.settlement(of: record(nil)) == true)
    }

    @Test func anAnswerFailureIsSettledSucceeded() {
        #expect(CallAccounting.settlement(of: record(.init(kind: .answer, message: "not JSON"))) == true)
    }

    @Test func transportAndTimeoutAreSettledFailed() {
        #expect(CallAccounting.settlement(of: record(.init(kind: .transport, message: "exit 1"))) == false)
        #expect(CallAccounting.settlement(of: record(.init(kind: .timeout, message: "20 minutes"))) == false)
    }

    @Test func aFailureBeforeTheModelIsReleased() {
        let failure = GenerationRecord.Failure(kind: .setup, message: "no CLI", beforeModelCall: true)
        #expect(CallAccounting.settlement(of: record(failure)) == nil)
    }

    @Test func theUsageLimitIsReleased() {
        #expect(CallAccounting.settlement(of: record(.init(kind: .limit, message: "limit"))) == nil)
    }

    @Test func billingWordsAreTheCLIs() {
        #expect(Billing.subscription.words == "subscription")
        #expect(Billing.api.words == "API")
        #expect(Billing.privateCloudCompute.words == "Private Cloud Compute")
        #expect(Billing.none.words == "free")
    }

    @Test func onDeviceBillingWords() {
        #expect(Billing.onDevice.words == "on-device")
        #expect(Billing.onDevice.rawValue == "onDevice")
    }
}
