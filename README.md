# RoomieSplit

A modern, full-stack roommate & flatmate expense management platform built with **Flutter** (Android, Web, Desktop), **FastAPI**, **SQLAlchemy 2.x**, **Alembic**, and **PostgreSQL (Neon)**.

Manage shared groceries, bills, rent, unequal/custom splits, UPI settlements with QR codes & verification, offline expense queueing, multilingual AI expense chat, receipt OCR scanning, and automatic in-app GitHub Releases updates.

---

## Key Features

### Financial & Room Management
- **Multi-Room Support:** Create rooms/flats with unique shareable room codes, customizable settings, role-based access, join requests, and ownership controls.
- **Precision Accounting:** Backend uses Python `Decimal` + PostgreSQL `NUMERIC(12, 2)` with deterministic remainder distribution so `SUM(member net balances) == 0` at all times.
- **Flexible Splitting:** Equal splits, custom roommate subsets, exact amounts, percentages, weights, multi-payer support, recurring expenses, split templates, edit history, and expense disputes.
- **Full Record Copy & CSV Export:** Copy filtered summaries, single expenses, or CSV exports with complete **Paid by** and **Split among (per-member `₹` shares)** details.
- **Debt Simplification & Verified Settlements:** Computes minimal *"Who owes whom"* settlement paths, generates UPI QR payment links (`upi://pay`), and enforces a `PENDING -> APPROVED | DENIED | CANCELLED` receiver-verification state machine.
- **Budgets & Analytics:** Room & category budgets, spending trends, monthly comparisons, and CSV/PDF exports.

### AI, OCR & Mobile Experience
- **Multilingual AI Expense Assistant:** Natural-language English/Hinglish finance Q&A, spending diagnostics, anomaly/duplicate detection, budget alerts, and confirmation-gated expense/settlement drafts.
- **Receipt Intelligence & Android Share Sheet:** Scan bills, PDFs, or UPI screenshots with on-device ML Kit / PDF text extraction and backend Vision AI fallback—even directly from GPay/PhonePe/Paytm via Android Share Sheet.
- **Offline Queue & Auto-Sync:** Record expenses offline with cached room/member state; sync automatically when connectivity returns.
- **Notification Center & Working Pile:** In-app alerts for room invitations, pending/denied settlements, bill reminders, and roommate attendance/OT tracking.
- **In-App GitHub Releases Auto-Updater:** Checks GitHub Releases (`dheerajparat/roomie_split`) automatically at startup and manually via **Settings -> App Updates**, downloads the release APK inside the app with live progress, and launches the Android package installer seamlessly.

### Security Architecture
- **Authentication & Sessions:** Argon2id password hashing (with transparent legacy bcrypt upgrade), strong password enforcement, short-lived JWT access tokens (`type="access"`, `ver`, `jti`), HMAC-SHA256 hashed rotating refresh tokens with reuse-family revocation, automatic token refresh, and clean session logout/redirect.
- **Authorization & API Hardening:** Room-scoped IDOR protections, role-based admin access, sliding-window rate limiting, brute-force lockouts, bounded streaming upload checks with magic-byte MIME verification, strict CORS, and security headers.

---

## Project Structure

