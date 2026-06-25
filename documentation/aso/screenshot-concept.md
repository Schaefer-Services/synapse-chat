# Screenshot Concepts — Synapse Chat

> Five screenshot concepts for the App Store listing, designed to communicate
> the app's core value in under 3 seconds of scrolling.

Apple requires screenshots for **iPhone 6.7" (1290×2796)**, **iPhone 6.5"
(1242×2688)**, **iPad 12.9" (2048×2732)**, **Mac (1280×800)**, and **Apple
TV (1920×1080)**. The five concepts below should be produced for each device
family in dark mode (the app's signature look).

---

## Device Frame Convention

- **iPhone / iPad**: phone/tablet bezel mockup with the screenshot inside.
- **Mac**: MacBook window chrome.
- **Apple TV**: 16:9 with subtle TV bezel + the screenshot filling 70% of
  the canvas (room for the headline above).

---

## Concept 1 — "Chat with your AI"

**Goal**: Instantly convey "this is an AI chat app".

| Element       | Value                                                       |
|---------------|-------------------------------------------------------------|
| Background    | Solid `#0a0c10` with subtle radial glow at top              |
| Headline      | "Chat with your AI"                                          |
| Subheadline   | "Real-time answers, streaming token by token."               |
| Headline pos  | Top 18% of canvas                                            |
| Phone mockup  | Centered, scaled to 72% of canvas height                     |
| Phone screen  | Chat view with one user bubble ("Draft a reply to this email.") and one AI bubble ("Sure — here's a polished draft:") followed by a short Markdown code block. |
| Status bar    | 9:41, Wi-Fi, 100% battery                                    |
| Decorative    | Small "🧠 online" badge in chat header                       |

### Overlay text (above the device)
- Top: **"Chat with your AI"** — bold, 64pt, white.
- Below: **"Real-time answers, streaming token by token."** — 28pt, `#8a93a8`.

---

## Concept 2 — "Never miss a reply"

**Goal**: Showcase push notifications + lock-screen quick reply.

| Element       | Value                                                       |
|---------------|-------------------------------------------------------------|
| Background    | `#0a0c10` with subtle blurred chat view behind lock screen  |
| Headline      | "Never miss a reply"                                         |
| Subheadline   | "Push notifications with inline reply."                      |
| Phone mockup  | Centered, lock-screen visible                                |
| Notification  | iOS notification banner with app icon, title "Synapse AI", subtitle "online", body "Your code is ready — see the refactor below 👇", action buttons: "Reply" + "Open". |
| Time          | 9:41 AM                                                      |
| Decorative    | Soft glow around the notification card                       |

### Overlay text (above the device)
- Top: **"Never miss a reply"** — bold, 64pt, white.
- Below: **"Push notifications with inline reply."** — 28pt, `#8a93a8`.

---

## Concept 3 — "Send files. Get answers."

**Goal**: Highlight file attachments and in-context AI.

| Element       | Value                                                       |
|---------------|-------------------------------------------------------------|
| Background    | `#0a0c10`                                                   |
| Headline      | "Send files. Get answers."                                   |
| Subheadline   | "PDFs, images, docs — your AI reads them in context."        |
| Phone mockup  | Centered, chat view                                         |
| Phone screen  | User bubble showing 📎 `quarterly-report.pdf` thumbnail, then AI bubble with a 3-bullet summary ("Revenue +12% QoQ", "New markets: DE, FR", "Churn down 3 pts"). |
| Decorative    | Floating "PDF" file icon partially behind the phone          |

### Overlay text (above the device)
- Top: **"Send files. Get answers."** — bold, 64pt, white.
- Below: **"PDFs, images, docs — your AI reads them in context."** — 28pt, `#8a93a8`.

---

## Concept 4 — "Reply with context"

**Goal**: Show the reply/quote feature.

| Element       | Value                                                       |
|---------------|-------------------------------------------------------------|
| Background    | `#0a0c10`                                                   |
| Headline      | "Reply with context"                                         |
| Subheadline   | "Quote any message and keep threads organized."              |
| Phone mockup  | Centered, chat view                                         |
| Phone screen  | Quote banner at top of input area showing an earlier AI message ("I recommend using a Semaphore..."). Input field below with user typing "Actually, prefer async/await — can you rewrite?". Send button highlighted. |
| Decorative    | Subtle animated arrow indicating "reply → quote"             |

### Overlay text (above the device)
- Top: **"Reply with context"** — bold, 64pt, white.
- Below: **"Quote any message and keep threads organized."** — 28pt, `#8a93a8`.

---

## Concept 5 — "All your devices. One chat."

**Goal**: Multi-device sync message — show iPhone, iPad, Mac, Apple TV
together.

| Element       | Value                                                       |
|---------------|-------------------------------------------------------------|
| Background    | `#0a0c10` with a wider 16:9 feel                             |
| Headline      | "All your devices. One chat."                                |
| Subheadline   | "iPhone · iPad · Mac · Apple TV — synced in real time."     |
| Composition   | Staggered trio: MacBook behind, iPad in front-left, iPhone in front-right, Apple TV screen visible in upper-right corner. |
| Each screen   | Same conversation visible on all four devices, slightly different scroll positions to suggest "live". |
| Decorative    | Thin connection lines between devices with a small "↻" pulse animation |

### Overlay text (above the device)
- Top: **"All your devices. One chat."** — bold, 64pt, white.
- Below: **"iPhone · iPad · Mac · Apple TV — synced in real time."** — 28pt, `#8a93a8`.

---

## Color & Typography Spec

| Token              | Value                                          |
|--------------------|------------------------------------------------|
| Background         | `#0a0c10`                                       |
| Background accent  | radial gradient `rgba(79, 140, 255, 0.15)`      |
| Headline color     | `#ffffff`                                       |
| Subheadline color  | `#8a93a8`                                       |
| Accent color       | `#4f8cff` (used for highlights, links)         |
| Headline font      | SF Pro Display, Bold, 64pt (iPhone), 96pt (iPad/Mac), 72pt (Apple TV) |
| Subheadline font   | SF Pro Display, Regular, 28pt (iPhone), 36pt (iPad/Mac), 32pt (Apple TV) |
| Phone bezel        | Black, rounded 56px corners                     |
| Phone shadow       | `0 30px 80px rgba(0,0,0,0.45)`                  |

## Layout Pattern (consistent across all 5)

```
┌─────────────────────────────────────┐
│  [HEADLINE — top 18%]               │
│  [Subheadline]                       │
│                                      │
│       ┌──────────────┐               │
│       │              │               │
│       │   PHONE      │               │
│       │   SCREEN     │               │
│       │              │               │
│       │              │               │
│       └──────────────┘               │
│                                      │
│  [Optional small footer text]        │
└─────────────────────────────────────┘
```

---

## Localization Note

For non-English storefronts, translate the **headline** and **subheadline**
using the same translations from `Localizable.strings`. The phone screen
contents should also be localized for the top 5 markets (en, de, zh, ja, es);
for smaller markets, the English screenshots are acceptable per Apple's policy.

---

## Production Checklist

- [ ] Capture raw screenshots via `screenshot-automation.sh`.
- [ ] Apply overlay text in Figma (template: `aso-overlay.fig`).
- [ ] Export at the correct pixel dimensions (no scaling).
- [ ] Verify file size < 5 MB per screenshot (Apple limit).
- [ ] Upload via App Store Connect → Screenshots section.
- [ ] Confirm preview looks correct in the ASC web UI.
