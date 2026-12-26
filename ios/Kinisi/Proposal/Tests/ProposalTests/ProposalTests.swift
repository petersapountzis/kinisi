import Foundation
import Testing
@testable import Proposal

private func decode(_ json: String) throws -> WorkoutProposal {
    try JSONDecoder().decode(WorkoutProposal.self, from: Data(json.utf8))
}

@Test func sessions() throws {
    let old = try decode(Example.original)
    let edit = try decode(Example.lower)
    #expect(edit.canConfirm(original: old))
    #expect(!edit.canConfirm(original: nil))
    #expect(!edit.canConfirm(original: edit))
    #expect(!edit.canConfirm(original: try decode(Example.original.replacingOccurrences(of: "42", with: "43"))))
    let changes = edit.changes(from: old)
    #expect(changes.map(\.id) == ["leg_curl"])
    #expect(changes.first?.before.count == 3)
    #expect(changes.first?.after.map(\.label) == ["10 reps · 20 kg", "10 reps · 20 kg"])
    let create = try decode(Example.mobility)
    #expect(create.displayDate == "Tuesday, January 5, 2027")
    #expect(create.canConfirm(original: nil))
    #expect(create.changes(from: old).map(\.id) == ["hip_circles", "child_pose"])
    #expect(create.exercises.last?.sets.first?.label == "30 s")
    let encoded = try JSONEncoder().encode(create)
    #expect(try JSONDecoder().decode(WorkoutProposal.self, from: encoded) == create)
}

@Test(arguments: [Example.original, Example.lower])
func reorderedSession(_ json: String) throws {
    let original = try decode(Example.original)
    var fixture = try #require(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
    let exercises = try #require(fixture["exercises"] as? [[String: Any]])
    fixture["exercises"] = Array(exercises.reversed())
    let data = try JSONSerialization.data(withJSONObject: fixture)
    let edit = try JSONDecoder().decode(WorkoutProposal.self, from: data)

    #expect(edit.canConfirm(original: original))
    let changes = edit.changes(from: original)
    #expect(changes.map(\.id) == ["leg_curl", "squat"])
    #expect(changes.map(\.oldPosition) == [2, 1])
    #expect(changes.map(\.newPosition) == [1, 2])
    #expect(changes.first?.before.count == 3)
    #expect(changes.first?.after.count == (json == Example.lower ? 2 : 3))
    #expect(changes.last?.before == changes.last?.after)
}

