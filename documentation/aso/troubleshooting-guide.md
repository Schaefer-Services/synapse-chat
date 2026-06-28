# Troubleshooting Guide — App Store Rejections

> The 5 most common reasons Synapse Chat (and AI-chat apps in general) get
> rejected by Apple Review, and concrete steps to fix each.

---

## Rejection 1: "Guideline 4.3 - Spam - Design"

> *Your app provides the same experience as the existing Synapse web app
> at synapse.schaefer.zone. Apps should not be wrappers around websites.*

### Why it happens

Apple's reviewers see a chat UI and conclude "this is just a web view".
This is the **#1 rejection for chat apps**, especially when a public web
client exists.

### How to fix

1. **Audit your screenshot**: it must clearly show native iOS affordances.
   Specifically:
   - Push notification banners (Concept 2).
   - File picker (Concept 3) — only native apps can use `UIDocumentPicker`.
   - Reply / quote UI (Concept 4) — native gesture.
2. **In App Review Information → Notes**, paste:

   ```
   Synapse Chat is a native SwiftUI app, not a web wrapper. Native
   features the web client cannot do:

     • Push notifications via APNs (lock-screen inline reply)
       — iOS/iPadOS only; tvOS does not support third-party APNs.
     • UIDocumentPickerViewController for file attachments
     • Background fetch (UIBackgroundModes = fetch) for adaptive
       polling of new messages every 30 s while in the background
     • Keychain Services for secure token storage (JWT + Mind Key)
     • Apple TV target with focus-engine navigation
     • Local cache (CachesDirectory + UserDefaults) for offline
       reading — no Core Data / SwiftData stack; see
       `documentation/architecture.md` Persistenz section.

   The web client at synapse.schaefer.zone is a separate product with
   a different codebase (TypeScript + React). This iOS app is hand-coded
   Swift and does not load any web content via WKWebView.
   ```

3. **Add an "About this app" screen** in Settings showing the build
   number and native framework versions (SwiftUI, Foundation, Security,
   UserNotifications).
4. **If still rejected**: appeal via the Resolution Center with a screen
   recording showing the native features in action. Include the bundle's
   binary listing (`nm` output) proving no `WKWebView` symbol is present.

### Prevention

- Don't use `WKWebView` anywhere — not even for the privacy policy
  (open it in Safari via `UIApplication.shared.open(url:)` instead).
- Ship an Apple TV target alongside iOS; Apple treats multi-platform
  apps as more clearly "native".
- Submit the macOS target simultaneously — it's harder to call a Mac
  app a "web wrapper".

---

## Rejection 2: "Guideline 5.1.2 - Privacy - Data Use"

> *Your app's Privacy Nutrition Label does not match the data collected
> by the app. The app transmits user content (chat messages) to your
> server, but this is not declared.*

### Why it happens

Developers often forget to declare "User Content" in the App Privacy
section because the data goes to *their own* server, not to a third-party
analytics provider.

### How to fix

