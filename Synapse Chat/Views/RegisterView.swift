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

    /// Per-view rate-limiter instance. Reuses `LoginRateLimiter` for
    /// registration failures too, since brute-force protection applies
    /// equally. Like `LoginView`, the instance is recreated on every
    /// body evaluation but the attempt counters persist in `UserDefaults`.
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
                    TextField(LocalizedStringKey("register.email_placeholder"), text: $email)
                        .textContentType(.emailAddress)
                        #if os(iOS)
                        .keyboardType(.emailAddress)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled(true)
                        #endif
                        .textFieldStyle(.roundedBorder)
                        .focused($focusedField, equals: .email)
                        .submitLabel(.next)
                        .onSubmit { focusedField = .password }
                        .accessibilityLabel(NSLocalizedString("register.accessibility.email", comment: ""))
                        .accessibilityHint(NSLocalizedString("register.accessibility.email_hint", comment: ""))
                        .accessibilityIdentifier("register.email")
                        .onChange(of: email) { _ in
                            clearTransientErrors()
                        }

                    SecureField(LocalizedStringKey("register.password_placeholder"), text: $password)
                        .textContentType(.newPassword)
                        .textFieldStyle(.roundedBorder)
                        .focused($focusedField, equals: .password)
                        .submitLabel(.next)
                        .onSubmit { focusedField = .confirmPassword }
                        .accessibilityLabel(NSLocalizedString("register.accessibility.password", comment: ""))
                        .accessibilityHint(NSLocalizedString("register.accessibility.password_hint", comment: ""))
                        .accessibilityIdentifier("register.password")
                        .onChange(of: password) { _ in
                            clearTransientErrors()
                        }

                    // Password strength indicator
                    if !password.isEmpty {
                        passwordStrengthView
                    }

                    SecureField(LocalizedStringKey("register.confirm_password"), text: $confirmPassword)
                        .textContentType(.newPassword)
                        .textFieldStyle(.roundedBorder)
                        .focused($focusedField, equals: .confirmPassword)
                        .submitLabel(.next)
                        .onSubmit { focusedField = .displayName }
                        .accessibilityLabel(NSLocalizedString("register.accessibility.confirm_password", comment: ""))
                        .accessibilityHint(NSLocalizedString("register.accessibility.confirm_password_hint", comment: ""))
                        .accessibilityIdentifier("register.confirmPassword")
                        .onChange(of: confirmPassword) { _ in
                            clearTransientErrors()
                        }

                    // Password match indicator
                    if !confirmPassword.isEmpty && password != confirmPassword {
                        HStack(spacing: 4) {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundColor(.red)
                                .font(.caption)
                            Text(LocalizedStringKey("register.passwords_dont_match"))
                                .font(.caption)
                                .foregroundColor(.red)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityElement(children: .combine)
                        .accessibilityLabel(NSLocalizedString("register.accessibility.error_passwords_match", comment: ""))
                    }

                    TextField(LocalizedStringKey("register.display_name_optional"), text: $displayName)
                        .textContentType(.name)
                        .textFieldStyle(.roundedBorder)
                        .focused($focusedField, equals: .displayName)
                        .submitLabel(.go)
                        .onSubmit {
                            Task { await submit() }
                        }
                        .accessibilityLabel(NSLocalizedString("register.accessibility.display_name", comment: ""))
                        .accessibilityHint(NSLocalizedString("register.accessibility.display_name_hint", comment: ""))
                        .accessibilityIdentifier("register.displayName")
                        .onChange(of: displayName) { _ in
                            clearTransientErrors()
                        }

                    Button {
                        Task { await submit() }
                    } label: {
                        HStack(spacing: 8) {
                            if isSubmitting {
                                ProgressView()
                                    .controlSize(.small)
                                    .foregroundColor(.white)
                            }
                            Text(isSubmitting ? NSLocalizedString("register.signing_up", comment: "") : NSLocalizedString("register.sign_up_button", comment: ""))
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
                        .accessibilityLabel(String(format: NSLocalizedString("common.accessibility.error_prefix", comment: ""), error))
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
                        .accessibilityLabel(String(format: NSLocalizedString("common.accessibility.rate_limited_prefix", comment: ""), rateMsg))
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
                            Text(LocalizedStringKey("register.already_have_account"))
                        }
                        .font(.footnote)
                        .foregroundColor(.accentColor)
                    }
                    .accessibilityHint(NSLocalizedString("register.accessibility.back_hint", comment: ""))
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
                Button(LocalizedStringKey("common.done")) {
                    focusedField = nil
                }
            }
        }
        #endif
        .task {
            // Focus the email field on first appear so the user can
            // start typing immediately.
            //
            // `.task` + `Task.sleep` is cancellable when the view
            // disappears (e.g. if the user immediately swipes the cover
            // down), unlike `DispatchQueue.main.asyncAfter` which fires
            // unconditionally and can re-focus a field in a window that
            // is no longer key.
            try? await Task.sleep(nanoseconds: 300_000_000)
            focusedField = .email
        }
        .onChange(of: auth.isAuthenticated) { isAuth in
            // Auto-dismiss the Register cover the instant registration
            // succeeds. `AuthManager.register()` flips
            // `isAuthenticated` to `true` on success; without this
            // observer the cover would stay open and the user would see
            // the registration form on top of the already-rendered
            // ChatView.
            if isAuth {
                dismiss()
            }
        }
    }

    /// Clears every transient error surface (local validation error,
    /// rate-limit cooldown message, and the shared `AuthManager.error`)
    /// so a stale message from a previous failed attempt doesn't keep
    /// displaying while the user is mid-correction.
    ///
    /// Mirrors `LoginView.clearTransientErrors()` so both auth screens
    /// behave consistently: any edit clears the banner, the next submit
    /// repopulates it if there's still a problem.
    private func clearTransientErrors() {
        if localError != nil { localError = nil }
        if rateLimitMessage != nil { rateLimitMessage = nil }
        if auth.error != nil { auth.error = nil }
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
        .accessibilityLabel(String(format: NSLocalizedString("register.accessibility.password_strength_prefix", comment: ""), strength.label))
    }

    /// Computes a simple password strength rating (0-3 segments).
    ///
    /// Criteria (cumulative):
    ///   - 6+ chars → 1 segment (weak)
    ///   - 6+ chars + uppercase + lowercase → 2 segments (medium)
    ///   - 6+ chars + upper + lower + digit → 3 segments (strong)
    static func passwordStrength(_ password: String) -> (segmentCount: Int, label: String, color: Color) {
        guard password.count >= 6 else {
            return (0, NSLocalizedString("register.password_strength.too_short", comment: ""), .red)
        }
        let hasUpper = password.contains(where: { $0.isUppercase })
        let hasLower = password.contains(where: { $0.isLowercase })
        let hasDigit = password.contains(where: { $0.isNumber })

        if hasUpper && hasLower && hasDigit {
            return (3, NSLocalizedString("register.password_strength.strong", comment: ""), .green)
        }
        if hasUpper && hasLower {
            return (2, NSLocalizedString("register.password_strength.medium", comment: ""), .yellow)
        }
        return (1, NSLocalizedString("register.password_strength.weak", comment: ""), .orange)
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
            localError = NSLocalizedString("register.error.empty_email", comment: "")
            return
        }
        guard password.count >= 6 else {
            localError = NSLocalizedString("register.error.password_too_short", comment: "")
            return
        }
        guard password == confirmPassword else {
            localError = NSLocalizedString("register.error.passwords_dont_match", comment: "")
            return
        }
        guard Self.isValidEmail(trimmedEmail) else {
            localError = NSLocalizedString("register.error.invalid_email", comment: "")
            return
        }

        // Rate limiting
        guard rateLimiter.canAttempt(email: trimmedEmail) else {
            rateLimitMessage = rateLimiter.cooldownMessage(for: trimmedEmail)
                ?? NSLocalizedString("login.rate_limited", comment: "")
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
