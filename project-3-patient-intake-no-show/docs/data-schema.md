# Data schema (Google Sheets, one spreadsheet, time zone Asia/Manila)

All rows in the demo are fictional (`@example.com` emails, `+63917111000x` phones).

| Tab | One row per | Key | Written by |
|---|---|---|---|
| `services` | service on the menu | `service_code` | the clinic (the **only** source of prices, durations and risk rules) |
| `slots` | bookable 1-hour slot per provider | `slot_id` = `SL-yyyyMMdd-HHmm-DR/AE` | the clinic (creates slots); 03, 03r, 03c (status) |
| `patients` | patient | `patient_id` = `PT-` + first 8 hex of SHA-256(`email lowercase | phone +63`), uppercase | 03 (upsert), 03r (no-show count) |
| `appointments` | booking request (status pipeline) | `appointment_id` = `APT-yyyyMMdd-<execution>`; `request_key` for duplicates | 03, 03r, 03c |
| `waitlist` | waiting patient | `waitlist_id` = `WL-yyyyMMdd-<execution>` | 03, 03w, 03r |
| `message_log` | patient message | `message_id` = `MSG-<execution>[-n]` | 03s |
| `run_log` | workflow event | `run_id` = `RUN-<execution>-<event>` | all workflows |

Errors go to the `error_log` of Project #1 through the shared `00 - Global Error Handler`.

## Columns

**services**: `service_code | name | category | provider_role | duration_min | price_php | requires_doctor_review | low_risk | active | notes`

| service_code | name | provider_role | price_php | requires_doctor_review | low_risk | active |
|---|---|---|---|---|---|---|
| FACIAL-BASIC | Basic Hydrating Facial | aesthetician | 1200 | FALSE | TRUE | TRUE |
| ACNE-FACIAL | Acne Clearing Facial | aesthetician | 1800 | FALSE | FALSE | TRUE |
| LASER-HAIR | Laser Hair Removal (underarm) | aesthetician | 2500 | TRUE | FALSE | TRUE |
| PEEL-CHEM | Light Chemical Peel | doctor | 3500 | TRUE | FALSE | TRUE |
| LASER-PIGMENT | Pico Laser for Pigmentation | doctor | 6500 | TRUE | FALSE | TRUE |
| DERM-CONSULT | Dermatologist Consultation | doctor | 1000 | FALSE | FALSE | TRUE |
| ANTIAGING-CONSULT | Anti-aging Consultation | doctor | 800 | TRUE | FALSE | TRUE |
| MICRONEEDLE-OLD | Microneedling (discontinued) | doctor | 4500 | TRUE | FALSE | **FALSE** |

**slots**: `slot_id | date | start_time | end_time | provider | provider_role | status | appointment_id | hold_expires_at | updated_at | notes`
- `status`: `open → held → booked`, plus `blocked`. `held` slots have `hold_expires_at` (4 hours after the request).
- Demo: Mon 30 Nov – Sat 5 Dec 2026, 10:00–17:00 (lunch 12–1), 2 providers, 72 slots. Saturday aesthetician slots are full on purpose (waitlist test).

**patients**: `patient_id | first_name | last_name | phone | email | no_show_count | deposit_required | consent_at | created_at | notes`

**appointments**: `appointment_id | request_key | received_at | source | patient_id | first_name | email | phone | service_code | preferred_date | preferred_window | slot_id | appointment_start | provider | status | safety_flags | allergies | medications | staff_summary | ai_confidence | review_reason | approved_by | approved_at | calendar_event_id | action_token | token_expires_at | confirmed_at | reminder_24h_sent_at | reminder_2h_sent_at | attendance_asked_at | outcome | outcome_at | cancel_reason | rescheduled_from | backfill_of | raw_concern | notes | attendance_token`

- `status`: `pending_review`, `booked`, `confirmed`, `attended`, `no_show`, `waitlisted`, `declined`, `cancelled`, `needs_review`, `hold_expired`.
- `request_key` = SHA-256(`phone | service | preferred date`). Blocks a second active request for the same thing.
- `action_token` = random UUID for the patient's Confirm / Reschedule / Cancel links. Valid until the appointment day passes (`token_expires_at`).
- `attendance_token` = a separate random UUID, made only when staff are asked "Attended?". It is only sent to the staff Telegram chat.
- `backfill_of` = the cancelled appointment this booking replaced (counted as "slots refilled" in the weekly report).
- `reminder_*_sent_at`, `attendance_asked_at` = "sent once" guards for the dispatcher.

**waitlist**: `waitlist_id | created_at | patient_id | first_name | email | service_code | preferred_days | preferred_window | status | offered_slot_id | offered_at | offer_token | booked_appointment_id | notes`
- `status`: `waiting → offered → claimed`, plus `expired`. An offer is valid for 12 hours, then the patient can be offered again.

**message_log**: `message_id | sent_at | appointment_id | patient_id | channel | type | to | subject | status | test_mode | details`
- `type`: `booking_confirmation`, `request_followup`, `waitlist_added`, `slot_offer`, `reschedule_confirmation`, `cancellation`, `reminder_24h`, `reminder_2h`, `no_show_followup`, …
- With `test_mode = TRUE`, `to` is the operator's inbox and `details` holds the intended patient address.

**run_log**: `run_id | timestamp | workflow | execution_id | record_id | event | status | duration_ms | details` (same shape as Projects #1 and #2).

## Google Calendar
A separate calendar ("Kalma Clinic (Demo)"). One event per booking: title = service + first name + appointment ID; description = provider, safety flags, allergies and a pointer to the sheet. Times are sent with `+08:00`. `sendUpdates = none`, so Google never emails anyone from the calendar.
