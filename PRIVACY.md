# YeeTrip Privacy Policy

**Last Updated:** December 8, 2026

YeeTrip is designed as an **offline-first** group trip budget and expense-splitting application. By default, your trips, travelers, expenses, itineraries, and places stay stored locally on your device in an on-device SQLite database and SharedPreferences.

---

## 1. Contacts (`READ_CONTACTS`)
- **When used:** Only when you explicitly tap the contact picker to add travelers to a trip.
- **How processed:** Names and phone numbers are read locally on your device so you can pre-fill traveler profiles without typing them manually.
- **Sharing:** YeeTrip never uploads your address book or contact list to external servers. Only the travelers you add to a synced trip are included in that trip's sync payload.

## 2. Camera & Photo Library (`CAMERA`)
- **When used:** Only when you choose to take or pick a photo to attach a bill/receipt image, set a trip cover photo, add a memory in the optional Photo Gallery (Labs), or scan a sync QR code.
- **How processed:** Captured or picked images for receipts and trip photos are stored inside app-local storage. Live QR scanning processes camera frames locally on-device and does not upload video frames.

## 3. Notifications (`POST_NOTIFICATIONS` / `RECEIVE_BOOT_COMPLETED`)
- **When used:** Only when you enable or trigger local trip reminders (trip start alerts, 80%/100% budget alerts, and settlement reminders).
- **How processed:** Notification schedules and alerts are computed and scheduled locally on your device. No push notification tracking identifiers or third-party ad SDKs are used.

## 4. Payment Notification Listener (`BIND_NOTIFICATION_LISTENER_SERVICE`) — *Opt-In under Labs*
- **Disabled by default:** This experimental feature is hidden by default unless you enable **Labs** in Settings and explicitly grant **Notification Access** in Android system settings.
- **How processed:** When enabled, YeeTrip inspects notifications from supported payment apps (such as Google Pay, PhonePe, or Paytm) **entirely on your device** to extract merchant name and amount into an optional quick-log suggestion banner.
- **No off-device transmission:** Raw notification contents are never transmitted to any YeeTrip server.

## 5. Gemini Receipt Scanning (`firebase_ai`)
- **Two scanning engines:**
  - **On-Device OCR (Default):** Extracts receipt text offline using Google ML Kit Text Recognition directly on your phone. Nothing leaves your device.
  - **Gemini Vision AI (Explicit opt-in per scan):** Only when you manually switch to **Gemini Vision AI** and select or capture a receipt image, that image is transmitted over HTTPS via **Firebase AI Logic** (protected with Firebase App Check) to Google's Gemini API solely to parse merchant name, date, total amount, currency, and line items.

## 6. Cloud Sync & Authentication (`firebase_auth` & Firebase Realtime Database)
- **Local-only by default:** Using YeeTrip without signing in keeps all data strictly on your device.
- **Authentication:** Optional sign-in (Email/Password, +91 Phone OTP, or Google Sign-In) uses **Firebase Authentication** to identify your account (`uid`, email or phone number, and display name/UPI ID stored in your local profile).
- **Cloud Sync:** When you explicitly create or join a synced trip with Cloud Sync configured, encrypted HTTPS requests sync that trip's room data (`yeetrip_rooms`) to **Firebase Realtime Database**, where access requires authentication.
- **Same-Wi-Fi Sync:** Optional peer-to-peer Wi-Fi/Hotspot sync runs a temporary local HTTP server on your local network protected by a per-session random URL secret and 2 MB body cap, auto-stopping after 30 minutes of inactivity.

## 7. Data Deletion
You can sign out, delete individual expenses or trips, remove attached receipt photos, or uninstall the app at any time to remove local data from your device.