```text
roomie_split/
├── backend/                          # FastAPI + SQLAlchemy 2.x + Alembic backend
│   ├── app/
│   │   ├── core/                     # Config, Argon2id/JWT security, logging, exceptions, middleware
│   │   ├── db/                       # Session pooling, Base, Alembic migrations & startup runner
│   │   ├── modules/                  # Hybrid modular domains (router, service, repository, schemas, models)
│   │   │   ├── ai/                   # AI assistant tools & chat endpoints
│   │   │   ├── analytics/            # Spending reports, CSV & PDF exports
│   │   │   ├── audit/                # Append-only financial & admin audit logs
│   │   │   ├── auth/                 # Login, register, refresh rotation, logout, verification, admin reset
│   │   │   ├── balances/             # Decimal balance engine & debt simplification
│   │   │   ├── budgets/              # Room, member & category budgets + history
│   │   │   ├── expenses/             # Multi-payer/split/recurring/dispute expenses
│   │   │   ├── notifications/        # Alerts, preferences & device tokens
│   │   │   ├── receipts/             # Streaming upload & receipt OCR analysis
│   │   │   ├── rooms/                # Rooms, memberships, invites, join requests & roles
│   │   │   ├── settlements/          # Concurrency-safe settlement state machine
│   │   │   └── users/                # Profiles, room-scoped UPI lookup & account lifecycle
│   │   ├── shared/                   # Centralized RBAC permissions, Decimal helpers, validators, pagination
│   │   └── main.py                   # App entrypoint (/api & /api/v1 prefixes, /health, /health/ready)
│   ├── docs/                         # Architecture, API, Security, Schema, Audit & Deployment docs
│   └── tests/                        # Unit, integration, security & concurrency pytest suites
├── frontend/                         # Flutter client (GetX, Material 3, Android/Web/Desktop)
│   ├── android/                      # Android manifest, FileProvider updater & Share Sheet receiver
│   ├── lib/
│   │   ├── controllers/              # Auth, Room, Expense, Apps, Insights, Settings, WorkingPile
│   │   ├── core/                     # Dio ApiClient (auto refresh & 401 handling), AppConstants
│   │   ├── models/                   # User, Room, Expense, Balance, Filter models
│   │   ├── screens/                  # Auth, Home, RoomDetail, AddExpense, Settings, Apps, Scanner
│   │   ├── services/                 # AppUpdateService, LocalAiAssistant, ReceiptAnalyzer, OfflineSync, Share
│   │   ├── utils/                    # ExpenseExportFormatter, UpiHelper
│   │   └── widgets/                  # AppUpdateDialog, SmartShareExpenseDialog, FilterSheet, Nav
│   └── test/                         # Unit & widget test suites
└── scripts/                          # Local startup scripts (Postgres, FastAPI, Flutter)
```

---

## Quick Start

### 1. Environment Setup

```bash
cp backend/.env.example backend/.env
# Set a strong JWT secret (at least 32 hex bytes):
openssl rand -hex 32
```

### 2. Run Backend (FastAPI + PostgreSQL)

```bash
cd backend
python3 -m venv venv
./venv/bin/pip install -r requirements.txt
./venv/bin/python3 -m alembic upgrade head
./venv/bin/uvicorn app.main:app --reload --host 0.0.0.0 --port 8000
```

- API docs (development): `http://localhost:8000/docs`
- Health checks: `http://localhost:8000/health` and `http://localhost:8000/health/ready`
- Versioned & legacy mobile prefixes: `/api` and `/api/v1`

### 3. Run Frontend (Flutter)

```bash
cd frontend
flutter pub get
flutter run
```

To point the Flutter client at a custom local or staging backend:

```bash
flutter run --dart-define=API_BASE_URL=http://10.0.2.2:8000/api
```

---

## Releasing App Updates (In-App Auto-Update Workflow)

Installed Android builds check `https://api.github.com/repos/dheerajparat/roomie_split/releases/latest` automatically on launch (and via **Settings -> App Updates**).

To ship a new update directly to users' phones:

1. Bump `version` in `frontend/pubspec.yaml` (e.g., `1.0.4+5`) and update `AppConstants.appVersion` / `appBuildNumber` in `frontend/lib/core/constants.dart` (and the About card version label in `frontend/lib/screens/settings/settings_screen.dart`).
2. Build the release APK:
   ```bash
   cd frontend
   flutter build apk --release
   ```
3. Push your commit to `main` and publish a GitHub Release tagged `v1.0.4` with `build/app/outputs/flutter-apk/app-release.apk` attached as a release asset.
4. Existing users will immediately receive the **Update Available** prompt inside the app to download and install the APK directly.

---

## Testing & Verification

### Backend (`pytest` + `alembic`)

```bash
cd backend
./venv/bin/python3 -m pytest -v
```

### Frontend (`flutter analyze` & `flutter test`)

```bash
cd frontend
flutter analyze --no-fatal-infos
flutter test
```

---

## Documentation

Detailed backend engineering & deployment documentation is available in [`backend/docs/`](backend/docs/):
- [`AUDIT_REPORT.md`](backend/docs/AUDIT_REPORT.md)
- [`ARCHITECTURE.md`](backend/docs/ARCHITECTURE.md)
- [`API.md`](backend/docs/API.md)
- [`SECURITY.md`](backend/docs/SECURITY.md)
- [`DATABASE_SCHEMA.md`](backend/docs/DATABASE_SCHEMA.md)
- [`DATABASE_MIGRATIONS.md`](backend/docs/DATABASE_MIGRATIONS.md)
- [`DEPLOYMENT.md`](backend/docs/DEPLOYMENT.md)
- [`ENVIRONMENT.md`](backend/docs/ENVIRONMENT.md)

---

## Author

Built by **Dheeraj Parat** (`@dheerajparat`).
