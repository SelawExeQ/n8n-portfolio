# Patient Intake & No-Show Prevention (n8n)

> **Practice project with fictional data.** The clinic is made up: "Kalma Skin & Aesthetics Clinic", a small skin clinic in Cebu, Philippines (1 dermatologist, 2 aestheticians). Every patient, phone number and email in this repo is fictional. Not client work.

## The business problem
For a clinic, the most expensive thing is an **empty treatment chair**. The doctor, room and staff are paid for, but nobody comes. Small clinics without clinic software lose money in five places:

| Leak | What usually happens | Cost |
|---|---|---|
| Messy intake | Long Messenger messages ("dark spots, on Accutane, Saturday?") retyped by hand | Slow replies, missed allergy or medicine details |
| Risky bookings | A peel or laser is booked for someone pregnant or on isotretinoin, and nobody notices until the visit | Safety risk, wasted slot |
| No-shows | Patients forget, or can't come and don't say so | The slot earns nothing |
| Freed slots stay empty | A patient cancels the day before, and nobody calls the waitlist in time | A slot that could have been filled is lost |
| No visibility | The owner doesn't know the no-show rate | Can't decide on deposits or reminders |

## What the system does
1. **Two doors, one engine.** A public **n8n booking form** (03b) and a **secured API** (`POST /webhook/kalma/intake` with a header secret) for a website, GoHighLevel or a chatbot. The form sends its answers to the same API, so all checks live in one place.
2. **Validates** every field and lists *all* errors at once (PH mobile format, email, consent, no Sundays, 2 hours to 30 days ahead, service still offered).
3. **Blocks duplicates** with a `request_key` (SHA-256 of phone + service + date), across both doors.
4. **Gemini reads only the free-text note** (English, Bisaya or Tagalog) and returns JSON: suggested service, allergies, medicines, safety flags, short staff summary, confidence. No name, phone or email is sent to the AI.
5. **A keyword safety net** (*buntis, pregnant, Accutane, warfarin, keloid, sunburn…*) adds flags even if the AI misses them. Bad or missing AI output → `needs_review`.
6. **Slots come from data, never from AI.** The engine finds the first open slot in the `slots` tab for the right provider and **holds** it for 4 hours. No slot → **waitlist** + email.
7. **Staff approve in Telegram** (✅ Approve / ❌ Decline). Approve → re-check the slot → **Google Calendar event** → slot `booked` → confirmation email with **Confirm / Reschedule / Cancel** links. Slot taken meanwhile → "NOT BOOKED, please call" instead of a double booking.
8. **Patient self-service links** (03r): confirm, cancel, or pick a new time from a small page. Links use a random per-appointment token, so nobody can change someone else's booking.
9. **Waitlist backfill** (03w): every freed slot is offered to up to 3 matching waitlist patients. **First click wins**; later clicks see "someone was faster". Offers expire after 12 hours.
10. **Reminders and attendance** (03c, a dispatcher that re-reads the sheet every run): 24 h and 2 h reminder emails, a Telegram **Attended / No-show** question 15 minutes after each visit, and expired holds released and offered to the waitlist.
11. **No-show policy as a rule, not AI:** a kind "we missed you, rebook here" email. At 2 no-shows, `deposit_required` is set and staff are told.
12. **Weekly no-show report** (03d) to Telegram: visits, no-show rate, revenue lost, slots refilled, deposit list. **No AI**, so every number can be checked in the sheet.
13. **One message sub-workflow** (03s) sends every patient email, logs it in `message_log`, and holds the single **TEST_MODE** switch.

