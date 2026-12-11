import SwiftUI

struct AssistantLine: Identifiable {
    let id = UUID()
    var fromUser: Bool
    var text: String
    var success: Bool = true
    var addedStopID: UUID? = nil
    var undone: Bool = false
}

/// Type or dictate what you want done to the trip.
struct AssistantSheet: View {
    let tripID: UUID
    let onSmartPlan: () -> Void

    @Environment(TripStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var locator = LocationService()
    @State private var lines: [AssistantLine] = []
    @State private var text = ""
    @State private var busy = false
    @State private var haptic = 0
    @FocusState private var focused: Bool

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if lines.isEmpty {
                        intro
                    }
                    ForEach(lines) { line in
                        bubble(line)
                    }
                    if busy {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text("Working on it…").font(.footnote).foregroundStyle(.secondary)
                        }
                        .padding(.leading, 4)
                    }
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(Color(.systemGroupedBackground))
            .safeAreaInset(edge: .bottom) {
                inputBar
            }
            .navigationTitle("Ask Mileway")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }.fontWeight(.semibold)
                }
            }
            .sensoryFeedback(.success, trigger: haptic)
            .onAppear { focused = true }
        }
        .presentationDetents([.medium, .large])
    }

    private var intro: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Tell me what to change", systemImage: "sparkles")
                .font(.headline)
            Text("Type it, or tap the microphone on the keyboard and say it. I'll find the place and add it to the trip.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 8) {
                ForEach(Assistant.examples, id: \.self) { example in
                    Button {
                        send(example)
                    } label: {
                        HStack {
                            Text(example).font(.subheadline.weight(.medium)).multilineTextAlignment(.leading)
                            Spacer(minLength: 8)
                            Image(systemName: "arrow.up.circle.fill").foregroundStyle(Theme.accent)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 11)
                        .foregroundStyle(Color.primary)
                        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    .buttonStyle(CardPressStyle())
                }
            }
            Text(TripAI.statusLine)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private func bubble(_ line: AssistantLine) -> some View {
        HStack {
            if line.fromUser { Spacer(minLength: 40) }
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .top, spacing: 8) {
                    if !line.fromUser {
                        Image(systemName: line.success ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                            .foregroundStyle(line.success ? Color.green : Color.orange)
                    }
                    Text(line.text)
                        .font(.subheadline)
                        .foregroundStyle(line.fromUser ? Color.white : Color.primary)
                }
                if line.addedStopID != nil {
                    if line.undone {
                        Text("Removed again").font(.caption).foregroundStyle(.secondary)
                    } else {
                        Button("Undo") { undo(line) }
                            .font(.caption.weight(.bold))
                    }
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(line.fromUser ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(Color(.secondarySystemGroupedBackground)),
                        in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            if !line.fromUser { Spacer(minLength: 40) }
        }
    }

    private var inputBar: some View {
        HStack(spacing: 10) {
            TextField("Find gas ahead, add a hotel near…", text: $text, axis: .vertical)
                .lineLimit(1...3)
                .focused($focused)
                .submitLabel(.send)
                .onSubmit { send(text) }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(Color.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            Button {
                send(text)
            } label: {
                Image(systemName: "arrow.up.circle.fill")
                    .font(.system(size: 32))
                    .foregroundStyle(canSend ? Theme.accent : Color.gray.opacity(0.4))
            }
            .disabled(!canSend)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(.regularMaterial)
    }

    private var canSend: Bool {
        !busy && !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func send(_ raw: String) {
        let request = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !request.isEmpty, !busy else { return }
        text = ""
        busy = true
        lines.append(AssistantLine(fromUser: true, text: request))
        Task {
            let reply = await Assistant.handle(request, tripID: tripID, store: store, locator: locator)
            busy = false
            lines.append(AssistantLine(fromUser: false, text: reply.text, success: reply.success, addedStopID: reply.addedStopID))
            if reply.success { haptic += 1 }
            if reply.openSmartPlan {
                dismiss()
                onSmartPlan()
            }
        }
    }

    private func undo(_ line: AssistantLine) {
        guard let id = line.addedStopID, let i = lines.firstIndex(where: { $0.id == line.id }) else { return }
        store.update(tripID) { t in t.stops.removeAll { $0.id == id } }
        store.route(tripID)
        lines[i].undone = true
    }
}
