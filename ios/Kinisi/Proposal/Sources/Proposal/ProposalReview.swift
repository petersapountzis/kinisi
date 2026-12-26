import Foundation
import Observation

@MainActor @Observable
final class ProposalReview {
    typealias Request = (String) async throws -> Data
    enum Phase: Equatable {
        case input, loading, failed, response(WorkoutProposal), confirmed, cancelled
    }

    let original: WorkoutProposal?
    private let request: Request
    private let onConfirm: (WorkoutProposal) -> Void
    private let onCancel: () -> Void
    private(set) var phase = Phase.input
    var prompt: String {
        didSet {
            if editable && prompt != oldValue { phase = .input }
        }
    }

    init(prompt: String = "", original: WorkoutProposal? = nil,
         request: @escaping Request, onConfirm: @escaping (WorkoutProposal) -> Void,
         onCancel: @escaping () -> Void) {
        self.prompt = prompt
        self.original = original
        self.request = request
        self.onConfirm = onConfirm
        self.onCancel = onCancel
    }

    var editable: Bool {
        switch phase {
        case .input, .failed, .response: true
        default: false
        }
    }

    var canConfirm: Bool {
        guard case let .response(proposal) = phase else { return false }
        return proposal.canConfirm(original: original)
    }

    func submit() async {
        guard editable, !prompt.isBlank else { return }
        phase = .loading
        let input = prompt
        do {
            let data = try await request(input)
            guard phase == .loading else { return }
            let proposal = try JSONDecoder().decode(WorkoutProposal.self, from: data)
            phase = proposal.valid && input == prompt ? .response(proposal) : .failed
        } catch {
            if phase == .loading { phase = .failed }
        }
    }

    func confirm() {
        guard canConfirm, case let .response(proposal) = phase else { return }
        phase = .confirmed
        onConfirm(proposal)
    }

    func cancel() {
        guard phase != .confirmed && phase != .cancelled else { return }
        phase = .cancelled
        onCancel()
    }
}
