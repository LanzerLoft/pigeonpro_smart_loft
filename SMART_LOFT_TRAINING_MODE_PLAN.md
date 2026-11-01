# PigeonPro Smart Loft — Training Mode & Shared Architecture Master Plan

## 1. Executive Summary

This document outlines the end-to-end engineering plan for implementing **Training Mode** in **`pigeonpro_smart_loft`**, delivering feature parity with **`pigeonpro_frontend`** while unlocking direct integration with the **ESP8266 125kHz RFID Smart Loft Trap Door**.

### Key Architectural Pillars
1. **Shared Core Package (`pigeonpro_shared`)**: Monorepo package housing shared data models, Haversine distance and speed (MPM) calculation math, re-ranking logic, and API clients to ensure zero code duplication.
2. **Database Separation (`pigeonpro_training`)**: Multi-database architecture in `pigeonpro_backend` isolating high-frequency training toss telemetry from official club races, derbies, and financial sidebet databases.
3. **Offline-First with Gated Authentication**:
   - Sub-second local hardware trap auto-clocking via local Wi-Fi / LAN.
   - **Strict Security Gate**: Offline mode requires a previously verified, admin-approved account on the device (no anonymous access).
4. **Controlled Batch Sync**:
   - Zero background auto-sync during live bird clocking.
   - User-controlled **Force Sync ("Sync Now")** and configurable **Scheduled Daily Sync** (e.g., 7:00 PM).
5. **Loft Pro Subscription Engine**: Offline-cached expiration validation ensuring paying fanciers have uninterrupted access at the loft.
6. **Smart Loft-Only Registration with Admin Approval**:
   - Dedicated role (`smart_loft_user`) with scoped access (`appAccess: ["smart_loft"]`) preventing unauthorized access to PigeonPro ETS club racing features.
   - All new registrations default to `pending_approval` until vetted and approved by a System Admin.

---

## 2. High-Level System Architecture

```mermaid
flowchart TB
    subgraph HARDWARE["Loft IoT Hardware (Local LAN)"]
        ESP["ESP8266 Controller (192.168.x.x / relay.local)"]
        TRAP["125kHz RDM6300 RFID Trap Sensor"]
        RELAYS["4-Channel Relays / Trap Gates / Pumps"]
        TRAP --> ESP
        RELAYS <--> ESP
    end

    subgraph SMART_LOFT_APP["pigeonpro_smart_loft (Flutter Mobile)"]
        AUTH_GATE["Auth & Offline Session Gate"]
        LOCAL_DB[("Local Storage Cache (SharedPreferences / JSON)")]
        TRAP_SERVICE["RfidAutoClockService (Polls /api/status)"]
        UI_CLOCK["Live Training Clocking Hub"]
        SYNC_MGR["SyncManager (Force & Scheduled Sync)"]

        AUTH_GATE --> LOCAL_DB
        ESP -->|Local LAN /api/status| TRAP_SERVICE
        TRAP_SERVICE -->|Auto-Clock & Calc MPM| LOCAL_DB
        TRAP_SERVICE -->|Clear Tag /api/rfid/clear| ESP
        LOCAL_DB <--> UI_CLOCK
        LOCAL_DB <--> SYNC_MGR
    end

    subgraph SHARED_PKG["📦 pigeonpro_shared (Shared Flutter Package)"]
        MODELS["Data Models (TrainingSession, BirdEntry, Pigeon)"]
        CALCS["FlightCalculators (Haversine Distance, MPM Speed)"]
        RANKER["ReRankEngine (Fastest MPM = Rank #1)"]
        API_CLIENTS["TrainingApiClient, AuthClient, PigeonClient"]
        PRO_MGR["ProSubscriptionManager (Cached Expiry Check)"]
        
        MODELS --- CALCS --- RANKER --- API_CLIENTS --- PRO_MGR
    end

    subgraph MAIN_APP["pigeonpro_frontend (Main Club ETS App)"]
        CLUB_UI["Club Races, Derbies, Sidebets & Training History"]
    end

    subgraph BACKEND["pigeonpro_backend (Node.js / Express / TypeScript)"]
        API_ROUTER["API Router (/api/v1)"]
        AUTH_MW["Auth & Access Control Middleware"]
        TRAIN_CTRL["TrainingController (Batch Sync Endpoint)"]
        ADMIN_CTRL["AdminController (User Approval Workflow)"]

        API_ROUTER --> AUTH_MW
        AUTH_MW --> TRAIN_CTRL
        AUTH_MW --> ADMIN_CTRL
    end

    subgraph DATABASES["MongoDB Cluster (Isolated Databases)"]
        subgraph MAIN_DB["pigeonpro_main (Official Racing DB)"]
            COL_USERS[("users (Roles & Approval Status)")]
            COL_RACES[("events & entries")]
            COL_BETS[("sidebets & tournaments")]
        end

        subgraph TRAIN_DB["pigeonpro_training (Dedicated Training DB)"]
            COL_TRAIN[("trainingsessions (Tosses & Trap Telemetry)")]
            COL_TTL[("Optional 120-Day Rolling TTL Index")]
        end
    end

    SMART_LOFT_APP -.->|Imports| SHARED_PKG
    MAIN_APP -.->|Imports| SHARED_PKG

    SYNC_MGR ==>|"Batch Push /api/v1/training/sync"| API_ROUTER
    MAIN_APP ==>|"Sync & View Tosses"| API_ROUTER

    AUTH_MW --> COL_USERS
    ADMIN_CTRL --> COL_USERS
    TRAIN_CTRL --> COL_TRAIN
```

