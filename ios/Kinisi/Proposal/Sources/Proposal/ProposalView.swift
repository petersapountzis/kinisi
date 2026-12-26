import SwiftUI

struct ProposalView: View {
    @State var review: ProposalReview
    @Environment(\.colorScheme) private var scheme

    private var paper: Color {
        scheme == .dark ? Color(red: 16/255, green: 20/255, blue: 38/255)
                        : Color(red: 247/255, green: 248/255, blue: 1)
    }

    private var iris: Color {
        scheme == .dark ? Color(red: 175/255, green: 190/255, blue: 1)
                        : Color(red: 53/255, green: 74/255, blue: 157/255)
    }

    var body: some View {
        @Bindable var model = review
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("Workout proposal").font(.title.bold())
                TextField("Describe your workout or change", text: $model.prompt, axis: .vertical)
                    .lineLimit(3...8)
                    .textFieldStyle(.roundedBorder)
                    .disabled(!review.editable)
                Text(review.live
                     ? "Include a day. Ask to reduce hamstring sets or plan gentle mobility. Sending shares your request, date, relevant exercises and matching plan title, ID and sets with your server and OpenAI. Confirm separately to save."
                     : "This demo uses sample data and sends nothing.")
                    .font(.subheadline)
                Button(review.live ? "Send and preview" : "Preview proposal") { Task { await review.submit() } }
                    .buttonStyle(.bordered).controlSize(.large)
                    .disabled(!review.editable || review.prompt.isBlank)
                switch review.phase {
                case .input: EmptyView()
                case .loading: ProgressView("Preparing proposal…")
                case .saving: ProgressView("Saving…")
                case .saveFailed: Text("Couldn’t save. Check your plans for changes or duplicates and preview again.")
                case .failed: Label("Couldn’t load a valid proposal. Try again.", systemImage: "exclamationmark.triangle")
                case .response(let proposal): response(proposal)
                case .confirmed: Text("Proposal confirmed")
                case .cancelled: Text("Cancelled")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding()
        }
        .safeAreaInset(edge: .bottom) {
            if review.editable || review.phase == .loading {
                HStack {
                    Button("Cancel", action: review.cancel)
                    Spacer()
                    Button("Confirm", action: review.confirm)
                        .buttonStyle(.borderedProminent)
                        .foregroundStyle(paper)
                        .disabled(!review.canConfirm)
                }
                .controlSize(.large).padding().background(paper)
            }
        }
        .background(paper)
        .tint(iris)
    }

    @ViewBuilder private func response(_ proposal: WorkoutProposal) -> some View {
        switch proposal.action {
        case .clarify: Label("More detail needed", systemImage: "questionmark.circle")
        case .safety: Label("Safety stop", systemImage: "hand.raised")
        case .error: Label("Request failed", systemImage: "exclamationmark.triangle")
        case .create, .update:
            if review.canConfirm {
                Text(proposal.action == .update ? "Proposed changes" : "New session").foregroundStyle(iris)
                Text(proposal.title ?? "").font(.title2.bold())
                Text(proposal.displayDate ?? "").font(.headline)
                ForEach(proposal.changes(from: review.original), id: \.id) { change in
                    VStack(alignment: .leading, spacing: 8) {
                        Text(review.names[change.id] ?? change.id.replacingOccurrences(of: "_", with: " ").capitalized).font(.headline)
                        if let old = change.oldPosition, let new = change.newPosition, old != new {
                            Text("Position \(old) → \(new)")
                                .accessibilityLabel("Moved from position \(old) to \(new)")
                        }
                        if proposal.action == .update { sets("Before", change.before) }
                        sets(proposal.action == .update ? "After" : "Sets", change.after)
                    }
                    .padding().frame(maxWidth: .infinity, alignment: .leading)
                    .background(iris.opacity(0.09), in: RoundedRectangle(cornerRadius: 16))
                }
            } else {
                Text("No verifiable changes for this session.")
            }
        }
        Text(proposal.message)
        ForEach(proposal.warnings.indices, id: \.self) { index in
            Label(proposal.warnings[index], systemImage: "exclamationmark.triangle")
        }
    }

    @ViewBuilder private func sets(_ title: String, _ sets: [WorkoutProposal.Prescription]) -> some View {
        Text("\(title) (\(sets.count))").font(.subheadline.bold())
        ForEach(sets.indices, id: \.self) { index in
            Text("\(index + 1). \(sets[index].label)").monospacedDigit()
        }
    }
}

@MainActor private func demo(_ prompt: String, _ json: String) -> some View {
    let original = try? JSONDecoder().decode(WorkoutProposal.self, from: Data(Example.original.utf8))
    return ProposalView(review: ProposalReview(prompt: prompt, original: original, request: { _ in
        try await Task.sleep(for: .seconds(1))
        return Data(json.utf8)
    }, onConfirm: { _ in }, onCancel: {}))
}

#Preview("Lower body") { demo("Reduce hamstring volume on lower-body day.", Example.lower) }
#Preview("Mobility") { demo("Add mobility on Tuesday.", Example.mobility) }
#Preview("Clarification") { demo("Change my workout.", Example.notice("clarify", "Which day?")) }
#Preview("Safety") { demo("Train through sharp pain.", Example.notice("safety_stop", "Stop this exercise.")) }
#Preview("Error") { demo("Add mobility.", Example.notice("error", "Couldn’t prepare a session.")) }
