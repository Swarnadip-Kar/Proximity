# Proximity — Explainer Guide
---

## 1. Introduction

**Proximity is a campus attendance system that proves "you were in the room" — without trusting WiFi, screenshots, or borrowed phones.**

The core problem with attendance apps: anyone can tap a button from the hostel. Proximity fixes that by combining three proofs at the same moment:

1. **Nearness** — you heard a short-lived secret over Bluetooth (which only travels ~10–30 meters).
2. **Ownership** — the proof is signed by a key locked inside *your* phone's secure hardware chip.
3. **Holder** — your face + liveness matched on-device seconds before signing.

One codebase, tiered by device: **Student** mode (enroll once, mark in class — **Android / iOS only**), **Professor** mode (host a class, collect proofs, export records — **Android / iOS / macOS**, plus **offline LAN + BLE** on **Windows / Linux**), and a **records-only Web build** for viewing attendance. It works **offline in the classroom** — internet is needed only once at student enrollment and later for cloud backup/sync.

---

## 2. Bird's-Eye View

### The pieces

```
                    ┌──────────────────────────────┐
                    │        GOOGLE / FIREBASE     │
                    │  Login + Cloud Database      │
                    │  (once: enroll · later: sync)│
                    └──────────────┬───────────────┘
                                   │ internet (Android/iOS/macOS/Web)
        ┌──────────────────────────┼──────────────────────────┐
        │                          │                          │
┌───────▼────────┐        ┌────────▼─────────┐      ┌─────────▼────────┐
│ STUDENT PHONE  │        │ PROFESSOR DEVICE │      │  WEB (records)   │
│ Android / iOS  │  BLE   │ Mobile / Desktop │      │  view only       │
│                │───────►│ (1-way shout +   │      │                  │
│ face + HW key  │◄───────│  mesh relay)     │      │  no BLE, no face │
│ + signs proof  │  WiFi  │ verifies + marks │      │  no keys         │
└────────────────┘ HTTPS  └──────────────────┘      └──────────────────┘
        │                          │
        │   classroom only,        │
        │   no internet needed     │
        └──────────────────────────┘
```
*(Under **Option A**, BLE is one-way from professor → student + front-row relay; students never advertise BLE responses and professors never scan. All proofs and signed receipts travel over classroom WiFi HTTPS.)*

### Flow diagram (a single lecture)

```
ENROLL ONCE (online, ~2 min · Android/iOS only)
  Student signs in with Google
    → phone creates an ungated hardware-bound device key + sealed signing key
    → guided 5-angle face enrolled ON the phone (pitch/yaw wheels + flash assist; never uploads)
    → explicit user presence (biometric/PIN via local_auth) gates atomic Save
    → cloud records "this Gmail = this phone" (one device per student; same-phone reinstall reclaims)

IN CLASS (offline, classroom WiFi + Bluetooth)
  Professor:  Start → shouts rotating secret over Bluetooth (new every 10s, single v1 format)
                         + runs a per-class HTTPS server on WiFi (warm VerifyWorker isolate)
                         + announces "class is live" on the LAN (UDP beacons + BLE IP-hint)

  Qualified front-row phones: re-shout the secret with hop TTL so the back row hears it
    (iOS and < 4 GiB RAM Android phones listen passively to protect radios/battery)

  Student phone (automatic, no taps):
    hear secret over Bluetooth (1-way)
      → prewarmed face + MiniFASNetV2 liveness burst (~1 sec, early-exit on pass)
      → sign proof with phone-locked key + attach channel-bound TLS & HW sig
      → POST over classroom WiFi HTTPS
    Professor verifies (fresh C_j? hardware key signed + X.509 chain ok? face/liveness ok? channel-bound?)
      → returns signed receipt (even on early rejections) → student sees "✓ Marked"

  Professor: Stop → grace period → End attendance → record saved on device

LATER (online)
  Professor's records back up to cloud · Students see "My Attendance" · CSV/matrix export runs off-thread
```

### Platform capability matrix — why trust is tiered per device

Student marking requires hardware-backed key attestation (`StrongBox`/`TEE`/`Secure Enclave`) and mobile camera/biometric AI pipelines. Rather than degrading to spoofable software keys on laptops or browsers, Proximity **fails closed off-mobile** (`canUseFace() == isAndroid || isIOS` in `platformx.dart`).

