# App Store Connect Setup — Synapse Chat

> Step-by-step guide to set up Synapse Chat in App Store Connect for the
> first App Store submission.

---

## 1. Prerequisites

Before you start in App Store Connect, make sure you have:

- [ ] A paid **Apple Developer Program** membership ($99/year).
- [ ] An **App ID** registered in the Developer Portal with:
  - [ ] Bundle ID: `de.schaefer-services.Synapse-Chat`
  - [ ] Capabilities: Push Notifications
  - [ ] Service: Apple Push Notification service (APNs)
- [ ] A **provisioning profile** for App Store distribution.
- [ ] A **distribution certificate** installed in Keychain.
- [ ] Xcode 16+ with the project opened and signed correctly.

---

## 2. Create the App in App Store Connect

1. Sign in at <https://appstoreconnect.apple.com>.
2. **My Apps → + → New App**.
3. Fill in:

   | Field                | Value                              |
   |----------------------|------------------------------------|
   | Platforms            | iOS, macOS, tvOS                   |
   | Name                 | Synapse Chat                       |
   | Primary Language     | English (U.S.)                     |
   | Bundle ID            | de.schaefer-services.Synapse-Chat  |
   | SKU                  | synapse-chat-ios                   |
   | User Access          | Full Access                        |

4. Click **Create**.

---

## 3. App Information

Open the new app → **App Information** tab:

| Field                  | Value                                                        |
|------------------------|--------------------------------------------------------------|
| Name                   | Synapse Chat                                                 |
| Subtitle               | Chat with your AI assistant (max 30 chars)                   |
| Privacy Policy URL     | <https://synapse.schaefer.zone/privacy>                      |
| Primary Category       | **Productivity**                                             |
| Secondary Category     | **Developer Tools**                                          |
| Content Rights         | Does not contain third-party content                         |

### Why Productivity?

> Synapse Chat is fundamentally a productivity / communication tool: users
> interact with an AI assistant to draft, summarize, translate, and
> brainstorm — directly within a chat interface. The Productivity category
> best reflects this core workflow. Apple's category definition explicitly
> covers "tools for working with text, automating tasks, and managing
> information", which matches our feature set precisely.

### Why Developer Tools (Secondary)?

> The AI can be used as a programming companion — code generation, debugging
> help, technical Q&A. Developer Tools captures this use case without
> misleading users who don't code: it's a secondary classification only.

---

## 4. Age Rating

Open the **Age Rating** tab and answer the questions truthfully.

### Recommended answers for Synapse Chat

| Question                                            | Answer              |
|-----------------------------------------------------|---------------------|
| Cartoon Violence                                    | None                |
| Realistic Violence                                  | None                |
| Prolonged Graphic or Sadistic Realistic Violence    | None                |
| Profanity or Crude Humor                            | None                |
| Fear / Horror                                       | None                |
| Medical / Treatment Info                            | None                |
| Alcohol, Tobacco, or Drug Use                       | None                |
| Simulated Gambling                                  | None                |
| Sexual Content or Nudity                            | None                |
| Graphic Sexual Content                              | None                |
| Unrestricted Web Access                             | **Yes**             |
| Gambling with Real Currency                         | No                  |

### Result

Age Rating: **17+**

### Why 17+?

> Apple requires 17+ when the app offers **Unrestricted Web Access**.
> Synapse Chat allows the AI to fetch and return web content (URLs,
> summaries, retrieved text) which qualifies. There is no in-app browser
> chrome exposed, but the AI's responses can include web-sourced material.
> We choose the safe, transparent answer rather than risk rejection under
> Guideline 1.4 / 4.0.

> Note: We do NOT add the "Frequent/Intense Mature/Suggestive Content"
> descriptors — those don't apply.

---

## 5. Pricing & Availability

1. Open **Pricing and Availability**.
2. **Price**: Free.
3. **Availability**: all 175 App Store territories (default).
4. **Pre-order**: not enabled.
5. **Volume Purchase Program**: enable for Business & Education.

---

## 6. App Privacy (Privacy Nutrition Label)

Open **App Privacy** → **Get Started**:

### Data collection declaration

| Data Type                | Collected? | Used For                  | Linked to User? | Used for Tracking? |
|--------------------------|------------|---------------------------|-----------------|--------------------|
| Email Address            | Yes        | Account, Functionality    | Yes             | No                 |
| Name                     | No         | —                         | —               | —                  |
| Phone Number             | No         | —                         | —               | —                  |
| User Content — Chat      | Yes        | App Functionality         | Yes             | No                 |
| User Content — Photos    | No         | —                         | —               | —                  |
| Identifiers — Device ID  | Yes (Push Token) | App Functionality   | Yes             | No                 |
| Usage Data               | No         | —                         | —               | —                  |
| Diagnostics              | No         | —                         | —               | —                  |
| Location                 | No         | —                         | —               | —                  |
| Contacts                 | No         | —                         | —               | —                  |

