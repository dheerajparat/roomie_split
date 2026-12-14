# RoomieSplit Mobile App (Flutter)

The cross-platform Flutter client for **RoomieSplit** (`v1.0.3+4`), designed with Material 3, GetX state management, offline synchronization, on-device OCR/PDF parsing, UPI QR settlement flows, multilingual AI expense chat, and an in-app GitHub Releases self-updater.

---

## Highlights

- **Room & Expense Workflows:** Multi-room dashboard, room-code & user-search invitations, equal & custom roommate splits, advanced search/filter/sort sheet, and one-tap **Copy Summary / Copy Record / CSV Export** with full **Paid by** and **Split among (per-person `₹` shares)** details.
- **Verified UPI Settlements:** Generate dynamic `upi://pay` QR codes from roommate UPI IDs, record online/offline settlement modes, and approve/deny incoming payments directly from notifications or Balances.
- **Multilingual AI Chat & Receipt Intelligence:** Ask finance questions or draft expenses in English or Hinglish, scan bills/PDFs via camera/gallery/Android Share Sheet with ML Kit + Syncfusion PDF + backend Vision AI fallback.
- **Resilient Auth & Offline Sync:** Automatic JWT refresh + 401 session recovery, full session cleanup on logout with clean navigation back to `LoginScreen`, and automatic upload of queued offline expenses once connectivity resumes.
- **In-App GitHub Releases Updater:** Detects newer releases on `dheerajparat/roomie_split`, displays release notes & APK size, downloads the `.apk` with live progress, and triggers the Android package installer (`FileProvider` + `REQUEST_INSTALL_PACKAGES`).

---

## Running Locally

```bash
flutter pub get
flutter run
```

Override the backend URL if testing against a local server instead of production:

```bash
flutter run --dart-define=API_BASE_URL=http://10.0.2.2:8000/api
```

---

## Testing & Release Build

```bash
flutter analyze --no-fatal-infos
flutter test
flutter build apk --release
```

Output APK path: `build/app/outputs/flutter-apk/app-release.apk`.