| Platform | Student Enroll & Mark | Professor Host (LAN + BLE) | Cloud Auth & Sync | Actual Runtime Reality |
|---|---|---|---|---|
| **Android** | **Full** | **Full** | Google + Firestore + Play Integrity | `StrongBox` (FULL) / `TEE` (STD) · BLE scan/adv + mesh relay (passive `< 4 GiB` RAM) |
| **iOS** | **Full*** | **Full** | Google + Firestore *(App Attest = paid Apple Dev)* | `Secure Enclave` (STD) · passive BLE relay only · alternates challenge/IP-hint packets |
| **macOS** | **Blocked** *(fail-closed)* | **Full** | Google + Firestore *(keychain pin `5.7.5`)* | `UnavailableFaceVerifier` / `UnavailableDeviceKey` · hosts + views/exports records |
| **Windows** | **Blocked** *(fail-closed)* | **Offline LAN + BLE only** | Unavailable (`google_sign_in` unsupported) | No Google Sign-In/cloud sync · hosts LAN + BLE + local CSV/matrix export |
| **Linux** | **Blocked** *(fail-closed)* | **Offline LAN + BLE only** | Unavailable (`firebase_options` unsupported) | `universal_ble` scan + BlueZ D-Bus adv shim · local hosting + records only |
| **Web** | **Blocked** *(fail-closed)* | **Blocked** *(no LAN server/BLE)* | Google + Firestore *(records-only)* | `FakeHostDriver` / `FakeStudentDriver` · view-only banner · browser CSV download |

### What lives where — technology map

| Where | Technology | One-line job |
|---|---|---|
| Whole app | **Flutter + Dart + Isolates** | One codebase across 6 targets · off-thread verify (`VerifyWorker`) & CSV (`records_isolate`) |
| App structure | **Monorepo: app + 4 packages** (`protocol`, `ble`, `transport`, `storage`) | Keeps crypto / radio / network / records logic separated and fast to test (1,709 tests) |
| Login | **Firebase Auth + Google Sign-In** | Verified Gmail identity on Android, iOS, macOS, Web (Windows/Linux run offline-only) |
| Cloud database | **Cloud Firestore + Security Rules + Indexes** | Stores enrollments, key pins, sessions, backups; rules enforce org + reclaim locks |
| App health gate | **Firestore `app_config/min_version`** | Non-dismissible cold-start barrier retires old unsafe builds (cached offline once seen) |
| Anti-fake-app | **Firebase App Check + Play Integrity / App Attest + `flutter_security_suite`** | Blocks rooted, hooked, emulated, re-signed apps (`PROX_PILOT_SIDELOAD` for pilot APKs) |
| Nearness (radio) | **BLE via `universal_ble` (+ Linux BlueZ D-Bus shim)** | One-way 10 s challenge shouts (`v1` packet) + TTL mesh relay + `RelayPolicy` |
| Transport (data) | **HTTPS server/client (`shelf`) + UDP discovery + TLS channel binding + `VerifyWorker`** | Carries bulk proofs over LAN; off-thread burst verification; `/leave` token safety |
| Signatures | **Ed25519** | Student + professor signatures on proofs, challenges, and every ACK/rejection receipt |
| Short secrets | **HMAC-SHA256** | Derives rotating 10 s challenges `C_j`, tokens, and rotating aliases |
| Fingerprints/hashing | **SHA-256** | Key fingerprints, ticket binding, opaque face IDs |
| Key wrapping | **AES-GCM (`PXK2`)** | Seals `SKey` inside hardware-backed DEK storage (non-migrating across restores/clones) |
| Hardware key | **P-256 (`UserAuthPolicy.none`) + StrongBox / TEE / Secure Enclave** | Non-exportable ungated HW key; immune to LSKF lockouts; proves "this exact phone" |
| Certificate checks | **X.509 & CBOR App Attest verify (pure Dart + `compute`)** | Offline RFC 5280 chain verification (Google/Apple roots + SPKI pins, leaf-skip, factory parity) |
| Face match | **`face_verification` plugin (FaceNet + ML Kit)** | Guided 5-angle enrollment + prewarmed ~1 s verify; main-isolate safe |
| Anti-photo | **MiniFASNetV2 liveness via `tflite_flutter`** | BGR 0–255 raw + 2.7× crop (`Tl=0.70`), sharpness/brightness gates, 5-still early-exit burst |
| Vault & presence | **`flutter_secure_storage` + `local_auth`** | Prompt-free Keystore/Keychain reads (`resetOnError: false`) + explicit presence at Save |
| App state | **`flutter_riverpod` + `ProxRouteGuard`** | Predictable state across flows + centralized mobile/web/auth/role/enroll guards |
| Local records | **`SharedPreferences` JSON + `SyncEngine` + `records_isolate`** | Offline-first history, autosaved drafts, outbox sync, off-thread CSV/matrix export |
| Diagnostics | **`BleLog` (50k ring) + `DebugLogScreen` + `AttestationSelfCheck`** | 13 color-coded tags, `Quiet`/`All` filter, Copy-includes-radio, `PROX_LOG_CONSOLE` |
| Phone glue | **`permission_handler`, `camera`, `wakelock_plus`, `google_mlkit_face_detection`, `connectivity_plus`, `share_plus`, `file_picker`, `package_info_plus`, `device_info_plus`, `MainActivity.kt`** | Permissions, camera, keep-awake, pose gates, sharing, version floor, `ANDROID_ID`/RAM/brightness channels |

