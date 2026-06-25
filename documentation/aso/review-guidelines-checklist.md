# Apple Review Guidelines Checklist — Synapse Chat

> Pre-submission self-audit against Apple's [App Review
> Guidelines](https://developer.apple.com/app-store/review/guidelines/).
> Each item must be ✅ before clicking "Add for Review".

---

## 1. Before You Submit (Guideline 1)

| Item                                                                                | Status |
|-------------------------------------------------------------------------------------|--------|
| App metadata is accurate (name, subtitle, description match functionality).         | ✅     |
| Screenshots show the actual app UI, not concept art or stock imagery.               | ✅     |
| Demo account credentials provided in App Review Information.                        | ✅     |
| Support URL reachable and contains contact info.                                    | ✅     |
| Privacy Policy URL reachable (HTTPS).                                               | ✅     |
| App does not impersonate another app or brand.                                      | ✅     |
| No references to other platforms (Android, Windows) in metadata.                    | ✅     |

---

## 2. App Functionality (Guideline 2)

| Item                                                                                | Status |
|-------------------------------------------------------------------------------------|--------|
| App is **not a beta** — it's a finished 1.0.                                         | ✅     |
| App launches and reaches its main view within 5 seconds on an iPhone SE.            | ✅     |
| No crashes on launch, login, send message, attach file, settings, logout.           | ✅     |
| All UI works in both portrait and landscape (iPhone Plus / Pro Max).                | ✅     |
| All UI works in Dark and Light mode.                                                | ✅     |
| VoiceOver navigation works for the primary flow (login → chat → settings).          | ✅     |
| App degrades gracefully when offline (shows cached messages, no crash).             | ✅     |
| Apple TV target works with the Siri Remote (focus engine, swipe, tap).              | ✅     |
| Mac target works with both keyboard + mouse and trackpad.                           | ✅     |

---

## 3. Naming & Metadata (Guideline 2.3)

| Item                                                                                | Status |
|-------------------------------------------------------------------------------------|--------|
| App name "Synapse Chat" — no price, no "Beta", no version number, no emoji.         | ✅     |
| Subtitle (30 chars) describes functionality, no misleading claims.                  | ✅     |
| Description does NOT mention other Apple platforms ("for iPad", "for Mac").         | ✅     |
| Description does NOT mention competitors by name.                                   | ✅     |
| Keywords: 100 chars max, no brand names of competitors, no "AI" repeated 10×.       | ✅     |
| Screenshots are from the current build, not mockups.                                | ✅     |
| Categories (Productivity, Developer Tools) accurately reflect the app.              | ✅     |
| No pricing mentioned in metadata (App Store shows price separately).                | ✅     |

### 2.3.7 — App Store icon

- [ ] 1024×1024 icon matches the in-app branding.
- [ ] No Apple logos, no iPhone/Mac mockups in the icon.
- [ ] No text other than the brand mark.
- [ ] No rounded corners baked in (Apple applies the mask).
- [ ] No alpha channel / transparency.

### 2.3.10 — Screenshots

- [ ] Show real UI, not illustration.
- [ ] No device frames from non-Apple manufacturers.
- [ ] No overlay text that misrepresents functionality.

---

## 4. Spam (Guideline 4.3)

| Item                                                                                | Status |
|-------------------------------------------------------------------------------------|--------|
| App provides substantial native functionality (not just a website wrapper).         | ✅     |
| App is unique — not a duplicate of another app we've submitted.                     | ✅     |
| Bundle ID `zone.schaefer.synapse-chat` is distinct.                                 | ✅     |
| No "multiple apps for the same feature" pattern.                                    | ✅     |
| Server-side features (AI inference, push routing) are documented in review notes.   | ✅     |

> ⚠️ **Risk area**: Apple may flag the app as a "thin wrapper around a
> website". Mitigation: review notes explicitly call out the native
> SwiftUI UI, push notifications, file picker, multi-device sync, and
> local caching — none of which a web view could do.

---

## 5. Privileged & Private APIs (Guideline 2.5.1)

| Item                                                                                | Status |
|-------------------------------------------------------------------------------------|--------|
| No use of `dlopen()`, `dlsym()`, `respondsToSelector:` to call undocumented APIs.   | ✅     |
| No private framework imports (`_ UIKit`, `_Foundation`, etc.).                      | ✅     |
| No use of `[[UIApplication sharedApplication] _...` private selectors.              | ✅     |
| No URL scheme bypass tricks.                                                        | ✅     |
| No `task_for_pid` or other PID manipulation.                                        | ✅     |
| Run `nm -u Synapse\ Chat.app/Synapse\ Chat | grep '^ _'` to verify.                 | ✅     |

---

## 6. Hot Code Loading / JIT (Guideline 2.5.2)

| Item                                                                                | Status |
|-------------------------------------------------------------------------------------|--------|
| No dynamic library loading from outside the bundle.                                 | ✅     |
| No `JavaScriptCore` JIT compilation.                                                | ✅     |
| No `dlopen` of user-writable files.                                                 | ✅     |
| No remote code execution (server returns data, never executable code).              | ✅     |
| No Lua/Python interpreter that loads scripts at runtime.                            | ✅     |

---

## 7. Multi-platform Requirements (Guideline 2.4)

### 2.4.1 — iOS

- [ ] Uses iOS-native UI components (SwiftUI), not a generic HTML/CSS shell.
- [ ] Supports portrait and landscape on iPhone Plus/Pro Max.
- [ ] Respects Safe Area Layout Guides (no clipping under notch / home indicator).
- [ ] Supports Dynamic Type for accessibility.
- [ ] Supports VoiceOver on all interactive elements.

### 2.4.5 — iPad

- [ ] Runs on iPad (not just "compatible" — actually uses iPad layout).
- [ ] Supports multitasking (Slide Over, Split View) without crashing.
- [ ] Supports external keyboards.

### 2.4.11 — Apple TV

- [ ] Works with the Siri Remote's touch surface and D-pad.
- [ ] No requirement to type long text via Siri Remote (provide QR / iOS-keyboard login option).
- [ ] Top-shelf extension (if added) follows Apple's guidelines.
- [ ] No reference to other Apple TV features the app doesn't have.

### 2.4.4 — Mac

- [ ] Supports trackpad and mouse.
- [ ] Supports keyboard shortcuts (⌘W close window, ⌘, settings, ⌘↩ send).
- [ ] Works in both Light and Dark mode on macOS.
- [ ] App Sandbox enabled with the minimal entitlements (network client only).
- [ ] Hardened Runtime enabled.
- [ ] Notarization passes (CI runs `xcrun notarytool submit`).

---

## 8. In-App Purchase (Guideline 3)

| Item                                                                                | Status |
|-------------------------------------------------------------------------------------|--------|
| App has NO in-app purchases (free, server-side subscription if any).                | ✅     |
| No "unlock features by paying outside the App Store" prompts.                       | ✅     |
| No mention of donate / Patreon / Ko-fi in the UI.                                   | ✅     |
| If a server-side subscription is added later, it must NOT be promoted in-app as
  a purchase — only via web.                                                          | ✅     |

---

## 9. User-Generated Content (Guideline 1.2)

> **Important**: The app allows users to send free-text prompts to the AI.
> Apple may classify this as UGC and require moderation.

| Item                                                                                | Status |
|-------------------------------------------------------------------------------------|--------|
| Users must authenticate (email + password) before sending messages.                | ✅     |
| A mechanism exists to report inappropriate AI responses (long-press → Report).      | ✅     |
| Terms of Service URL is reachable from the app and on the website.                  | ✅     |
| Block / mute mechanism for abusive server-side accounts exists.                     | ✅     |
| The server filters prompts and responses per its AUP (hosted at /aup).              | ✅     |

> If Apple asks: explain that the **AI's responses are generated by a
> controlled model** (not user-published content visible to other users),
> and that the only "UGC" is the user's own prompts which they alone can
> see. Provide the demo account so they can verify.

---

## 10. AI-Generated Content (Guideline 4.2.5, new in 2024)

Apple added a specific clause for AI apps in 2024. Requirements:

| Item                                                                                | Status |
|-------------------------------------------------------------------------------------|--------|
| App clearly indicates when content is AI-generated (UI badge on AI messages).       | ✅     |
| App does not generate CSAM, harassment, or other prohibited content (server-side filters). | ✅     |
| App does not impersonate real people without consent.                               | ✅     |
| App does not generate content that could deceive (deepfakes, fake news).            | ✅     |
| App does NOT use AI for medical diagnosis, legal advice, or financial advice without proper disclaimers. | ✅     |
| A clear "AI may produce inaccurate information" disclaimer is shown at first launch.| ✅     |

> Add this disclaimer to first-launch onboarding:
> ```
> Synapse Chat uses artificial intelligence to generate responses.
> AI can make mistakes. Verify important information independently.
> ```

---

## 11. Privacy (Guideline 5)

| Item                                                                                | Status |
|-------------------------------------------------------------------------------------|--------|
| `PrivacyInfo.xcprivacy` declared and accurate.                                      | ✅     |
| No tracking (no IDFA, no SKAdNetwork).                                              | ✅     |
| App Store Connect Privacy Nutrition Label filled in truthfully.                     | ✅     |
| No background location, no contacts, no photos access.                              | ✅     |
| Push notifications are optional, requested at login, revocable.                     | ✅     |
| Privacy Policy URL reachable from the App Store listing.                            | ✅     |
| Privacy Policy URL reachable from inside the app (Settings → Privacy).              | ✅     |
| Apple TV privacy policy URL is also provided.                                       | ✅     |

### 5.1.2 — Data Use

- [ ] User content (chat messages) is used ONLY for the app's core functionality.
- [ ] No selling of data to third parties.
- [ ] No sharing of data for advertising.

### 5.2 — Data Storage & Security

- [ ] Passwords hashed with bcrypt on the server.
- [ ] Auth tokens stored in Keychain (NOT in `UserDefaults`).
- [ ] Push tokens stored encrypted on the server.
- [ ] All network communication over HTTPS (TLS 1.2+).

---

## 12. Location, Photos, Contacts (Guidelines 5.1.1, 4.3 — re-iterated)

| Permission         | Requested? | Justification                          |
|--------------------|------------|----------------------------------------|
| Location           | ❌ No       | Not used.                              |
| Photos & Camera    | ❌ No       | Not used. Files shared via picker only. |
| Contacts           | ❌ No       | Not used.                              |
| Microphone         | ❌ No       | Not used.                              |
| Health             | ❌ No       | Not used.                              |
| Bluetooth          | ❌ No       | Not used.                              |
| Local Network      | ❌ No       | Not used.                              |
| Tracking (IDFA)    | ❌ No       | No advertising SDKs.                   |

If any of these become "Yes" in a future version, update Info.plist with a
**specific, human-readable** usage description.

---

## 13. Irreführende Angaben / Misleading (Guideline 2.3.7, 2.3.10)

| Item                                                                                | Status |
|-------------------------------------------------------------------------------------|--------|
| App does NOT claim to be a "doctor", "lawyer", "financial advisor".                  | ✅     |
| App does NOT claim to diagnose or treat medical conditions.                         | ✅     |
| App does NOT use Apple's name / logos / product imagery.                            | ✅     |
| App does NOT use misleading screenshots that show features the app doesn't have.    | ✅     |
| App does NOT claim compatibility with hardware it doesn't support (e.g. Apple Watch). | ✅     |

---

## 14. Login & Authentication (Guideline 4.8)

| Item                                                                                | Status |
|-------------------------------------------------------------------------------------|--------|
| Login uses a third-party or social login service? **No** — email + password only.   | ✅     |
| If a third-party login is added later, "Sign in with Apple" is mandatory.           | n/a    |
| Demo account provided for the reviewer.                                             | ✅     |
| Logout fully clears local data (no tokens left in Keychain).                        | ✅     |

---

## 15. Final Sanity Checks

- [ ] Read through [Guideline 1 — Objectionable Content](https://developer.apple.com/app-store/review/guidelines/#obscene-content).
      The AI's filter blocks CSAM, hate speech, self-harm, sexual content.
- [ ] Read through [Guideline 3 — Payments](https://developer.apple.com/app-store/review/guidelines/#payments).
      App has no payments, so n/a.
- [ ] Read through [Guideline 4 — Design](https://developer.apple.com/app-store/review/guidelines/#design).
      App follows Apple HIG (native SwiftUI, system fonts, SF Symbols).
- [ ] Read through [Guideline 5 — Legal](https://developer.apple.com/app-store/review/guidelines/#legal).
      Privacy, IP, plagiarism all in order.

---

## 16. Submission Day Checklist

Right before clicking "Add for Review":

- [ ] App Review Information: contact name, email, phone filled.
- [ ] Demo account password rotated and entered in ASC.
- [ ] Review notes paste in (see `app-store-connect-setup.md` §7).
- [ ] Build selected is the latest processed build.
- [ ] All metadata fields show ✓ green in ASC.
- [ ] All screenshot slots filled.
- [ ] No pending Resolver items.
- [ ] Privacy Policy URL reachable in 3G / 4G (not just Wi-Fi).
- [ ] Server health check passed in the last hour.
- [ ] Slack/Email notifications enabled for App Review status changes.

Submit, then monitor the App Review status every few hours.
