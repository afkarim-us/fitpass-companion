import SwiftUI

enum ReviewEligibility {
    static func canReview(_ lesson: JSON, cycleStart: Date?, now: Date = Date()) -> Bool {
        let reservation = lesson["schedule"]["reservation"]
        guard !reservation.id.isEmpty, reservation["status"].text == "attended",
              let date = apiDate(lesson["schedule"]["lesson_time"].text), date < now,
              cycleStart.map({ date >= $0 }) ?? true else { return false }
        let review = reservation["review"]
        return review.isNull || review == .bool(false)
    }
}

struct ReviewSheet: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) private var dismiss
    let lesson: JSON
    @State private var grade = 0
    @State private var comments = ""
    @State private var busy = false
    @State private var error: String?
    @State private var uncertain = false
    @State private var submitted = false
    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text(lesson.name).font(.title2.bold())
                    Text(lesson["gym"].name).foregroundStyle(.secondary)
                    if let date = apiDate(lesson["schedule"]["lesson_time"].text) {
                        Text(date, style: .date).font(.subheadline)
                    }
                }
                if submitted {
                    Section { Label("Gracias. Tu calificación se envió.", systemImage: "checkmark.circle.fill").foregroundStyle(Brand.blue) }
                } else {
                    Section("¿Cómo estuvo tu clase?") {
                        HStack(spacing: 8) {
                            ForEach(1...5, id: \.self) { star in
                                Button { grade = star } label: {
                                    Image(systemName: star <= grade ? "star.fill" : "star")
                                        .font(.title).frame(minWidth: 44, minHeight: 52)
                                }.buttonStyle(.plain).foregroundStyle(Brand.blue)
                                    .accessibilityLabel("\(star) de 5 estrellas")
                                    .accessibilityAddTraits(grade == star ? .isSelected : [])
                            }
                        }
                        Text(grade == 0 ? "Elige de 1 a 5 estrellas" : "\(grade) de 5 estrellas").foregroundStyle(.secondary)
                    }.disabled(busy || uncertain)
                    Section("Comentario opcional") {
                        TextField("¿Qué te gustó? ¿Qué podría mejorar?", text: $comments, axis: .vertical)
                            .lineLimit(3...7).disabled(busy || uncertain)
                    }
                    Section {
                        Text("Tu calificación y comentario se enviarán a Fitpass para esta reserva.").font(.footnote).foregroundStyle(.secondary)
                        Button { Task { await submit() } } label: {
                            HStack { Spacer(); if busy { ProgressView() }; Text("Enviar calificación").bold(); Spacer() }
                        }.disabled(grade == 0 || busy || uncertain)
                        if let error { Text(error).foregroundStyle(.red) }
                        if uncertain {
                            Button("Cerrar y comprobar mis clases") { dismiss(); Task { try? await store.refreshAccount() } }
                        }
                    }
                }
            }.scrollContentBackground(.hidden).background(Brand.background)
                .navigationTitle(submitted ? "Calificación enviada" : "Califica tu clase").navigationBarTitleDisplayMode(.inline)
                .toolbar { Button(submitted ? "Listo" : "Cerrar") { dismiss() }.disabled(busy) }
                .interactiveDismissDisabled(busy)
        }
    }
    private func submit() async {
        guard !busy, !submitted, !uncertain else { return }
        busy = true; error = nil; defer { busy = false }
        do { try await store.submitReview(lesson: lesson, grade: grade, comments: comments.trimmingCharacters(in: .whitespacesAndNewlines)); submitted = true }
        catch let problem as APIProblem where problem.status != nil && problem.status! < 500 { error = problem.localizedDescription }
        catch {
            uncertain = true
            self.error = "No pudimos confirmar el resultado. Comprueba tus clases antes de volver a enviar para evitar duplicados."
        }
    }
}