1. Go to **App Store Connect → App Privacy**.
2. Click **Edit** next to Data Collection.
3. Add **User Content → Emails or Text Messages → Chat** (or "Other User
   Content" for AI responses).
4. Mark it as:
   - **Used to track?** No.
   - **Linked to user identity?** Yes (the message belongs to a logged-in user).
   - **Purposes**: App Functionality only.
5. Save and re-submit.

### Also check

- **Email Address** must be declared (used for login).
- **Device ID** must be declared (the APNs push token is treated as a
  device identifier).
- Do NOT declare fields you don't collect (location, photos, contacts).

### Prevention

Run `xcrun privacy-manifest-validator` before each submission to verify
the manifest matches reality.

---

## Rejection 3: "Guideline 2.5.1 - Performance - Software Requirements"

> *Your app uses or references the following non-public API:*

### Why it happens

- A dependency (e.g., an outdated analytics SDK) calls a private
  `_UIDevice...` selector.
- Code uses `performSelector:` with a string that resolves to a private
  method.
- The app reads from `LSApplicationProxy` or `_SCPreferences`.

### How to fix

1. Run the static analyzer:
   ```bash
   xcrun static Analyzer -target Synapse\ Chat.app
   ```
2. List all imported symbols:
   ```bash
   nm -u Synapse\ Chat.app/Synapse\ Chat | grep '^ _' | sort -u
   ```
3. Look for any symbol starting with `_UI`, `_NS`, `_CF` followed by an
   underscore (e.g. `_UIWindow__setLimitedWindowScene`) — these are
   private.
4. Common culprits in 2025:
   - `SVProgressHUD` (older versions) — replace with a native SwiftUI
     progress view.
   - `MBProgressHUD` — same.
   - Any library that swizzles `UIViewController` methods.
5. Remove the offending library or update to a newer version that
   doesn't use private APIs.
6. **Re-build, re-archive, re-upload**.

### Prevention

- Audit third-party dependencies before adding them:
  `pod spec lint` / SPM repo inspection.
- Pin dependencies to specific versions in `Package.resolved`.
- CI runs `nm -u` as a step and fails on any private-symbol match.

---

## Rejection 4: "Guideline 4.2.5 - AI-Generated Content"

> *Your app generates content using artificial intelligence but does not
> provide adequate safeguards or disclosures.*

### Why it happens

In 2024 Apple added specific clauses for AI apps. Required:

1. Clear UI indication that content is AI-generated.
2. Safeguards against prohibited content (CSAM, harassment, etc.).
3. Disclaimers that AI can be inaccurate.

### How to fix

1. **Add an AI badge** to every AI message bubble. A small "🧠" or
   "AI" label is sufficient. Already part of Synapse Chat's design.
2. **First-launch onboarding**: add a screen showing:

   > *Synapse Chat uses artificial intelligence to generate responses.*
   > *AI can make mistakes. Verify important information independently.*
   > *Do not use AI responses for medical, legal, or financial advice.*

   User must tap "I understand" to proceed.
3. **Filtering**: ensure the Synapse server has a documented content
   moderation pipeline (input + output filtering). Document the
   categories blocked: CSAM, hate, self-harm, sexual, violence,
   harassment.
4. **Report mechanism**: long-press any AI message → "Report". This
   posts to `/api/reports` on the server. Mention this in the review
   notes.
5. **Update App Review Notes** to explicitly state the safeguards:

   ```
   AI safeguards in Synapse Chat:

     • AI badge on every AI-generated message bubble.
     • First-launch onboarding screen with disclaimer.
     • Server-side input filtering (blocked categories: CSAM, hate,
       self-harm, sexual, violence).
     • Server-side output filtering before delivery to the client.
     • In-app "Report" mechanism (long-press any AI message).
     • No generation of real-person likenesses or deepfakes.
     • No medical, legal, or financial advice — disclaimed at launch.
   ```

### Prevention

- Add the AI badge to the Figma mockups before writing any SwiftUI code.
- Add the onboarding screen as the first thing the user sees on
  first-launch (use `UserDefaults` to skip on subsequent launches).

---

## Rejection 5: "Guideline 2.1 - Performance - App Completeness"

> *We were unable to sign in with the demo account provided. Please
> provide working credentials.*

### Why it happens

- Demo account password expired.
- Server was down during review.
- Demo account was deleted.
- Login form pre-fills the wrong server URL.
- The reviewer is in a region where your server is slow / blocked.

### How to fix

1. **Re-verify the demo account**:
   - Open the App Store build on your own device.
   - Sign out of your normal account.
   - Sign in as `reviewer@synapse.schaefer.zone` with the password
     you provided.
   - Confirm: chat list loads, can send a message, can attach a file.
2. **Confirm server uptime**:
   - Visit <https://synapse.schaefer.zone/health> — must return 200 OK.
   - Set up monitoring (UptimeRobot, Pingdom) that emails you within
     1 minute of downtime.
3. **Rotate the demo password**, update ASC → App Review Information
   → Demo Account.
4. **Add a backup demo account** in case the first one gets locked
   out due to repeated failed logins:
   ```
   Backup:
   Email:    reviewer2@synapse.schaefer.zone
   Password: Review-Synapse-Backup-2025!
   ```
5. **In review notes**, add the server status page URL:
   <https://synapse.schaefer.zone/status> so the reviewer can check.

### Prevention

- Treat the demo account as production: never delete it, never expire
  the password automatically.
- CI runs a "demo login test" every hour: a headless script that POSTs
  to `/api/auth/login` with the demo credentials and alerts Slack if
  it fails.
- Keep the demo account's chat history pre-seeded with realistic
  conversations so the reviewer sees a populated UI immediately.

---

## Bonus: Pre-emptive Appeals

If you receive a rejection that you believe is incorrect:

1. **Do not** immediately re-submit the same binary — Apple may flag
   this as spamming the review queue.
2. Use the **Resolution Center** to reply with a calm, factual
   explanation. Cite the specific guideline number and explain why
   your app complies.
3. If the Resolution Center reply is unsatisfactory, file a formal
   appeal at <https://developer.apple.com/app-store/disputes/>.
4. Response time: 2–5 business days.

---

## Useful References

- [App Review Guidelines](https://developer.apple.com/app-store/review/guidelines/)
- [App Store Connect Help](https://help.apple.com/app-store-connect/)
- [Common App Rejections](https://developer.apple.com/app-store/review/rejections/)
- [Apple Developer Forums — App Review](https://developer.apple.com/forums/tags/app-review)