## Architecture
```mermaid
flowchart TD
  F[03b Booking form] -->|POST + secret header| API
  P[Website / GHL / bot] -->|POST + secret header| API[03 Engine webhook]
  API --> V{Valid?} -- no --> V1[400 + all errors]
  V -- yes --> D{request_key seen?} -- yes --> D1[200 duplicate]
  D -- no --> AI[Gemini JSON + keyword safety net]
  AI --> S{Open slot?} -- no --> WL[Waitlist + email]
  S -- yes --> H[Hold slot 4 h] --> TG[Telegram: Approve / Decline]
  TG -- approve --> RC{Slot still ours?} -- yes --> B[Calendar + booked + confirmation email]
  RC -- no --> L[NOT BOOKED: please call]
  TG -- decline --> R1[Free slot + polite email]
  TG -- 30 min no tap --> R2[NO DECISION alert]

  E[Patient clicks email link] --> R[03r Action handler: check token]
  R -- confirm --> C1[confirmed]
  R -- cancel / reschedule --> FREE[Slot freed] --> BF[03w Waitlist backfill]
  BF --> O[Slot open emails, first click wins]

  DS[03c Dispatcher every 30 min] --> REM[24 h / 2 h reminders]
  DS --> ATT[Telegram: Attended / No-show?] --> R
  DS --> EXP[Expired holds released] --> BF
  R -- no_show --> NS[We-missed-you email, 2+ → deposit_required]
  WK[03d Monday 8 AM] --> WK1[No-show report to Telegram]
  X[Any production failure] -.-> Z[00 Global Error Handler]
```

| Workflow file | Purpose | Nodes |
|---|---|---|
| `workflows/03-kalma-intake-booking-engine.json` | Engine: API → validate → dedupe → AI + safety net → hold / waitlist → staff approval → booking | 63 |
| `workflows/03b-kalma-booking-form.json` | Public form → engine API (the secret stays in an n8n credential, never in the browser) | 4 |
| `workflows/03r-kalma-patient-action-handler.json` | Patient and staff links: confirm, cancel, reschedule, pick, claim, attended, no-show | 42 |
| `workflows/03w-kalma-waitlist-backfill.json` | Sub-workflow: offer a freed slot to matching waitlist patients | 15 |
| `workflows/03c-kalma-reminder-attendance-dispatcher.json` | Every 30 min: reminders, attendance asks, expired holds | 26 |
| `workflows/03d-kalma-weekly-no-show-report.json` | Monday report to Telegram | 11 |
| `workflows/03s-kalma-send-patient-message.json` | Sub-workflow: every patient email, TEST_MODE, `message_log` | 7 |
| `../project-1-speed-to-lead/workflows/00-global-error-handler.json` | Shared error workflow | 6 |

## Results from tests (n8n Cloud, 29 Nov – 2 Dec 2026)
| Area | Result |
|---|---|
| Bisaya note "*buntis 4 months*, tretinoin, lidocaine allergy" | Gemini: `LASER-PIGMENT` (conf 0.8), flags pregnancy + photosensitizing medicine, allergy captured, slot held for doctor review |
| Same request through the other door | `duplicate_skipped` (dedupe works across form and API) |
| Bad payload | 400 with all 7 errors in one reply |
| Same patient, different phone/email formatting | Same `patient_id`, no-show history kept |
| Approve / Decline / no tap in 30 min | Booked with Calendar event and email / slot freed and polite email / "NO DECISION" alert |
| Slot taken while staff were deciding | No double booking: `needs_review` + "NOT BOOKED, please call" |
| Cancel → waitlist | Freed slot offered to 3 patients in seconds; first claim won, second saw "someone was faster" |
| Late or expired actions | Cancel < 2 h before → 409 "please call"; offer after 12 h → 409 expired; picked time taken → 409, old booking kept |
| Reminders | 24 h and 2 h reminders went out in **one** 03s call with 2 emails, each sent once |
| No-show tap | Count 2 → `deposit_required` TRUE, kind email, staff told. A second tap changed nothing. |
| Weekly report | Matched a hand count: 8 booked, 5 attended, 2 no-shows, 28.6%, PHP 5,300 lost, 1 refilled |
| Security (live, published URLs) | Wrong or missing secret → 403, no execution. Fake link token → 400. |
| Public form (live, in Chrome) | Submitted → engine held a slot → Telegram approval card |
| Cost | ₱0: n8n Cloud trial, Google Workspace free tools, Telegram, Gemini Flash-Lite free tier |

