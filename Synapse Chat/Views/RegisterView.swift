//
//  RegisterView.swift
//  Synapse Chat
//
//  Created by Michael Schäfer on 26.06.26.
//
//  Registration screen (Zyklus A, Bug A2.1).
//
//  Previously, the app had no native registration flow — users had to
//  visit https://synapse.schaefer.zone in a browser to create an account,
//  then return to the app to log in. This broke the onboarding journey
//  at the very first step. This screen calls POST /register and logs the
//  user in immediately on success.
//
//  Form fields:
//    - Email (validated locally with the same regex as LoginView)
//    - Password (min 6 chars per server requirement)
//    - Confirm password (must match)
//    - Display name (optional)
//
//  Features:
//    - Password strength indicator (weak/medium/strong)
//    - Inline error messages from the server's fieldErrors response
//    - Rate-limiter integration (reuses LoginRateLimiter)
//    - Accessibility labels on all fields
//

import SwiftUI

struct RegisterView: View {

    @EnvironmentObject private var auth: AuthManager

    @State private var email: String = ""
    @State private var password: String = ""
    @State private var confirmPassword: String = ""
    @State private var displayName: String = ""
    @State private var isSubmitting: Bool = false
    @State private var localError: String? = nil
    @State private var rateLimitMessage: String? = nil
    @FocusState private var focusedField: Field?

    /// Shared rate limiter — reuses LoginRateLimiter for registration
    /// failures too, since brute-force protection applies equally.
    private let rateLimiter = LoginRateLimiter()

    @Environment(\.dismiss) private var dismiss

    private enum Field: Hashable {
        case email
        case password
        case confirmPassword
        case displayName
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

                    Text("register.create_account")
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
                        .accessibilityLabel("Email address")
                        .accessibilityHint("Enter your email to create an account")
                        .accessibilityIdentifier("register.email")
                        .onChange(of: email) { _ in
                            if localError != nil { localError = nil }
                        }

                    SecureField("Password", text: $password)
                        .textContentType(.newPassword)
                        .textFieldStyle(.roundedBorder)
                        .focused($focusedField, equals: .password)
                        .submitLabel(.next)
                        .onSubmit { focusedField = .confirmPassword }
                        .accessibilityLabel("Password")
                        .accessibilityHint("Enter a password (minimum 6 characters)")
                        .accessibilityIdentifier("register.password")

                    // Password strength indicator
                    if !password.isEmpty {
                        passwordStrengthView
                    }

                    SecureField("Confirm Password", text: $confirmPassword)
                        .textContentType(.newPassword)
                        .textFieldStyle(.roundedBorder)
                        .focused($focusedField, equals: .confirmPassword)
                        .submitLabel(.next)
                        .onSubmit { focusedField = .displayName }
                        .accessibilityLabel("Confirm password")
                        .accessibilityHint("Re-enter your password to confirm")
                        .accessibilityIdentifier("register.confirmPassword")

                    // Password match indicator
                    if !confirmPassword.isEmpty && password != confirmPassword {
                        HStack(spacing: 4) {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundColor(.red)
                                .font(.caption)
                            Text("Passwords don't match")
                                .font(.caption)
                                .foregroundColor(.red)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityElement(children: .combine)
                        .accessibilityLabel("Error: passwords do not match")
                    }

                    TextField("Display Name (optional)", text: $displayName)
                        .textContentType(.name)
                        .textFieldStyle(.roundedBorder)
                        .focused($focusedField, equals: .displayName)
                        .submitLabel(.go)
                        .onSubmit {
                            Task { await submit() }
                        }
                        .accessibilityLabel("Display name")
                        .accessibilityHint("Optional — the name shown to the AI")
                        .accessibilityIdentifier("register.displayName")

                    Button {
                        Task { await submit() }
                    } label: {
                        HStack(spacing: 8) {
                            if isSubmitting {
                                ProgressView()
                                    .controlSize(.small)
                                    .foregroundColor(.white)
                            }
                            Text(isSubmitting ? "Creating account…" : "Sign Up")
                                .frame(maxWidth: .infinity)
                        }
                        .padding(.vertical, 6)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .disabled(!canSubmit)
                    .accessibilityIdentifier("register.button")

                    // Show the local validation error if present, else
                    // fall back to the auth manager's error.
                    if let error = localError ?? auth.error {
                        HStack(alignment: .top, spacing: 6) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundColor(.red)
                                .font(.footnote)
                                .accessibilityHidden(true)
                            Text(error)
                                .font(.footnote)
                                .foregroundColor(.red)
                                .multilineTextAlignment(.leading)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 4)
                        .accessibilityElement(children: .combine)
                        .accessibilityLabel("Error: \(error)")
                        .accessibilityAddTraits(.isStaticText)
                        .accessibilityIdentifier("register.error")
                    }

                    // Rate-limit cooldown message
                    if let rateMsg = rateLimitMessage {
                        HStack(alignment: .top, spacing: 6) {
                            Image(systemName: "clock.badge.exclamationmark")
                                .foregroundColor(.orange)
                                .font(.footnote)
                                .accessibilityHidden(true)
                            Text(rateMsg)
                                .font(.footnote)
                                .foregroundColor(.orange)
                                .multilineTextAlignment(.leading)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 4)
                        .accessibilityElement(children: .combine)
                        .accessibilityLabel("Rate limited: \(rateMsg)")
                        .accessibilityAddTraits(.isStaticText)
                        .accessibilityIdentifier("register.ratelimit")
                    }
                }
                .padding(.horizontal, 32)