---

## 3. User Flows

### 3.1 First-time setup (online, once)

**Student (Android / iOS only):**
1. Sign in with Google.
2. Enter ID number (written to our Gmail-keyed row with uniqueness guard); generate ungated hardware-bound P-256 `DKey` + Ed25519 `SKey`.
3. Face enroll: guided 5-angle capture (**Centre / Left / Right / Up / Down**) with pitch/yaw wheels, live ambient-light tracking, and screen-brightness ring-light flash assist — stays on phone.
4. Confirm explicit OS user presence (`local_auth` biometric or PIN) and tap Save → atomic save (face slot is consumed only if the full enrollment commits) + atomic cloud claim: this Gmail now owns this phone. Done — attendance works offline from here.

Rules worth knowing:
- One Gmail = one enrolled phone; moving to a new phone is allowed at most once per 30 days (prevents account passing).
- Reinstalling on the **same physical phone** reclaims the binding automatically via `deviceId` (`ANDROID_ID` / `identifierForVendor`), server-verified in `firestore.rules`.
- Rescan cooldown timestamps persist server-side so clearing app data cannot bypass rescan limits.

**Professor:**
Sign in on Android, iOS, or macOS and pick a display name (no face, no single-device limit). On Windows/Linux—or when skipping sign-in anywhere—professors can host offline; sessions stay on that device until sign-in + sync.

### 3.2 In class — professor

1. Open a course → **Take attendance** → hosting starts (HTTPS up, class announced every 2 s via UDP + BLE IP-hint, IP shown; `profDevices` pin published best-effort when online).
2. Students land in the **waiting room** (the waiting count lives professor-side only; waiting-only joins never count as absent).
3. Tap **Start** → window opens (no timer — stays open until Stop), Bluetooth starts shouting a new `v1` rotating secret every 10 seconds.
4. Watch live `Verified` / `Unverified` status converge automatically, filter by **`Present` / `Partial` / `Absent`** tabs, handle manual requests, or review flagged duplicates.
   - **Take another round:** adds Round 2, 3… (Present = passed *every* round).
   - **Resume:** re-opens the stopped round (marks merge).
   - **Discard:** drops the stopped round.
   - **Retake** (in More menu): re-runs the same round with fresh secrets.
5. Tap **Stop** (10 s grace for proofs already on the wire) → **End attendance** → record saved on-device, hosting shuts down, all ports close. Off-thread CSV / date-range matrix export happens from the course page.

### 3.3 In class — student (mostly automatic, Android / iOS only)

1. Open app, stay in foreground. Class cards show accurate cumulative **`Class N`**, live professor **`Verified` / `Unverified`** pin status, **`Round N`**, and **`Marked`** pills (blocking accidental same-round re-taps).
2. Join by live list or typed IP → waiting room (waiting/face transitions advance optimistically).
3. When the professor starts, the app auto-continues to a prewarmed face + concurrent 5-still MiniFASNetV2 liveness burst (early-exit on pass; refuses too-dim frames with free retry), then keeps proving over HTTPS on every fresh secret until a signed verdict lands: `✓ Marked`, `Late`, `Wrong org` (nothing sent), `No signal`, or `Needs review` (face/device path → professor manual override).
4. Stay put for the next round — the waiting room reopens and subsequent rounds append (R1, R2…). A manual-request button is the fallback if radio or WiFi truly can't reach you.

### 3.4 After class — records

Professors: course pages (sessions newest-first, per-round editing, Present / Partial / Absent lists, multi-delete, off-thread CSV + date-range matrix exports via `records_isolate`). Students: My Attendance (course cards with `x/y days`, per-course session detail in device-local time). Everything syncs to the cloud when internet returns. Web shows the same records with a "records view only" banner and browser CSV download.

---

## 4. Each Technology — What, Why, Trade-offs, What It Prevents

Read each block the same way: **Does → Why this one → Good → Bad → Prevents.**

### 4.1 Flutter + Dart + Isolates (whole app)

- **Does:** One language and UI toolkit compiles to Android, iOS, macOS, Windows, Linux, and Web from a single codebase, while heavy work runs off the UI thread (`VerifyWorker` for professor verify bursts, `records_isolate` for history codecs & CSV/matrix export, `compute()` for X.509 attestation chains).
- **Why:** A small team can't maintain 3–4 native apps; attendance logic must be identical everywhere, and 500-student verify bursts or large CSV exports cannot stall the UI thread.
- **Good:** Same protocol on every platform; smooth 60fps UI under burst load; single test suite; web build falls out nearly free.
- **Bad:** Needs platform shims (BLE, camera, file save, Linux BlueZ D-Bus, macOS keychain pin `google_sign_in_ios: 5.7.5`); larger binary; Flutter SDK quirks across OSes (e.g. CI pins `3.47.2` for analyze/windows/web and `3.50.1` for Linux AOT FFI compatibility).
- **Prevents:** Logic drift ("Android marks but iOS doesn't"), UI jank during lectures/exports, and weak off-mobile marking (desktop/web fail closed via `canUseFace()`).

