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
//  - Inline error message (from auth.error or local email-validation)
//  - Link to the Synapse website at the bottom
//
//  Email validation:
//  The email field is validated locally with a simple regex before
//  the network call is allowed. This avoids making a futile round-trip
//  to the backend for obviously-invalid inputs like "abc" or "a@b". The
//  regex is intentionally pragmatic (matches the spec's "local-part@domain.tld"
//  shape) rather than RFC-5322-strict — the backend has the final say.
//

import SwiftUI

struct LoginView: View {

    @EnvironmentObject private var auth: AuthManager

    @State private var email: String = ""
    @State private var password: String = ""
    @State private var isSubmitting: Bool = false
    @State private var localError: String? = nil
    @State private var rateLimitMessage: String? = nil
    @State private var isShowingRegister: Bool = false
    @FocusState private var focusedField: Field?

    /// Shared rate limiter — persists across view re-creation.
    /// Owned by the View as a plain property (not @StateObject) because
    /// it has no @Published state; the UI reads it via @State refresh.
    private let rateLimiter = LoginRateLimiter()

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
                    TextField(LocalizedStringKey("login.email"), text: $email)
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
                        .accessibilityLabel(NSLocalizedString("login.accessibility.email", comment: ""))
                        .accessibilityHint(NSLocalizedString("login.accessibility.email_hint", comment: ""))
                        .accessibilityIdentifier("login.email")
                        .onChange(of: email) { _ in
                            // Clear local error as soon as the user edits.
                            if localError != nil { localError = nil }
                        }

                    SecureField(LocalizedStringKey("login.password"), text: $password)
                        .textContentType(.password)
                        .textFieldStyle(.roundedBorder)
                        .focused($focusedField, equals: .password)
                        .submitLabel(.go)
                        .onSubmit {
                            Task { await submit() }
                        }
                        .accessibilityLabel(NSLocalizedString("login.accessibility.password", comment: ""))
                        .accessibilityHint(NSLocalizedString("login.accessibility.password_hint", comment: ""))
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
                            Text(isSubmitting ? NSLocalizedString("login.signing_in", comment: "") : NSLocalizedString("login.button", comment: ""))
                                .frame(maxWidth: .infinity)
                        }
                        .padding(.vertical, 6)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .disabled(!canSubmit)
                    .accessibilityIdentifier("login.button")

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
                        // Bug C.5: Mark as accessibility element so VoiceOver
                        // announces the error immediately when it appears.
                        .accessibilityElement(children: .combine)
                        .accessibilityLabel(String(format: NSLocalizedString("common.accessibility.error_prefix", comment: ""), error))
                        .accessibilityAddTraits(.isStaticText)
                        .accessibilityIdentifier("login.error")
                    }

                    // Bug D.2: Show rate-limit cooldown message when active.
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
                        .accessibilityIdentifier("login.ratelimit")
                    }
                }
                .padding(.horizontal, 32)

                Spacer(minLength: 24)

                // Bug A2.3: Registration link — lets the user create an
                // account without leaving the app.
                VStack(spacing: 8) {
                    Button {
                        isShowingRegister = true
                    } label: {
                        HStack(spacing: 4) {
                            Text(LocalizedStringKey("login.no_account"))
                                .foregroundColor(.secondary)
                            Text(LocalizedStringKey("login.sign_up"))
                                .fontWeight(.semibold)
                                .foregroundColor(.accentColor)
                        }
                        .font(.footnote)
                    }
                    .accessibilityIdentifier("login.signup")
                    .accessibilityHint(NSLocalizedString("login.accessibility.signup_hint", comment: ""))

                    // Link to the Synapse website
                    if let url = URL(string: "https://synapse.schaefer.zone") {
                        Link(destination: url) {
                            HStack(spacing: 4) {
                                Image(systemName: "globe")
                                Text("synapse.schaefer.zone")
                            }
                            .font(.footnote)
                            .foregroundColor(.secondary)
                        }
                        .accessibilityHint(NSLocalizedString("login.accessibility.website_hint", comment: ""))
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
                Button(LocalizedStringKey("common.done")) {
                    focusedField = nil
                }
            }
        }
        #endif
        .fullScreenCover(isPresented: $isShowingRegister) {
            RegisterView()
                .environmentObject(auth)
        }
        .onAppear {
            // Focus the email field on first appear so the user can
            // start typing immediately.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                focusedField = .email
            }
        }
    }

    // MARK: - Helpers

    /// True when the form is submittable: email + password non-empty,
    /// email passes local validation, and no submission is in flight.
    private var canSubmit: Bool {
        !email.trimmingCharacters(in: .whitespaces).isEmpty
            && !password.isEmpty
            && !isSubmitting
            && Self.isValidEmail(email)
    }

    /// Pragmatic email validator. Matches the spec's
    /// "local-part@domain.tld" shape: non-whitespace local-part, "@",
    /// non-whitespace domain, ".", non-whitespace TLD of at least 2 chars.
    ///
    /// This is intentionally NOT RFC-5322-strict — the backend has the
    /// final say. The goal is to reject obviously-invalid inputs like
    /// "abc" or "a@b" before they hit the network.
    ///
    /// Marked `static` so it can be unit-tested directly.
    static func isValidEmail(_ email: String) -> Bool {
        let trimmed = email.trimmingCharacters(in: .whitespaces)
        guard trimmed.count >= 5 else { return false }  // "a@b.c" = 5 chars minimum
        // Pattern: ^\S+@\S+\.\S{2,}$
        // - \S+ : one or more non-whitespace chars (local part)
        // - @   : literal @
        // - \S+ : one or more non-whitespace chars (domain)
        // - \.  : literal dot
        // - \S{2,} : TLD of at least 2 non-whitespace chars
        let pattern = #"^\S+@\S+\.\S{2,}$"#
        return trimmed.range(of: pattern, options: .regularExpression) != nil
    }

    private func submit() async {
        guard !isSubmitting else { return }
        // Dismiss the keyboard before submitting.
        focusedField = nil

        // Local validation: reject obviously-invalid emails before
        // making a network call. The error message is shown inline.
        let trimmedEmail = email.trimmingCharacters(in: .whitespaces)
        guard !trimmedEmail.isEmpty else {
            localError = NSLocalizedString("login.error.empty_email", comment: "")
            return
        }
        guard !password.isEmpty else {
            localError = NSLocalizedString("login.error.empty_password", comment: "")
            return
        }
        guard Self.isValidEmail(trimmedEmail) else {
            localError = NSLocalizedString("login.error.invalid_email", comment: "")
            return
        }

        // Bug D.2: Client-side rate limiting — check before network call.
        guard rateLimiter.canAttempt(email: trimmedEmail) else {
            rateLimitMessage = rateLimiter.cooldownMessage(for: trimmedEmail)
                ?? NSLocalizedString("login.rate_limited", comment: "")
            return
        }
        rateLimitMessage = nil

        isSubmitting = true
        localError = nil
        defer { isSubmitting = false }
        await auth.login(email: trimmedEmail, password: password)

        // Record the outcome for rate limiting.
        if auth.isAuthenticated {
            rateLimiter.recordSuccess(email: trimmedEmail)
        } else if auth.error != nil {
            rateLimiter.recordFailure(email: trimmedEmail)
            // If the failure pushed us into a cooldown, show the message.
            if let cooldown = rateLimiter.cooldownMessage(for: trimmedEmail) {
                rateLimitMessage = cooldown
            }
        }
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