                Spacer(minLength: 24)

                // Back to login link
                VStack(spacing: 8) {
                    Button {
                        dismiss()
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "chevron.left")
                            Text("Already have an account? Sign in")
                        }
                        .font(.footnote)
                        .foregroundColor(.accentColor)
                    }
                    .accessibilityHint("Return to the sign-in screen")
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
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                focusedField = .email
            }
        }
    }

    // MARK: - Password Strength

    /// Visual password strength indicator. Shows a colored bar + label.
    @ViewBuilder
    private var passwordStrengthView: some View {
        let strength = Self.passwordStrength(password)
        HStack(spacing: 8) {
            // Strength bar (3 segments)
            HStack(spacing: 3) {
                ForEach(0..<3, id: \.self) { i in
                    RoundedRectangle(cornerRadius: 2)
                        .fill(i < strength.segmentCount ? strength.color : Color.secondary.opacity(0.2))
                        .frame(height: 4)
                }
            }
            .frame(maxWidth: 80)

            Text(strength.label)
                .font(.caption2)
                .foregroundColor(strength.color)

            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 4)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Password strength: \(strength.label)")
    }

    /// Computes a simple password strength rating (0-3 segments).
    ///
    /// Criteria (cumulative):
    ///   - 6+ chars → 1 segment (weak)
    ///   - 6+ chars + uppercase + lowercase → 2 segments (medium)
    ///   - 6+ chars + upper + lower + digit → 3 segments (strong)
    static func passwordStrength(_ password: String) -> (segmentCount: Int, label: String, color: Color) {
        guard password.count >= 6 else {
            return (0, "too short", .red)
        }
        let hasUpper = password.contains(where: { $0.isUppercase })
        let hasLower = password.contains(where: { $0.isLowercase })
        let hasDigit = password.contains(where: { $0.isNumber })

        if hasUpper && hasLower && hasDigit {
            return (3, "strong", .green)
        }
        if hasUpper && hasLower {
            return (2, "medium", .yellow)
        }
        return (1, "weak", .orange)
    }

    // MARK: - Helpers

    /// True when the form is submittable.
    private var canSubmit: Bool {
        !email.trimmingCharacters(in: .whitespaces).isEmpty
            && password.count >= 6
            && password == confirmPassword
            && !isSubmitting
            && Self.isValidEmail(email)
    }

    /// Reuses LoginView's email validator for consistency.
    static func isValidEmail(_ email: String) -> Bool {
        LoginView.isValidEmail(email)
    }

    private func submit() async {
        guard !isSubmitting else { return }
        focusedField = nil

        let trimmedEmail = email.trimmingCharacters(in: .whitespaces)
        let trimmedDisplay = displayName.trimmingCharacters(in: .whitespaces)

        // Local validation
        guard !trimmedEmail.isEmpty else {
            localError = "Please enter your email address."
            return
        }
        guard password.count >= 6 else {
            localError = "Password must be at least 6 characters."
            return
        }
        guard password == confirmPassword else {
            localError = "Passwords don't match."
            return
        }
        guard Self.isValidEmail(trimmedEmail) else {
            localError = "Please enter a valid email address."
            return
        }

        // Rate limiting
        guard rateLimiter.canAttempt(email: trimmedEmail) else {
            rateLimitMessage = rateLimiter.cooldownMessage(for: trimmedEmail)
                ?? "Too many failed attempts. Please wait before retrying."
            return
        }
        rateLimitMessage = nil

        isSubmitting = true
        localError = nil
        defer { isSubmitting = false }

        await auth.register(
            email: trimmedEmail,
            password: password,
            displayName: trimmedDisplay.isEmpty ? nil : trimmedDisplay
        )

        // Record outcome for rate limiting
        if auth.isAuthenticated {
            rateLimiter.recordSuccess(email: trimmedEmail)
        } else if auth.error != nil {
            rateLimiter.recordFailure(email: trimmedEmail)
            if let cooldown = rateLimiter.cooldownMessage(for: trimmedEmail) {
                rateLimitMessage = cooldown
            }
        }
    }
}

// MARK: - Previews

#if DEBUG
struct RegisterView_Previews: PreviewProvider {
    static var previews: some View {
        RegisterView()
            .environmentObject(AuthManager())
            .preferredColorScheme(.dark)
    }
}
#endif