@Test func validation() throws {
    for (key, replacement) in [
        ("2027-01-05", "2027-02-29"), ("2027-01-05", "2027-1-05"),
        (#""version":1"#, #""version":2"#), (#""plan_id":null"#, #""plan_id":42"#),
        ("hip_circles", "child_pose"), ("Tuesday mobility", " "), ("hip_circles", ""),
        (#""seconds":30"#, #""seconds":0"#), (#""reps":8"#, #""reps":null"#),
        (#""reps":null"#, #""reps":2"#), (#""load_kg":null"#, #""load_kg":-2"#)
    ] {
        let proposal = try decode(Example.mobility.replacingOccurrences(of: key, with: replacement))
        #expect(!proposal.canConfirm(original: nil))
    }
    for fragment in [#""plan_id":null,"#, #""seconds":null,"#, #","load_kg":null"#,
                     #""reps":null,"#, #""version":1,"#, "create_plan"] {
        #expect(throws: DecodingError.self) {
            try decode(Example.mobility.replacingOccurrences(of: fragment, with: ""))
        }
    }
}

@MainActor @Test func flow() async throws {
    var confirmations: [WorkoutProposal] = []
    var cancellations = 0
    var requests = 0
    let review = ProposalReview(request: { input in
        requests += 1
        return Data(input.utf8)
    }, onConfirm: { confirmations.append($0) }, onCancel: { cancellations += 1 })
    await review.submit()
    #expect(requests == 0)
    for action in ["safety_stop", "clarify", "error"] {
        review.prompt = Example.notice(action, "create_plan")
        await review.submit()
        #expect(review.phase == .response(try decode(review.prompt)))
        #expect(!review.canConfirm)
        review.confirm()
    }
    review.prompt = "create_plan"
    await review.submit()
    #expect(review.phase == .failed)
    review.prompt = Example.mobility
    await review.submit()
    #expect(review.canConfirm)
    review.prompt += " "
    #expect(!review.canConfirm)
    await review.submit()
    review.confirm()
    review.confirm()
    review.cancel()
    await review.submit()
    #expect(requests == 6)
    #expect(confirmations == [try decode(Example.mobility)])
    #expect(cancellations == 0)
}

@MainActor @Test func cancelDuringRequest() async {
    var count = 0
    var review: ProposalReview!
    review = ProposalReview(prompt: "Add mobility", request: { _ in
        #expect(review.phase == .loading)
        #expect(!review.canConfirm)
        await review.submit()
        review.cancel()
        return Data(Example.mobility.utf8)
    }, onConfirm: { _ in Issue.record("Unexpected confirmation") }, onCancel: { count += 1 })
    await review.submit()
    review.cancel()
    #expect(count == 1)
    #expect(review.phase == .cancelled)
}

#if os(iOS)
import SwiftUI

@MainActor @Test func phoneLayoutAndCancellation() async throws {
    let original = try decode(Example.original)
    for json in [Example.lower, Example.mobility, Example.notice("clarify", "Which day?"),
                 Example.notice("safety_stop", "Stop."), Example.notice("error", "Retry."), "{}"] {
        var cancelled = false
        let review = ProposalReview(prompt: "Change my workout", original: original,
                                    request: { _ in Data(json.utf8) },
                                    onConfirm: { _ in Issue.record("Unexpected confirmation") },
                                    onCancel: { cancelled = true })
        await review.submit()
        let host = UIHostingController(rootView: ProposalView(review: review))
        let size = host.sizeThatFits(in: CGSize(width: 375, height: 667))
        #expect(size.width > 0 && size.width <= 375)
        #expect(size.height > 0)
        #expect(review.canConfirm == (json == Example.lower || json == Example.mobility))
        review.cancel()
        review.confirm()
        #expect(cancelled)
    }
}
#endif

@MainActor @Test func liveReviewRequiresExplicitSingleConfirmation() async {
    var saved: [String] = []
    let data = Data("""
    {"proposal":\(Example.lower),"original":\(Example.original),"names":{"leg_curl":"Leg Curl"},"ticket":"local"}
    """.utf8)
    let review = ProposalReview(request: { _ in data }, save: { saved.append($0) }, onCancel: {})
    review.prompt = "Reduce hamstring sets tomorrow"
    await review.submit()
    #expect(review.names["leg_curl"] == "Leg Curl")
    #expect(review.canConfirm)
    #expect(saved.isEmpty)
    review.prompt += "."
    #expect(!review.canConfirm)
    await review.submit()
    review.confirm()
    review.confirm()
    while review.phase == .saving { await Task.yield() }
    #expect(review.phase == .confirmed)
    #expect(saved == ["local"])

    let cancelled = ProposalReview(request: { _ in data }, save: { saved.append($0) }, onCancel: {})
    cancelled.prompt = review.prompt
    await cancelled.submit()
    cancelled.cancel()
    cancelled.confirm()
    #expect(cancelled.phase == .cancelled)
    #expect(saved == ["local"])
}

@MainActor @Test func stalePreviewNeedsNewRequest() async {
    let data = Data("""
    {"proposal":\(Example.mobility),"ticket":"stale"}
    """.utf8)
    let review = ProposalReview(request: { _ in data }, save: { _ in throw CocoaError(.fileWriteUnknown) }, onCancel: {})
    review.prompt = "Mobility Tuesday"
    await review.submit()
    review.confirm()
    while review.phase == .saving { await Task.yield() }
    #expect(review.phase == .saveFailed)
    #expect(!review.canConfirm)
    #expect(review.editable)
}