---

## 3. Account Lifecycle & Offline Security Gate

### Authentication & Offline Startup Flow

```mermaid
flowchart TD
    START(["Launch Smart Loft App"]) --> CHECK_CACHED{"Is there a cached account\non this device?"}

    %% Branch 1: Cached Account Exists
    CHECK_CACHED -->|YES| STATUS_CHECK{"Account Status in Cache?"}
    
    STATUS_CHECK -->|status: 'active'| NET_CHECK{"Is Internet Reachable?"}
    
    NET_CHECK -->|NO (Offline at Loft)| OFFLINE_OK["✅ ENTER OFFLINE MODE\n(Hardware controls & Training active\nfor verified user)"]
    NET_CHECK -->|YES (Online)| TOKEN_REFRESH["Silently verify token & status"] --> ONLINE_OK["✅ ENTER ONLINE MODE\n(Cloud features & sync enabled)"]

    STATUS_CHECK -->|status: 'pending_approval'| SHOW_PENDING["⏳ Show 'Account Awaiting Admin Approval'\n(Offline access blocked until approved)"]
    STATUS_CHECK -->|status: 'inactive'| SHOW_BANNED["❌ Account Deactivated\n(Access blocked)"]

    %% Branch 2: No Cached Account Exists (First Install / Logged Out)
    CHECK_CACHED -->|NO| FIRST_LAUNCH_NET{"Is Internet Available?"}
    
    FIRST_LAUNCH_NET -->|YES| SHOW_AUTH["Show Login / Sign-Up Form\n(Must register/log in with approved account)"]
    FIRST_LAUNCH_NET -->|NO| BLOCK_OFFLINE["🚫 ACCESS BLOCKED\n'Initial setup requires internet.\nPlease connect to verify your approved account.'"]
```

---

## 4. End-to-End Training & Hardware Trap Clocking Flow

```mermaid
sequenceDiagram
    autonumber
    actor Fancier as Fancier / Loft Owner
    participant App as pigeonpro_smart_loft
    participant Cache as Local Device Cache
    participant ESP as ESP8266 Trap Reader
    participant Shared as pigeonpro_shared
    participant Backend as pigeonpro_backend
    participant DB as pigeonpro_training DB

    Note over Fancier, App: Step 1: Toss Setup (100% Offline Capable)
    Fancier->>App: Create Toss (Release Location, Coordinates, Date/Time, Select Birds)
    App->>Cache: Save Session (status: 'in_flight', hasPendingChanges: true)

    Note over App, ESP: Step 2: Live Flight & IoT Trap Auto-Clocking (Local LAN)
    loop Every 1-2 Seconds via Local LAN
        App->>ESP: GET /api/status
        ESP-->>App: { rfid: { tagHex: "0012AB34", secondsAgo: 1 } }
        alt Tag Matches Unclocked Bird in Active Toss
            App->>Shared: FlightCalculators.calculateDistance(Release, LoftGPS)
            App->>Shared: FlightCalculators.calculateSpeedMpm(Distance, Duration)
            App->>Shared: ReRankEngine.reRankEntries()
            App->>Cache: Save Clocked Bird (Rank, Arrival Time, MPM Speed)
            App->>ESP: GET /api/rfid/clear (Acknowledge & reset hardware reader)
            App-->>Fancier: 🔔 Haptic vibration & Audio Chime: "Bird Clocked!"
        end
    end

    Note over Fancier, DB: Step 3: Controlled Cloud Synchronization
    alt Option A: User taps "Sync Now" (Force Sync) OR Option B: Scheduled Sync Time
        Fancier->>App: Tap "Sync to Cloud" (or Daily 7:00 PM Trigger)
        App->>Cache: Read all un-synced sessions
        App->>Backend: POST /api/v1/training/sync (Batch payload)
        Backend->>DB: Bulk Upsert into trainingsessions collection
        DB-->>Backend: OK
        Backend-->>App: { success: true, syncedCount: N, proStatus }
        App->>Cache: Set hasPendingChanges = false, update lastSyncTime
        App-->>Fancier: ✅ "All sessions synced with PigeonPro Cloud"
    end
```