- **Tracking**: No — we do not track across apps or websites.
- **Detail answers**: explain each yes/no in the free-text justification.

---

## 7. App Review Information

Open the **App Review Information** tab:

### Contact info

- **Name**: Michael Schäfer
- **Email**: synapse@schaefer.zone
- **Phone**: +49 (provide in ASC, not in repo)
- **Review notes**: see below.

### Demo account (REQUIRED)

> Apple reviewers cannot create their own account. Provide a demo login:

```
Email:    reviewer@synapse.schaefer.zone
Password: Review-Synapse-2025!
Server:   https://synapse.schaefer.zone (already configured in app)
```

> Rotate this password after each review cycle.

### Review notes (paste into the Notes field)

```
Thank you for reviewing Synapse Chat.

This is a client app for the Synapse AI server. To test:
1. Sign in with the demo account above.
2. You'll land in the chat list — open "Synapse Assistant".
3. Type "Hello" — the AI will respond.
4. To test file upload, tap the paperclip icon and pick any PDF.
5. To test push: leave the app, ask a colleague to send a message via
   the web client at https://synapse.schaefer.zone.
6. Settings → Appearance toggles Light/Dark.
7. Settings → Logout clears local data.

All conversations in this demo account are pre-seeded; please do not
delete them.

For questions: synapse@schaefer.zone
```

---

## 8. Submit for Review

1. Upload a build via Xcode or `xcrun altool`/`notarytool`.
2. Wait for **Build Activity** to show "Processed".
3. In the **iOS App** tab, select the build under "Build".
4. Fill in all required metadata (see `metadata.txt`).
5. Upload screenshots (see `screenshot-concept.md`).
6. Click **Add for Review**.
7. Confirm submission.

---

## 9. Asset Checklist

Before you click "Add for Review", make sure you have:

### Screenshots (REQUIRED)

| Device                  | Required Sizes                          | Count |
|-------------------------|-----------------------------------------|-------|
| iPhone 6.7"             | 1290 × 2796 px                          | 5–10  |
| iPhone 6.5"             | 1242 × 2688 px                          | 5–10  |
| iPad 12.9"              | 2048 × 2732 px                          | 5–10  |
| iPad 11"                | 1668 × 2388 px (optional, reused from 12.9") | 0–10 |
| Mac                     | 1280 × 800 px                           | 5–10  |
| Apple TV                | 1920 × 1080 px                          | 5–10  |

### App preview video (OPTIONAL but recommended)

- 15–30 seconds.
- H.264, MOV/MP4/M4V.
- Per platform: at least one iPhone + one iPad.

### App icon

- 1024 × 1024 px PNG/JPG (no alpha channel).
- Already included via `Assets.xcassets/AppIcon.appiconset`.

### Metadata text

See `documentation/aso/metadata.txt`:

- App name (30 chars)
- Subtitle (30 chars)
- Promotional text (170 chars)
- Description (4000 chars)
- Keywords (100 chars, comma-separated)
- What's New (4000 chars)
- Support URL: <https://synapse.schaefer.zone/support>
- Marketing URL: <https://synapse.schaefer.zone>
- Copyright: `© 2025 Schäfer Services`

> Note: `de.schaefer-services.Synapse-Chat` is the bundle ID registered in
> `project.pbxproj` and is required by App Store Connect — do NOT change
> it. The previously documented `zone.schaefer.synapse-chat` was a
> fictional placeholder that App Store Connect would reject as not
> matching the App ID.

### Legal URLs

- **Privacy Policy URL**: <https://synapse.schaefer.zone/privacy>
- **Apple TV Privacy Policy URL**: <https://synapse.schaefer.zone/privacy_appletv>
- **EULA**: link to standard Apple EULA or self-hosted at
  <https://synapse.schaefer.zone/terms>.

---

## 10. After Submission

- Average review time: 24–48 h for new apps, 6–24 h for updates.
- Watch for **Resolver Center** messages — they email
  synapse@schaefer.zone.
- If rejected, see `documentation/aso/troubleshooting-guide.md`.
- After approval, choose **Manual Release** for the first version to
  sanity-check the live listing, then switch to automatic for future
  versions.
