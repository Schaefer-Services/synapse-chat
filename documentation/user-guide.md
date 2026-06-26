# Synapse Chat — User Guide

> Complete guide for users of Synapse Chat on iPhone, iPad, Mac, and Apple TV.

**App version**: 1.0.0
**Last updated**: 2025-06-25

---

## Table of Contents

1. [Installation](#1-installation)
2. [Login](#2-login)
3. [Using the chat](#3-using-the-chat)
4. [Sending files](#4-sending-files)
5. [Reply / quote](#5-reply--quote)
6. [Settings](#6-settings)
7. [Push notifications](#7-push-notifications)
8. [Multi-device](#8-multi-device)
9. [Languages](#9-languages)
10. [Dark mode](#10-dark-mode)
11. [FAQ](#11-faq)
12. [Troubleshooting](#12-troubleshooting)

---

## 1. Installation

### iPhone / iPad

1. Open the **App Store** on your device.
2. Search for **"Synapse Chat"**.
3. Tap **Get** and confirm with Face ID / Touch ID.
4. Open the app from your home screen.

Direct link: <https://apps.apple.com/app/synapse-chat/id6742753394>

### Mac

Two options:

- **App Store** (recommended): same link as above; the universal app
  installs the macOS variant automatically.
- **Direct download**: not available — we ship exclusively via the App Store
  for security and automatic updates.

### Apple TV

1. Open the **App Store** on your Apple TV.
2. Search for **"Synapse Chat"**.
3. Select **Get** to install.

> Apple TV requires tvOS 17.0 or newer.

### System requirements

| Platform | Minimum |
|----------|---------|
| iOS / iPadOS | 15.0 |
| macOS | 15.0 (Sequoia) |
| tvOS | 17.0 |

---

## 2. Login

1. Launch Synapse Chat.
2. On the welcome screen, tap **Sign In**.
3. Enter the **email** and **password** of your Synapse account.
   > No account yet? Create one at <https://synapse.schaefer.zone>.
4. Tap **Sign In**. You'll see a short "Verifying..." indicator.
5. After successful login, you'll land directly in your chat list.

### Forgot password?

The app itself doesn't manage passwords. Reset it via the web:

1. Go to <https://synapse.schaefer.zone>.
2. Click **Forgot password?**.
3. Enter your email and follow the link in the email you receive.

### Logout

Settings (gear icon) → **Logout**. The local cache is cleared and you're
returned to the login screen.

---

## 3. Using the chat

### Send a message

1. Open a conversation from the chat list.
2. Tap the text field at the bottom.
3. Type your message.
4. Tap the **Send** button (or press Return on a hardware keyboard).

The AI's response streams in token-by-token. You can keep typing your next
message while it's still generating.

### Online status

At the top of each chat you'll see the AI's status:

- **online** — currently available
- **offline** — not connected, with a "Last seen" timestamp

### Message history

- Scroll up to load older messages automatically.
- Long-press any message for the context menu (Reply, Copy, Delete locally).

### Markdown rendering

The AI's responses render full Markdown: headings, lists, code blocks with
syntax highlighting, links, tables, and inline images.

### Copy

Long-press a message → **Copy** to copy its plain-text content to the
clipboard.

---

## 4. Sending files

You can attach a file to any message — PDFs, images, plain text, and common
document formats up to 10 MB each.

1. Open a chat.
2. Tap the **paperclip icon** to the left of the input field.
3. Pick a file from the iOS document picker.
4. The file appears as a thumbnail above the input field.
5. Optionally type a message to accompany it.
6. Tap **Send**.

The AI will read the file and respond in context. For PDFs and documents,
the server extracts text automatically; for images, it passes them through
vision-capable models.

> ⚠️ Files larger than 10 MB are rejected by the server. Split them or
> compress before sending. The app checks the size locally before uploading,
> so you get an instant error without wasting data.

---

## 5. Reply / quote

Use replies to keep multi-step conversations organised.

1. **Swipe right** on any message (or long-press → **Reply**).
2. The original message appears as a quote banner above the input field.
3. Type your reply.
4. Tap **Send**.
5. To cancel the reply without sending, tap the **Cancel** button on the
   quote banner.

The AI sees your reply as a continuation of the quoted thread.

---

## 6. Settings

Open settings via the **gear icon** in the top-right of the chat list.

| Setting                | Description                                                   |
|------------------------|---------------------------------------------------------------|
| **Account**            | Shows your email and account ID. Logout from here.            |
| **Appearance**         | Automatic / Light / Dark.                                     |
| **Language**           | Override the system language with one of 20 supported.        |
| **Push Notifications** | Toggle push for new AI replies on this device.                |
| **Version**            | Current app build (visible at the bottom of settings).        |

---

## 7. Push notifications

### Enable

1. The first time you sign in, the app asks for permission to send
   notifications. Tap **Allow**.
2. If you previously denied, go to **iOS Settings → Synapse Chat →
   Notifications** and enable **Allow Notifications**.

### Behaviour

- A push is sent the moment the AI replies to your last message **and** the
  app is in the background or closed.
- You see the AI's reply preview + the conversation name.
- Tap the notification to open the conversation.
- Long-press (3D Touch) to quick-reply directly from the notification.

### Disable per device

Settings → **Push Notifications** → toggle off. This only affects the
current device; other devices logged into the same account keep their own
setting.

---

## 8. Multi-device

Synapse Chat is designed to be used across multiple devices at once.

1. Install the app on each device (iPhone, iPad, Mac, Apple TV).
2. Sign in with the **same email and password**.
3. Your conversations, history, and contacts sync automatically.

### Real-time sync

When you send a message on one device, it appears on all others within a
few seconds via automatic 3-second polling. The app checks for new messages
in the background and updates the conversation list whenever new content
arrives from the server.

### Per-device push

Each device registers its own APNs token. If you disable push on your
iPhone but keep it enabled on your iPad, only the iPad will be alerted.

### Sign out everywhere

If a device is lost or stolen:

1. Sign in on another device.
2. Open the web app at <https://synapse.schaefer.zone>.
3. **Settings → Sessions → Revoke** the affected device's session.

---

## 9. Languages

Synapse Chat ships with **20 languages** out of the box:

English, Deutsch, 简体中文, हिन्दी, Español, Français, العربية, Português,
Русский, 日本語, Italiano, 한국어, Nederlands, Polski, Türkçe, Svenska,
Tiếng Việt, ไทย, Bahasa Indonesia, Українська.

### Change the language

- **Default**: the app follows your device's system language.
- **Override**: Settings → **Language** → pick from the list. The app
  reloads immediately.

On iOS 15+ you can also force a per-app language under
**iOS Settings → Synapse Chat → Language**.

---

## 10. Dark mode

Synapse Chat fully supports both light and dark appearances.

- **Automatic** (default): follows your iOS / macOS system setting, including
  sunset/sunrise scheduling.
- **Light**: forces light appearance regardless of system.
- **Dark**: forces dark appearance regardless of system.

Change under Settings → **Appearance**.

### Tips

- The Apple TV version defaults to **Dark** for better readability on TV
  displays; you can switch to Automatic in Settings.
- The appearance preference is per-device, not synced.

---

## 11. FAQ

**Q: Can I use Synapse Chat without an internet connection?**
A: No. The AI runs on the Synapse server, so an active connection is required.
Previously loaded messages remain visible offline, but you can't send new ones.

**Q: Are my messages stored on my device?**
A: Yes — a cached copy is kept in the app's sandbox for offline reading and
fast scrolling. The cache is cleared on logout. The authoritative copy lives
on your Synapse server.

**Q: How many devices can I use simultaneously?**
A: There's no hard limit, but each device must sign in independently with
the same credentials.

**Q: Does the app work with a custom Synapse server?**
A: Yes — if you self-host Synapse, you can point the app to your own URL.
Edit `Config.swift` before building from source, or contact us for the
upcoming "Bring Your Own Server" feature in the App Store build.

**Q: Does the app support voice input?**
A: Voice dictation uses the system keyboard's dictation feature on iOS and
macOS. On Apple TV, you can use the Siri Remote's voice button.

**Q: Is there a web version?**
A: Yes — <https://synapse.schaefer.zone> has the full web client.

**Q: How do I delete my account?**
A: Sign in on the web, go to Settings → Account → Delete Account. This
removes all your data from the server. The iOS app cannot initiate this.

---

## 12. Troubleshooting

### I can't log in

- Double-check email and password.
- Reset your password via <https://synapse.schaefer.zone> if needed.
- Make sure you have an active internet connection.
- If you see "Invalid email or password" but you're sure they're correct,
  the server may be unreachable — check <https://synapse.schaefer.zone>
  in a browser.

### Push notifications don't arrive

1. **iOS Settings → Synapse Chat → Notifications** → enable Allow Notifications.
2. In-app **Settings → Push Notifications** → ensure the toggle is on.
3. Make sure the device isn't in **Focus / Do Not Disturb** mode.
4. Restart the device if you just enabled notifications — APNs can take a
   few minutes to register.
5. Check that Background App Refresh isn't disabled for the app.

### Messages don't sync between devices

- Ensure both devices are signed into the **same account** (same email).
- Check the internet connection on each device.
- Pull down on the chat list to force a refresh.
- Sign out and back in on the lagging device.

### The app feels slow

- Open **Settings → Appearance** and ensure you're on **Automatic** or
  **Dark** (some lower-end devices render dark mode faster).
- Clear the local cache by signing out and back in.
- Free up storage on your device — the app needs ~50 MB free to function.

### File upload fails

- File must be under 10 MB.
- Supported types: PDF, PNG, JPG, GIF, TXT, MD, DOCX, XLSX, PPTX, CSV.
- Check your connection — uploads don't resume automatically.
- Try a different file to rule out a corrupt source.

### The AI doesn't respond

- Check the online status at the top of the chat. If "offline", the server
  is restarting or under maintenance.
- Wait 30 seconds and try again.
- If the issue persists, see <https://synapse.schaefer.zone/help> or email
  <synapse@schaefer.zone>.

### App crashes

- Update to the latest App Store version.
- Restart your device.
- Reinstall the app.
- If crashes persist, please send a crash log to <synapse@schaefer.zone> —
  include the app version (Settings → Version) and your iOS version.

### Still stuck?

- 📧 Email: <synapse@schaefer.zone> (typically replies within 24 h)
- 💬 Web support: <https://synapse.schaefer.zone/support>
- 🐛 Bug reports: <https://gitlab.com/schaefer-services/synapse-chat/-/issues>