Full test log, the 3 production bugs found and what is still untested: [`docs/case-study.md`](docs/case-study.md).

## Design decisions
- **AI extracts and flags; rules and people decide.** Gemini never picks the slot, the price or the booking. Its JSON is checked against allowed codes and flags, and anything odd goes to review.
- **Safety flags always reach a human.** Doctor-review services and flagged requests are never auto-booked or auto-offered from the waitlist.
- **Data minimization.** Only the free-text note goes to Gemini. Telegram cards show first name, service, time and flags, not full notes.
- **A dispatcher instead of long Wait nodes** for reminders. It re-reads the sheet each run, so a reschedule or cancel is seen at once and no reminder goes out for an old time.
- **Re-check before every booking write.** Google Sheets has no row locks, so every path reads the slot again just before writing.
- **Book the new slot first, then free the old one.** A failure halfway never leaves a patient with no slot.
- **Capability links.** Patient links use a random `action_token`; waitlist offers get their own `offer_token`; staff buttons use a separate `attendance_token` that is only sent to the staff chat. Non-UUID tokens are rejected before the sheet is read.
- **Honest status codes:** 200 done, 400 bad link, 403 no secret, 409 conflict (too late, taken, expired).
- **One TEST_MODE switch** in 03s. While on, every patient email goes to the operator's inbox with `[TEST to …]` in the subject.

## How to import
1. Import `00-global-error-handler.json` from Project #1 first, then `03s`, `03w`, `03`, `03b`, `03r`, `03c`, `03d`.
2. Create the credentials and select them in the nodes:
   - Google Sheets, Gmail, Google Calendar (OAuth2)
   - Telegram API (a bot from BotFather)
   - Google Gemini (PaLM) API
   - **Header Auth**: name `X-Kalma-Intake-Secret`, value = your own long random string. Used by both `03` (webhook) and `03b` (HTTP Request).
3. Replace the placeholders:
   - `YOUR_GOOGLE_SHEET_ID`, `YOUR_GOOGLE_CALENDAR_ID`
   - `YOUR_TELEGRAM_CHAT_ID`, `YOUR-INSTANCE.app.n8n.cloud`
   - `SEND_MESSAGE_SUBWORKFLOW_ID` (your imported 03s), `WAITLIST_BACKFILL_SUBWORKFLOW_ID` (your imported 03w)
4. Build the sheet from [`docs/data-schema.md`](docs/data-schema.md) and create a separate Google Calendar for the clinic.
5. For each workflow, open **Settings → Error Workflow** and select `00 - Global Error Handler`.
6. Publish 03, 03b, 03r, 03s and 03w. Turn on the schedules in 03c and 03d when you want them to run by themselves.
7. Test with [`samples/`](samples/) while `TEST_MODE = true`. A walk-through for a demo video is in [`docs/demo-script.md`](docs/demo-script.md).

## Security and privacy
- No secrets in this repo. Sheet, calendar, chat, workflow and credential IDs are replaced with placeholders.
- The engine API needs a secret header. The form calls it server-side from n8n, so the secret never reaches the browser.
- In the Philippines, health information is **sensitive personal information** under the Data Privacy Act of 2012 (RA 10173). The form has a consent checkbox. A real clinic also needs access control, a retention rule and minimal execution data saving.
- **Gemini free tier:** Google may use free-tier API content to improve its products. That is fine for fictional demo data. **A real clinic must use a paid tier** (or another provider with a no-training agreement).
- Before real use: rotate the secret, set the approval timeout to 4 hours (30 min is a test value), turn on the 03c/03d schedules, and turn `TEST_MODE` off only on purpose.

## Not in scope (possible upgrades)
- SMS / Viber / WhatsApp reminders (paid per message). 03s is the one place to add them.
- Online deposits (PayMongo / Xendit, per-transaction fees). `deposit_required` is only a flag here.
- Row locking for very busy clinics: move `slots` to Postgres (for example Supabase) so two clicks in the same second can't both win.
- Medical advice. The AI only extracts and flags; the doctor decides.
- Pushing `booked` / `no_show` tags to GoHighLevel.