---

## 5. Technical Specifications

### A. Shared Package: `pigeonpro_shared`
**Location:** `D:\DEVELOPMENT\PIGEON_PRO_APP\pigeonpro_shared`

#### 1. Data Models (`lib/models/`)
* **`TrainingSession`**:
  * `id`: String (UUIDv4)
  * `name`: String
  * `releaseLocationName`: String
  * `releaseLatitude`: double
  * `releaseLongitude`: double
  * `releaseTime`: DateTime
  * `status`: String (`'scheduled'`, `'in_flight'`, `'completed'`)
  * `entries`: List\<`TrainingBirdEntry`\>
  * `notes`: String?
* **`TrainingBirdEntry`**:
  * `pigeonId`: String
  * `pigeonBand`: String
  * `pigeonName`: String?
  * `nfcTagId`: String? (125kHz RFID / NFC ring hex & dec)
  * `color`: String?
  * `gender`: String?
  * `arrivalTime`: DateTime?
  * `distanceMeters`: double?
  * `speedMpm`: double?
  * `rank`: int?
  * `clockMethod`: String (`'hardware_rfid_trap'`, `'manual'`, `'phone_nfc'`)
* **`LoftProfile`**:
  * `loftName`: String
  * `latitude`: double
  * `longitude`: double

#### 2. Calculation Algorithms (`lib/utils/`)
* **`calculateHaversineDistance(lat1, lon1, lat2, lon2)`**:
  * Returns direct straight-line distance in meters between release coordinates and loft coordinates.
* **`calculateSpeedMpm(distanceMeters, releaseTime, arrivalTime)`**:
  * $$\text{Speed (MPM)} = \frac{\text{Distance in Meters}}{\text{Duration in Minutes}}$$
  * Formatted to 2 decimal places.