### 4.2 Monorepo packages (`protocol`, `ble`, `transport`, `storage`)

- **Does:** Splits pure logic (crypto/math/attestation) from radio, network, and local records.
- **Why:** Pure-Dart crypto can be unit-tested fast with zero phone needed; radio/network can evolve without touching signatures.
- **Good:** **1,709 passing tests** (`1,350` app + `225` protocol + `74` transport + `39` ble + `21` storage), clean dependency boundaries, web-safe conditional exports.
- **Bad:** More packages to keep in sync when protocols change.
- **Prevents:** A WiFi bug breaking signature code; untestable spaghetti.

### 4.3 Firebase Auth + Google Sign-In (identity)

- **Does:** "Sign in with Google" gives a verified email + user ID on **Android, iOS, macOS, and Web** (Web uses `FirebaseAuth.signInWithPopup` directly). The org (institute) is derived from the `hd` claim or verified-email domain.
- **Why:** No passwords to manage, no custom user database; every student already has a Gmail; institute scoping falls out of the domain.
- **Good:** Free, familiar, offline-persisted session; bounded 8 s sign-out teardown.
- **Bad:** **Not available on Windows or Linux** (`google_sign_in` has no Windows/Linux impl; Linux has no FlutterFire config → `FirebaseAuthService(available: false)` runs professors offline-only). Gmail ≠ verified human (a stolen Gmail enrolls the attacker's face — mitigated by one-device binding + professor review, not eliminated).
- **Prevents:** Fake typed names/IDs as identity; cross-institute joins (wrong-org gate refuses before any proof or personal data is sent).

### 4.4 Cloud Firestore + Security Rules + Indexes (cloud truth)

- **Does:** NoSQL cloud store for users, `studentDevices`, `profDevices`, `studentDirectory` (`pkS` pins), `classSessions`, and `app_config/min_version`. Security Rules enforce server-side type locks, org scoping, and `isSamePhoneReclaim`; composite indexes keep org-scoped queries fast.
- **Why:** Serverless — no backend server to run/pay for (Spark free tier); offline-first with sync-on-reconnect fits classrooms with bad internet.
- **Good:** Real-time sync, atomic transactions (one-device claim resolves races to one winner; same-phone reclaim avoids 30-day lockouts on reinstall; server-side rescan stamps block clear-data bypasses), outbox + tombstone deletes.
- **Bad:** Unavailable on Windows/Linux; no Cloud Functions on free tier (no server-side attestation re-check); **no admin UI yet** — editing student/prof/attendance overrides or `min_version` currently requires manual JSON edits in Firebase Console.
- **Prevents:** Double-enrollment races, one student rewriting another professor's sessions, cross-org snooping, clear-data quota bypasses, and silent data loss.

### 4.5 `app_config/min_version` (min-version integrity & force-update floor)

- **Does:** World-readable cloud doc (`{minVersion, latest, force, msg, storeAndroid, storeIos}`, admin-only write) checked at cold start (`_forceUpdateEntryBarrier` + `entry_flow`). Builds below `minVersion` with `force: true` hit a non-dismissible blocking update dialog.
- **Why:** Whenever ticket schemas, liveness thresholds (`Tl=0.70`), root pins, or Security Rules tighten, old builds must retire — otherwise attackers pin an old APK to evade new gates.
- **Good:** No extra SDK; semver-aware (`1.10.0 > 1.9.9`, `-beta` sorts below release); disk-cached (`prox.forceFloor.v1`) so it enforces offline across restarts; resolves real build version even on network timeout before reading the cached floor.
- **Bad:** A build that *never* goes online after a floor publishes cannot learn about it (bounded by attestation validity + store auto-update).
- **Prevents:** Pinned-APK downgrade attacks and cryptic `bad-sig` / `liveness-unbound` rejections instead of clear update instructions.

### 4.6 App Check + Play Integrity + App Attest + `flutter_security_suite` (device integrity)

- **Does:** Asks Play Integrity (Android) / App Attest & DeviceCheck (iOS) via `firebase_app_check ^0.4.7` if the app and device are genuine, paired with local `flutter_security_suite ^1.1.1` checks (root, Frida/Xposed hooks, emulator, re-signing, screenshot protection).
- **Why:** Defense in depth — cryptography still enforces at the professor host, while tampered/emulated devices are refused early.
- **Good:** Blocks emulator farms, rooted setups, and repackaged APKs; pilot sideload APKs (`--dart-define=PROX_PILOT_SIDELOAD=true`) waive *only* Play installer-trust while keeping root/hook/emulator/re-sign hard-blocked.
- **Bad:** Local checks can be hidden by Magisk/Zygisk (closed via Play Integrity enforcement + HW `dSig`); iOS full App Attest needs a paid Apple Developer membership; Web/Windows stay unregistered by design.
- **Prevents:** Emulator attendance farms, hooked `verify() → true` patches, and tampered binaries.

### 4.7 Bluetooth Low Energy via `universal_ble` (Option A one-way nearness proof)

- **Does:** Professor shouts a rotating 10-second secret in a **single unified `v1` air format** (`protocol/air.dart`) via `universal_ble` (+ BlueZ D-Bus advertise shim on Linux). Qualified front-row phones re-shout with hop-count TTL (`kMaxRelayHop`) + jitter + dedup + split-horizon so back rows hear. Under **Option A**, students **do not advertise BLE responses** and professors **do not scan**.
- **Why:** BLE range (~10–30 m) is the real physical room sensor (campus WiFi proves nothing). Dropping two-way student BLE responses eliminated broadcast storms and `no-ble-sighting` failures in 100–500 seat halls.
- **Good:** Single `v1` packet fits all OSes; `RelayPolicy` keeps iOS and low-RAM Android (`< 4 GiB` via native `MainActivity.kt` memory read) in passive mode to spare batteries/radios; low-duty browse scans vs high-duty listen scans + bounded sightings/logs cut CPU churn.
- **Bad:** Apple stacks strip attached payloads (so Apple hosts alternate challenge and IP-hint packets); requires foreground + Bluetooth on (prompts user if off, auto-resumes when powered on).
- **Prevents:** Hostel/VPN proxies (secrets expire in 17 s), 500-seat back-row dead zones, and dense-lecture BLE collapse.

### 4.8 HTTPS via `shelf` + UDP discovery + TLS channel binding (bulk transport)

- **Does:** Professor runs a per-class HTTPS server (`shelf`) backed by a warm **`VerifyWorker`** isolate; students discover it via UDP beacons, BLE IP-hints (stopping re-probes of already-acked hosts), or typed IP, verify `?org=` + `Sig_p`, and POST signed proofs over channel-bound TLS. `/waiting` issues a 16 B `leaveToken` to protect `/leave`.
- **Why:** BLE has range limits but tiny bandwidth; WiFi has bandwidth but no locality. Each channel handles what it fits best.
- **Good:** No internet needed; `VerifyWorker` keeps UI responsive during 500-student bursts (with sync fallback); rate limits tame herds; honest failure routes to manual attendance.
- **Bad:** Enterprise APs often block UDP broadcasts (handled by BLE IP-hint + typed IP); hotspot networking is excluded; old `/24` unicast sweeps were deleted because they kicked phones off WiFi.
- **Prevents:** Evil-twin AP relays (TLS channel binding), replay floods (rate limits + single-use IDs), LAN `/leave` ejection spoofing, and rogue-professor harvesting (pin check before signing).

### 4.9 Ed25519 signatures (who signed what)

- **Does:** Fast public-key signatures. Students sign proofs (`Sig_s`); professors sign challenges (`Sig_p`) and every `/prove` receipt (`sigAck`, including early `org-mismatch` / `unknown-pkS` rejections).
- **Why:** Small keys/signatures, trivial CPU cost (~1,000–2,500 verifies per lecture), deterministic, and well-tested.
- **Good:** Bidirectional pin checks (`profDevices` `pkP` + `studentDirectory` `pkS`) catch impersonation; signed rejections keep student/host logs consistent; stale `pkS` pins confirm with an `unverified-student-key` review flag (offline-first TOFU) until directory pins converge.
- **Bad:** Keys must remain guarded in hardware (math can't save a leaked key).
- **Prevents:** Forged proofs, tampered receipts, unsigned-rejection ambiguity, and silent key-substitution.

### 4.10 HMAC-SHA256 (rotating secrets)

- **Does:** Derives the 10-second challenge `C_j`, per-student response token, and rotating radio alias from window secrets.
- **Why:** One secret per window spawns unlimited unlinkable short tokens without new key exchanges.
- **Good:** Tiny (8 bytes on air), fast, deterministic for verifier, unpredictable for outsiders.
- **Bad:** Anyone who hears the secret can compute the current token — that's why freshness (17 s) + single-use + signatures wrap it.
- **Prevents:** Pre-play (future tokens never verify), linkability across lectures (rotating alias), and replay (single-use `windowID + ID + j` + dedup cache).

### 4.11 SHA-256 (hashing)

- **Does:** Fingerprints keys, binds face/liveness tickets into signatures (`faceTicketHash`), and derives opaque face IDs (`SHA-256(gmailLower || installId)`).
- **Why:** Standard, fast, one-way fingerprint.
- **Good:** Binds many fields into one short hash so signatures can't transplant across tickets.
- **Bad:** Not encryption — it only fingerprints.
- **Prevents:** Ticket transplant across proofs or Gmails; raw Gmail leaking into third-party face stores.

### 4.12 AES-GCM + P-256 hardware keys — StrongBox / TEE / Secure Enclave (this phone, really)

- **Does:** Attendance signing key (`SKey`, Ed25519) is sealed via AES-GCM (`PXK2`) under a per-device DEK in non-migrating secure storage, and paired with a non-exportable, **ungated (`UserAuthPolicy.none`)** P-256 hardware device key (`DKey`) in StrongBox / TEE / Secure Enclave. Every proof carries a fresh `dSig` over the live challenge.
- **Why:** A file copy must be useless without the silicon; meanwhile, auth-bound `DKey`s (`timeBound`) stranded students on Android Keystore2 LSKF errors and broke across fingerprint additions, so `DKey` is HW-bound & attested without use-time auth gating while `StudentDriver` gates signing on a fresh face + liveness ticket.
- **Good:** StrongBox → FULL tier / TEE → STD tier / Secure Enclave → STD tier; restore/clone detected → re-enroll; immune to Android LSKF lock-screen stranding; offline-verifiable.
- **Bad:** Needs modern hardware; software/fake keys exist for tests only (`Software=no enroll`, `device-none-requires-approval` → manual path); no server re-check on free tier.
- **Prevents:** Lent-phone marking (face + liveness ticket required before signing and bound in `Sig_s`), cloned-app fraud (`PXK2` DEK does not migrate across backups), and tier lies.

### 4.13 X.509 & App Attest chain verify in pure Dart (trust without internet)

- **Does:** Professor's phone checks the student's hardware certificate chain (Android X.509 DER or iOS App Attest CBOR) off the UI thread (`compute`) against pinned Google/Apple roots + SPKI key-pins, with challenge match + key binding + expiry checks — no network. `attestation_self_check.dart` also runs locally at enroll/mark to fail fast with exact diagnostics (`eng=`).
- **Why:** Classrooms are offline; chain verification must run locally and match Google's reference `KeyAttestationCertPathValidator` semantics.
- **Good:** Uses a strict RFC 5280 UTCTime parser (1950–2049), skips device-set leaf dates, forgives factory-provisioned expired intermediates while enforcing short-lived RKP intermediates, flags unlocked bootloaders (`attest-unlocked`), and flags revoked leaves via snapshot CRLs.
- **Bad:** Snapshot-only revocation (true push revocation needs a backend); first-seen keys show a visible TOFU banner.
- **Prevents:** Software/emulator keys claiming hardware tiers, Trustonic 1970-leaf false rejects, and expired RKP chains confirming.

### 4.14 Face matching — `face_verification` plugin, FaceNet + ML Kit (holder proof)

- **Does:** Guided 5-angle on-device enrollment (pitch/yaw wheels, live ambient-light tracking, screen-brightness ring-light flash assist); prewarmed ~1-second verify on the main isolate; gallery never leaves the phone. Match stamps a 5-minute ticket that unlocks signing.
- **Why:** Key proves phone, radio proves nearness — face proves holder. Main-isolate execution avoids the background-isolate ML Kit `SIGABRT` crash.
- **Good:** Fully offline, bundled model, version-pinned (`face_verification/0.3.9+b45ab893`); twins flag each other for one-tap professor resolve; duplicate faces across Gmails are flagged in professor-phone RAM only (wiped at window close; cloud stores only `PRESENT / ABSENT / FLAGGED`).
- **Bad:** Needs decent light (mitigated by flash assist + dark-frame rejection); combined matcher + liveness FAR/FRR still unmeasured on a full Proximity field ROC.
- **Prevents:** Lent/unlocked-phone proxy (mismatches burn attempts into needs-review, never auto-present) and multi-Gmail same-face proxies.

### 4.15 Liveness — MiniFASNetV2 via `tflite_flutter` (anti-photo)

- **Does:** Prewarmed passive MiniFASNetV2 vitality scorer (BGR 0–255 raw, 2.7× context crop, `Tl=0.70`, EXIF-blind frame-space face box) + shuffled blink/smile walk at enroll; concurrent 5-still marking burst with per-still early exit on pass.
- **Why:** A matcher alone passes a photo held at each angle; BGR 0–255 raw restored real live vs replay discrimination after `/255` collapsed live faces.
- **Good:** Tiny model (~2 MB), fast, sharpness (`10.0`) + brightness (`70.0` accept / `12–244` bounds) readability gates give free rescans instead of burning attempts on blurry/dark frames; near-miss band (`0.60–0.70`) retries cleanly.
- **Bad:** Field-relaxed threshold (`0.70`); FAR/FRR unmeasured on Proximity captures until a full field ROC is collected.
- **Prevents:** Printed-photo / screen-replay fraud (must beat vitality + face + ticket + HW key + radio together).

### 4.16 `flutter_secure_storage` + `local_auth` (prompt-free vault + Save presence)

- **Does:** Prompt-free hardware-backed Keystore/Keychain vault (`resetOnError: false`, this-device-only, backups disabled) for keys, install ID, and session state; explicit `local_auth` user presence (biometric or PIN) fires only at enrollment Save.
- **Why:** OS keystores beat app-level hiding, and auth-bound storage reads crashed KeyStore2-strict phones and caused phantom prompt loops.
- **Good:** Single-flight tier loads, locked-vs-missing restore recovery, atomic face-slot commit, and consistent behavior across phones regardless of biometric hardware state.
- **Bad:** History/outbox JSON stays in plaintext prefs (never keys); enrollment metadata is readable on an unlocked device (signing still requires HW key + live face).
- **Prevents:** Phantom biometric loops, KeyStore2 cipher-init storage wipes, backup-restore identity theft, and casual file-copy clones.

### 4.17 `flutter_riverpod` + `ProxRouteGuard` (state plumbing)

- **Does:** Predictable, testable state flow across entry → setup → mark → live → records, backed by centralized route/shell guards (`web → mobile → auth → role → enrollment`).
- **Why:** Live radio + timers + navigation is where ad-hoc state explodes.
- **Good:** Fake drivers make 1,350+ app tests hermetic; isolated timer/radar `RepaintBoundary` widgets and low-end glass-blur bypass keep UI responsive.
- **Bad:** Learning curve; ref-read-after-dispose must stay guarded.
- **Prevents:** Wrong-screen states (desktop enrolling, web marking), stale-mode landings, and shell-exit wedges.

### 4.18 Local records — `SharedPreferences` JSON + `SyncEngine` + `records_isolate` (offline-first memory)

- **Does:** Every round close and manual action upserts the same on-device record; drafts autosave per course and resume after kill; cloud sync runs on reconnect with union-merge, tombstone deletes, idempotent replay, and backoff; `records_isolate` runs history codecs and CSV/matrix export off the UI thread.
- **Why:** Classroom WiFi is hostile; marks must never be lost because the network blinked, and large exports must not freeze the app.
- **Good:** Un-closed sessions still leave data; crash-safe; professor stays host-only source of truth for exports.
- **Bad:** JSON-in-prefs rather than SQLite (fine at pilot scale, migration option later).
- **Prevents:** Lost marks on kill/crash, double-counts on retry, and main-thread export freezes.

### 4.19 Field debugging & observability — `BleLog` + `DebugLogScreen` + `AttestationSelfCheck`

- **Does:** A 50,000-entry in-memory ring buffer (`BleLog`) with **13 color-coded subsystem tags** (`NAV, SYNC, FACE, STATE, BLE, MESH, LAN, SEC, NET, TRANSPORT, CRYPTO, SESSION, CLOCK`), 500ms coalesced UI terminal (`DebugLogScreen`), **`Quiet`** (hides `BLE`/`MESH` clutter by default) vs **`All`** filter modes, Copy (always includes radio lines, up to 2,000 lines), `--dart-define=PROX_LOG_CONSOLE=true` for pilot console echo, `AttestationSelfCheck` `eng=` fingerprint on Save, and KeyStore logcat bisect probes on HW-key faults.
- **Why:** Offline classroom bugs on release APKs happen with no USB debugger attached, release builds suppress console PII, and raw BLE bursts drown out state transitions.
- **Good:** A full lecture stays greppable in-app without dropping frames or leaking PII into user-build logcat by default.
- **Bad:** In-memory ring clears on full process kill (persistable later if needed).
- **Prevents:** Blind "it didn't mark" field reports and invisible KeyStore/attestation failures.

### 4.20 Phone glue — permissions, camera, native channels, sharing

- **What:** `permission_handler` (pinned `^12.0.0` off `13.x`/API-37), `camera` (medium preset + open-failure hardening), `google_mlkit_face_detection` (file-path pose gates), `wakelock_plus`, `connectivity_plus`, `share_plus` / `file_picker` / `archive`, `package_info_plus`, `device_info_plus`, `google_fonts` (bundled offline fonts), and `MainActivity.kt` native Android channels (`Settings.Secure.ANDROID_ID`, RAM/`lowRamDevice` read for `RelayPolicy`, flash-assist window brightness).
- **Why each:** Fills OS gaps Flutter core doesn't cover (`enable-swift-package-manager: false` kept in `pubspec.yaml` while `flutter_security_suite 1.1.1` has an underscore/dash SPM manifest mismatch; CocoaPods `Podfile.lock` tracked).
- **Prevents:** Silent Bluetooth-off failures, sleeping phones mid-window, generic ROM device ID collisions, and dim-room enrollment failures.

---

## 5. Engineering Pivots (Approaches Tried & Retired)

Several reasonable first designs failed in real classrooms or CI and were replaced:

1. **Two-way BLE sightings → Option A (one-way BLE + HTTPS proving):** Requiring students to advertise BLE responses back to the professor caused `no-ble-sighting` failures in 100–500 seat halls due to forward-only mesh asymmetry and broadcast storms. Retiring student BLE TX / prof scanning solved it.
2. **LAN `/24` IP unicast sweeps → BLE IP-hints + typed IP:** Sweeping subnets when enterprise APs blocked UDP beacons kicked phones off WiFi. Replaced with single-probe-per-hinted-host discovery.
3. **Biometric-gated storage & 4 h auth-bound `DKey` → prompt-free vault + Save-only `local_auth` + `UserAuthPolicy.none` HW `DKey`:** Auth-gated reads triggered KeyStore2 init crashes/wipes and Android LSKF lockouts. Moving presence to Save + live face check kept security intact without stranding phones.
4. **`/255` normalization on MiniFASNetV2 → BGR 0–255 raw + 2.7× crop:** Standard `/255` scaling collapsed every live face to ~0.005 (replay). Feeding raw `0–255` BGR with a 2.7× context crop restored clear separation.
5. **Background-isolate ML Kit → main-isolate verify + prewarmed early-exit burst:** `verifyFromImagePathIsolate` caused an uncatchable Flutter engine `SIGABRT` on reply. Prewarming models + running concurrent 5-still liveness with early exit on the main isolate keeps verify fast and crash-free.
6. **Strict `asn1lib` leaf dates & iOS SwiftPM → RFC 5280 reference parity & CocoaPods:** `asn1lib`'s 1975 UTCTime cutoff turned `1970` Trustonic leaves into `2070` / `expired-cert`; aligned with Google's `KeyAttestationCertPathValidator` (50-cutoff + leaf-skip + factory-expired ignore) and forced CocoaPods until `flutter_security_suite` fixes its SPM manifest.

---

## 6. What Deliberately Isn't Here (honest limits)

- **No background auto-marking.** Foreground-only during windows on every OS — background promises would be lies the OS won't keep.
- **No server re-check of hardware certificates.** Spark free-tier constraint; professor verifies offline (`RevocationCache` is snapshot-only).
- **No institute PKI / verified professor roles yet.** Professor registration is self-asserted, domain forcing is off by default, and there is no self-service reset shortcut (it would let a student bypass the 30-day move bound).
- **No distance-bounding (UWB).** Two colluding phones with a live relay + live victim face across every window could still wormhole within 10 seconds (requires a dedicated accomplice present the whole lecture).
- **No biometric data in the cloud, ever.** Face vectors live in the professor phone's RAM for the open window only, then are wiped. The cloud carries only `PRESENT / ABSENT / FLAGGED`.

---

## 7. Future Scope

- **Dedicated Admin App (key-based login):** Right now, updating student bindings, professor records, attendance overrides, or `app_config/min_version` floors requires manually editing raw NoSQL JSON documents in the Firebase Console. A dedicated Admin App with cryptographic key-based authentication will replace manual JSON edits with validated workflows, audit trails, and one-click device-move / CRL management.
- **Institute PKI & domain enforcement:** Enable institute-domain forcing and signed professor/roster credentials tied to official enrollment lists.
- **Paid-tier Cloud Verification & iOS App Attest:** Add Cloud Functions for server-side X.509 / App Attest re-verification, push CRL revocation, and full paid Apple Developer App Attest provisioning.
- **Measured Field ROC Calibration:** Collect Proximity-specific genuine vs spoof captures (`liveness_calibration_test`) to calibrate `T` and `Tl` empirically.

---

## 8. One-Paragraph Summary for Stakeholders

Proximity marks attendance by proving nearness (one-way rotating Bluetooth secret + TTL mesh relay), ownership (ungated hardware-bound chip key), and holder (guided on-device face + MiniFASNetV2 liveness) over channel-bound classroom WiFi HTTPS, backed by Google login, Firestore sync, same-phone reclaim, min-version force-update floors, and built-in 50k-ring diagnostics. Desktop and Web builds fail closed off-mobile (professors host on Android/iOS/macOS or offline on Windows/Linux; Web is records-only), old builds are force-retired, and every failure lands on an honest verdict or the professor's manual path — never a fake success.
