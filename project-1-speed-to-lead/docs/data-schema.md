# Data schema (Google Sheets)

Three tabs: `leads`, `run_log`, `error_log`. Timezone Asia/Manila.

### 1. Tab `leads` — one row per real lead (the "CRM")

| Col | Field | Example | Who fills it | Why it exists |
|---|---|---|---|---|
| A | `lead_id` | `CB-20261127-0001` | n8n | Human-friendly ID used in alerts and logs |
| B | `lead_key` | `a3f9…` (SHA-256 of email+phone) | n8n | **Dedupe key.** Same person submitting twice = same key |
| C | `received_at` | `2026-11-27T14:35:00+08:00` | n8n | Start of the speed-to-lead clock |
| D | `source` | `website_form` / `facebook_lead_ad` / `missed_call` | payload | Which channel brings the best leads |
| E | `name` | `Maria Santos` | payload | |
| F | `phone` | `+639171234567` | payload → normalized | Always E.164 (+63…) so dedupe works |
| G | `email` | `maria.santos@example.com` | payload → lowercased | |
| H | `city` | `Mandaue City` | payload | Service-area check later |
| I | `service_requested` | `Aircon cleaning` | payload | What the customer typed/picked |
| J | `message` | `Aircon is leaking water…` | payload | Raw text for the AI |
| K | `ai_service_type` | `cleaning` / `repair` / `installation` / `check_up` / `relocation` / `other` | Gemini | Routing to the right technician |
| L | `ai_urgency` | `emergency` / `soon` / `flexible` / `unknown` (dropdown) | Gemini | Emergency = instant priority alert |
| M | `ai_summary` | `Split-type AC leaking, wants visit today` | Gemini | Owner reads 1 line, not a paragraph |
| N | `ai_confidence` | `0.86` | Gemini | Below 0.6 → `needs_review` |
| O | `status` | dropdown, see below | n8n / owner | **Status tracking** |
| P | `owner_notified_at` | timestamp | n8n | Proves alert time |
| Q | `contacted_at` | timestamp | owner tap in Telegram | **Speed-to-lead = Q − C** |
| R | `follow_up_count` | `0`,`1`,`2` | n8n | Stops follow-ups after max |
| S | `last_follow_up_at` | timestamp | n8n | |
| T | `notes` | free text | anyone | |

**Status pipeline (column O):**
`new → qualified → notified → contacted → closed`
Statuses used by the built engine: `new`, `notified`, `qualified` (Telegram failed), `needs_review` (AI failed / low confidence), `contacted` (owner tapped in time), `escalated` (timeout, follow-up sent).

### 2. Tab `run_log` — one row per workflow run/event
`run_id | timestamp | workflow | execution_id | lead_id | event | status | duration_ms | details`
Events: `lead_received`, `duplicate_skipped`, `invalid_payload`, `ai_qualified`, `ai_fallback`, `owner_notified`, `lead_replied`, `follow_up_sent`, `escalated`, `setup_check`.

### 3. Tab `error_log` — written by the Global Error Workflow
`error_id | timestamp | workflow | node | error_message | execution_url | lead_id | resolved`

---

### 4. Dedupe strategy (idempotency)
*Idempotency = running the same event twice does not create duplicates.*

1. Normalize: `email` → trim + lowercase; `phone` → digits only, `09…` → `+639…`.
2. `lead_key = sha256(email + "|" + phone)` (n8n **Crypto** node).
3. Look up `lead_key` in `leads`. Found within 24 h → log `duplicate_skipped`, do **not** alert the owner again. Found but older → treat as a returning customer (new row, note "returning").

Bisaya example: *Kung si Maria mo-submit duha ka beses sa form tungod kay na-double click, usa ra ka lead ang makita sa owner.*

