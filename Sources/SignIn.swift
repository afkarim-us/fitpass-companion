import SwiftUI

struct FriendlySignInView: View {
    @EnvironmentObject var store: Store
    @State private var email = ""
    @State private var password = ""
    @State private var showPassword = false
    @State private var busy = false
    @State private var message: String?
    @FocusState private var field: Field?
    private enum Field { case email, password }
    private var canSubmit: Bool { !email.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !password.isEmpty && !busy }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 25) {
                HStack(spacing: 10) {
                    Image(systemName: "circle.hexagongrid.fill").font(.title3).foregroundStyle(Brand.blue)
                    Text("FP Companion").font(.subheadline.bold())
                }.padding(.top, 18)
                ZStack {
                    Circle().fill(Brand.softBlue).frame(width: 92, height: 92)
                    Image(systemName: "figure.indoor.cycle").font(.system(size: 42, weight: .medium)).foregroundStyle(Brand.blue)
                    Image(systemName: "checkmark.circle.fill").font(.title2).foregroundStyle(Brand.blue).background(.white, in: Circle()).offset(x: 35, y: 30)
                }.frame(maxWidth: .infinity).padding(.top, 5).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 10) {
                    Text("Qué bueno\nverte por aquí.").font(.system(.largeTitle, design: .rounded, weight: .bold)).tracking(-0.7)
                    Text("Entra con tu cuenta Fitpass y encuentra tu próxima clase.").font(.body).foregroundStyle(.secondary).lineSpacing(3)
                }
                VStack(alignment: .leading, spacing: 19) {
                    VStack(alignment: .leading, spacing: 9) {
                        Text("Tu correo").font(.subheadline.bold())
                        HStack(spacing: 12) {
                            Image(systemName: "envelope").foregroundStyle(.secondary)
                            TextField("nombre@correo.com", text: $email)
                                .textContentType(.username).keyboardType(.emailAddress).textInputAutocapitalization(.never).autocorrectionDisabled()
                                .focused($field, equals: .email).submitLabel(.next).onSubmit { field = .password }
                                .accessibilityLabel("Correo electrónico")
                        }.padding(16).background(.white, in: RoundedRectangle(cornerRadius: 14))
                            .overlay(RoundedRectangle(cornerRadius: 14).stroke(field == .email ? Brand.blue : .clear, lineWidth: 1.5))
                    }
                    VStack(alignment: .leading, spacing: 9) {
                        Text("Tu contraseña").font(.subheadline.bold())
                        HStack(spacing: 12) {
                            Image(systemName: "lock").foregroundStyle(.secondary)
                            Group {
                                if showPassword { TextField("Contraseña de Fitpass", text: $password) }
                                else { SecureField("Contraseña de Fitpass", text: $password) }
                            }.textContentType(.password).textInputAutocapitalization(.never).autocorrectionDisabled()
                                .focused($field, equals: .password).submitLabel(.go).onSubmit { if canSubmit { Task { await login() } } }
                                .accessibilityLabel("Contraseña").privacySensitive()
                            Button { showPassword.toggle() } label: {
                                Image(systemName: showPassword ? "eye.slash" : "eye").frame(minWidth: 36, minHeight: 44)
                            }.accessibilityLabel(showPassword ? "Ocultar contraseña" : "Mostrar contraseña")
                        }.padding(.leading, 16).padding(.trailing, 8).padding(.vertical, 5)
                            .background(.white, in: RoundedRectangle(cornerRadius: 14))
                            .overlay(RoundedRectangle(cornerRadius: 14).stroke(field == .password ? Brand.blue : .clear, lineWidth: 1.5))
                    }
                    if let message {
                        Label(message, systemImage: "exclamationmark.circle").font(.footnote).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
                    }
                    Button { Task { await login() } } label: {
                        HStack(spacing: 10) {
                            Spacer()
                            if busy { ProgressView().tint(.white) }
                            Text(busy ? "Entrando…" : "Entrar").font(.headline)
                            if !busy { Image(systemName: "arrow.right") }
                            Spacer()
                        }.foregroundStyle(.white).padding(17).background(Brand.blue.opacity(canSubmit || busy ? 1 : 0.45), in: RoundedRectangle(cornerRadius: 15))
                    }.disabled(!canSubmit)
                }
                VStack(alignment: .leading, spacing: 12) {
                    Label("Tu sesión queda guardada de forma segura.", systemImage: "checkmark.shield").font(.footnote)
                    Text("Usa tu cuenta existente de Fitpass. Tu contraseña no se guarda y se envía directamente a Fitpass.")
                        .font(.caption).foregroundStyle(.secondary).lineSpacing(3)
                }.padding(.horizontal, 4)
            }.padding(.horizontal, 24).padding(.bottom, 30)
        }.scrollDismissesKeyboard(.interactively).background(Brand.background).foregroundStyle(Brand.ink)
            .navigationBarHidden(true)
            .onDisappear { password = "" }
    }
    private func login() async {
        guard canSubmit else { return }
        field = nil; busy = true; message = nil
        defer { busy = false }
        do { try await store.signIn(email: email.trimmingCharacters(in: .whitespacesAndNewlines), password: password); password = "" }
        catch { message = error.localizedDescription }
    }
}