* **`reRankEntries(List<TrainingBirdEntry> entries)`**:
  * Sorts clocked entries by `speedMpm` descending (fastest is Rank #1).
  * Earlier arrival time breaks ties. Unclocked birds have `rank: null`.

#### 3. Pro Subscription Manager (`lib/services/pro_subscription_manager.dart`)
* Evaluates cached subscription status:
  * If `isPro == true` and `DateTime.now().isBefore(cachedExpiresAt)` $\rightarrow$ Allowed.
  * If trial active and `< 24 hours` $\rightarrow$ Allowed.
  * Otherwise $\rightarrow$ Prompts subscription paywall.

---

### B. Backend: `pigeonpro_backend`

#### 1. Multi-Database Setup (`src/config/db.ts`)
```typescript
import mongoose from 'mongoose';

// 1. Primary connection for official racing, auth, entries, sidebets
export const mainDb = mongoose.createConnection(process.env.MONGODB_URI!, {
  maxPoolSize: 20,
});

// 2. Dedicated secondary connection for high-volume smart loft training tosses
export const trainingDb = mongoose.createConnection(
  process.env.TRAINING_MONGODB_URI || process.env.MONGODB_URI!,
  {
    maxPoolSize: 15,
  }
);
```

#### 2. User Schema Updates (`src/models/userModel.ts`)
```typescript
role: {
  type: String,
  enum: ["admin", "club_owner", "coordinator", "player", "smart_loft_user"],
  default: "smart_loft_user",
},
appAccess: {
  type: [String],
  enum: ["smart_loft", "ets_racing"],
  default: ["smart_loft"],
},
status: {
  type: String,
  enum: ["active", "inactive", "pending_approval"],
  default: "pending_approval",
},
approvedBy: { type: mongoose.Schema.Types.ObjectId, ref: 'User' },
approvedAt: { type: Date },
rejectionReason: { type: String },
```

#### 3. Endpoints to Add / Modify
* **`POST /api/v1/auth/register-smart-loft`**: Registers new smart loft customer (`status: "pending_approval"`, `appAccess: ["smart_loft"]`).
* **`GET /api/v1/admin/smart-loft-users/pending`**: Admin list of pending smart loft accounts.
* **`POST /api/v1/admin/smart-loft-users/:id/approve`**: Admin approves account (`status = "active"`).
* **`POST /api/v1/admin/smart-loft-users/:id/reject`**: Admin rejects registration.
* **`POST /api/v1/training/sync`**: Batch upserts training sessions into `pigeonpro_training` database.

---

### C. Smart Loft App: `pigeonpro_smart_loft`

#### 1. Authentication & Session Gate
* Check for cached session on startup:
  * If valid & `status == "active"` $\rightarrow$ allow Offline/Online mode.
  * If `status == "pending_approval"` $\rightarrow$ show "Awaiting Admin Approval" screen.
  * If no account and no internet $\rightarrow$ block entry with prompt to connect once.

#### 2. Hardware Trap Auto-Clocking (`services/rfid_auto_clock_service.dart`)
* Continuously polls ESP8266 `GET /api/status` (every 1.5 seconds) while in active training session.
* On detection of `rfid.tagHex` or `rfid.tagDec`:
  1. Matches against unclocked birds in active session.
  2. Calculates distance & MPM speed using `pigeonpro_shared`.
  3. Re-ranks entries and saves to local storage.
  4. Calls `GET /api/rfid/clear` on the ESP8266 to reset reader.
  5. Triggers audio chime & haptic feedback.

#### 3. Sync Controller & UI (`services/sync_manager.dart`)
* **"Sync Now" Force Button**:
  * Displayed in Training Hub header with badge:
    * 🟢 *All Synced*
    * 🟠 *3 Pending Changes* $\rightarrow$ **[ Sync Now ]**
* **Configurable Daily Sync**:
  * Settings option: Scheduled daily sync time (e.g., 7:00 PM).
  * Automatically pushes batch if app is open and internet is reachable.

---

## 6. Phased Implementation Roadmap

```mermaid
gantt
    title Implementation Phases
    dateFormat  YYYY-MM-DD
    section Phase 1: Backend
    Multi-Database Connection (mainDb vs trainingDb) :b1, 2026-10-30, 1d
    Smart Loft User Roles & Pending Approval Logic  :b2, after b1, 1d
    Admin Approval & Rejection Endpoints             :b3, after b2, 1d
    section Phase 2: Shared Package
    Scaffold pigeonpro_shared Package                :s1, 2026-11-02, 1d
    Port Models, Math & ReRankEngine                 :s2, after s1, 1d
    API Clients, AuthSessionManager & SyncManager    :s3, after s2, 1d
    section Phase 3: Smart Loft App
    Wire Shared Package & Gated Offline Auth Check   :l1, 2026-11-05, 1d
    Build RfidAutoClockService (ESP8266 Trap Reader) :l2, after l1, 2d
    Build Create Toss & Live Clocking Hub UI         :l3, after l2, 2d
    Add Pro Subscription Badge & Sync Now Button     :l4, after l3, 1d
    section Phase 4: Integration & Verification
    Wire pigeonpro_frontend to Shared Package        :f1, after l4, 1d
    End-to-End System & Offline Testing              :f2, after f1, 2d
```

---

## 7. Verification & QA Matrix

| Test Scenario | Steps | Expected Outcome |
| :--- | :--- | :--- |
| **First Launch Offline** | Fresh install, launch with Wi-Fi / Data OFF. | Access blocked: "Internet connection required for initial setup". |
| **New Registration** | Register via `POST /api/v1/auth/register-smart-loft`. | User created with `status: "pending_approval"`. Shows Awaiting Approval screen. |
| **Admin Approval** | Admin calls `/approve` endpoint. | User status becomes `active`. Next login succeeds. |
| **Loft Offline Operation** | Approved user opens app offline at loft. | Offline Mode activates. Hardware relays, pumps, and training run locally. |
| **Trap Auto-Clocking** | Scan bird ring at ESP8266 trap during active toss. | Bird clocked instantly with arrival time, distance, and MPM. Leaderboard updates. |
| **Force Cloud Sync** | Connect to internet and tap "Sync Now". | Batch uploaded to `pigeonpro_training` DB. Official race collections untouched. |
| **ETS App Restriction** | Smart loft account attempts login on `pigeonpro_frontend`. | Access denied: "Account registered for Smart Loft only". |
| **Subscription Expiry** | Expire subscription in cache. | Shows "Loft Pro Subscription Required" modal with trial option. |

