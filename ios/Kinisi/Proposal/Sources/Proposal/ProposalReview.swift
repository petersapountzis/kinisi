import Foundation
import Observation

@MainActor @Observable
final class ProposalReview {
    typealias Request = (String) async throws -> Data
    enum Phase: Equatable {
        case input, loading, saving, saveFailed, failed, response(WorkoutProposal), confirmed, cancelled
    }

    private struct Preview: Decodable {
        let proposal: WorkoutProposal
        let original: WorkoutProposal?
        let names: [String: String]?
        let ticket: String
    }

    private(set) var original: WorkoutProposal?
    private(set) var names: [String: String] = [:]
    private var ticket = ""
    private let save: ((String) async throws -> Void)?
    var live: Bool { save != nil }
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
        self.save = nil
        self.prompt = prompt
        self.original = original
        self.request = request
        self.onConfirm = onConfirm
        self.onCancel = onCancel
    }

    init(request: @escaping Request, save: @escaping (String) async throws -> Void,
         onCancel: @escaping () -> Void) {
        self.prompt = ""
        self.request = request
        self.save = save
        self.onConfirm = { _ in }
        self.onCancel = onCancel
    }

    var editable: Bool {
        switch phase {
        case .input, .failed, .saveFailed, .response: true
        default: false
        }
    }

    var canConfirm: Bool {
        guard case let .response(proposal) = phase else { return false }
        return (!live || !ticket.isEmpty) && proposal.canConfirm(original: original)
    }

    func submit() async {
        guard editable, !prompt.isBlank else { return }
        phase = .loading
        let input = prompt
        do {
            let data = try await request(input)
            guard phase == .loading else { return }
            let proposal: WorkoutProposal
            if live {
                let preview = try JSONDecoder().decode(Preview.self, from: data)
                proposal = preview.proposal
                original = preview.original
                names = preview.names ?? [:]
                ticket = preview.ticket
            } else {
                proposal = try JSONDecoder().decode(WorkoutProposal.self, from: data)
            }
            phase = proposal.valid && input == prompt ? .response(proposal) : .failed
        } catch {
            if phase == .loading { phase = .failed }
        }
    }

    func confirm() {
        guard canConfirm, case let .response(proposal) = phase else { return }
        if let save {
            phase = .saving
            Task {
                do {
                    try await save(ticket)
                    phase = .confirmed
                } catch {
                    phase = .saveFailed
                }
            }
        } else {
            phase = .confirmed
            onConfirm(proposal)
        }
    }

    func cancel() {
        guard phase != .saving && phase != .confirmed && phase != .cancelled else { return }
        phase = .cancelled
        onCancel()
    }
}
