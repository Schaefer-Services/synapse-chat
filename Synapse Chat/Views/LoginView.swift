//
//  LoginView.swift
//  Synapse Chat
//
//  Email + password sign-in screen.
//
//  - Synapse logo (SF Symbol "brain.head.profile")
//  - Email TextField + Password SecureField
//  - Sign-in button (async via AuthManager.login)
//  - Loading indicator on the button while submitting
//  - Inline error message (from auth.error)
//  - Link to the Synapse website at the bottom
//

import SwiftUI

struct LoginView: View {

    @EnvironmentObject private var auth: AuthManager

    @State private var email: String = ""
    @State private var password: String = ""
    @State private var isSubmitting: Bool = false
    @FocusState private var focusedField: Field?

    private enum Field: Hashable {
        case email
        case password
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 24) {

                Spacer(minLength: 24)

                // Logo / title
                VStack(spacing: 8) {
                    Image(systemName: "brain.head.profile")
                        .resizable()
                        .scaledToFit()
                        .frame(width: 72, height: 72)
                        .foregroundColor(.accentColor)
                        .accessibilityHidden(true)

                    Text("app.name")
                        .font(.largeTitle.bold())

                    Text("login.signin_continue")
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                }

                // Form
                VStack(spacing: 12) {
                    TextField("Email", text: $email)
                        .textContentType(.emailAddress)
                        #if os(iOS)
                        .keyboardType(.emailAddress)
                        .autocapitalization(.none)
                        .disableAutocorrection(true)
                        #endif
                        .textFieldStyle(.roundedBorder)
                        .focused($focusedField, equals: .email)
                        .submitLabel(.next)
                        .onSubmit { focusedField = .password }
                        .accessibilityIdentifier("login.email")

                    SecureField("Password", text: $password)
                        .textContentType(.password)
                        .textFieldStyle(.roundedBorder)
                        .focused($focusedField, equals: .password)
                        .submitLabel(.go)
                        .onSubmit {
                            Task { await submit() }
                        }
                        .accessibilityIdentifier("login.password")

                    Button {
                        Task { await submit() }
                    } label: {
                        HStack(spacing: 8) {
                            if isSubmitting {
                                ProgressView()
                                    .controlSize(.small)
                                    .foregroundColor(.white)
                            }
                            Text(isSubmitting ? "Signing in…" : "Sign In")
                                .frame(maxWidth: .infinity)
                        }
                        .padding(.vertical, 6)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .disabled(!canSubmit)
                    .accessibilityIdentifier("login.button")

                    if let error = auth.error {
                        HStack(alignment: .top, spacing: 6) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundColor(.red)
                                .font(.footnote)
                            Text(error)
                                .font(.footnote)
                                .foregroundColor(.red)
                                .multilineTextAlignment(.leading)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 4)
                        .accessibilityIdentifier("login.error")
                    }
                }
                .padding(.horizontal, 32)

                Spacer(minLength: 24)

                // Link to the Synapse website
                VStack(spacing: 8) {
                    if let url = URL(string: "https://synapse.schaefer.zone") {
                        Link(destination: url) {
                            HStack(spacing: 4) {
                                Image(systemName: "globe")
                                Text("synapse.schaefer.zone")
                            }
                            .font(.footnote)
                            .foregroundColor(.secondary)
                        }
                        .accessibilityHint("Opens the Synapse website in your browser")
                    }
                }
                .padding(.bottom, 16)
            }
            .frame(maxWidth: .infinity, minHeight: 480)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.appBackground)
        #if os(iOS)
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Done") {
                    focusedField = nil
                }
            }
        }
        #endif
        .onAppear {
            // Focus the email field on first appear so the user can
            // start typing immediately.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                focusedField = .email
            }
        }
    }

    // MARK: - Helpers

    private var canSubmit: Bool {
        !email.trimmingCharacters(in: .whitespaces).isEmpty
            && !password.isEmpty
            && !isSubmitting
    }

    private func submit() async {
        guard canSubmit else { return }
        // Dismiss the keyboard before submitting.
        focusedField = nil
        isSubmitting = true
        defer { isSubmitting = false }
        await auth.login(email: email.trimmingCharacters(in: .whitespaces), password: password)
    }
}

// MARK: - Previews

#if DEBUG
struct LoginView_Previews: PreviewProvider {
    static var previews: some View {
        LoginView()
            .environmentObject(AuthManager())
            .preferredColorScheme(.dark)
    }
}
#endif
