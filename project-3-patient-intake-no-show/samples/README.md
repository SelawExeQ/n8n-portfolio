# Test payloads (fictional data)

Send to `POST https://YOUR-INSTANCE.app.n8n.cloud/webhook/kalma/intake` with these headers:
- `Content-Type: application/json`
- `X-Kalma-Intake-Secret: <your secret>` (the value you put in the **Header Auth** credential)

The dates match the demo `slots` tab (Mon 30 Nov – Sat 5 Dec 2026). If you build your own slots, change `preferred_date` to a weekday inside your slot range, at least 2 hours ahead and at most 30 days ahead.

| File | What it tests | Expected response | What happens next |
|---|---|---|---|
| `intake-safety-flag.json` | "Not sure" service + Bisaya note with pregnancy, tretinoin and a lidocaine allergy | `200 {ok:true, status:"pending_review", appointment_id}` | Gemini suggests `LASER-PIGMENT`, flags `pregnant_or_breastfeeding` + `photosensitizing_medication`. Slot is **held**, staff get a Telegram card. |
| same file again | Duplicate guard (same phone + service + date) | `200 {ok:true, duplicate:true}` | Nothing new is written |
| `intake-low-risk.json` | Normal booking with a medicine flag | `200 … pending_review` | Staff tap **Approve** → Calendar event, slot `booked`, confirmation email with Confirm / Reschedule / Cancel |
| `intake-waitlist.json` | Saturday aesthetician slots are full | `200 {ok:true, status:"waitlisted", waitlist_id}` | "You're on the waitlist" email. No staff card. |
| `intake-invalid.json` | Missing last name, bad email, bad phone, discontinued service, Sunday, unknown window, no consent | `400 {ok:false, errors:[…]}` with **every** problem listed | Only a `run_log` row is written |
| any file, wrong or missing header | Webhook security | `403 Authorization data is wrong!` | No execution starts |

## Patient links (GET)
`https://YOUR-INSTANCE.app.n8n.cloud/webhook/kalma/action?a=<action>&t=<token>`

| `a=` | Token comes from | Result |
|---|---|---|
| `confirm` | `appointments.action_token` | "See you on …" (200) |
| `reschedule` | `action_token` | Page with up to 8 open times (200). Each time is a `pick` link with `&s=<slot_id>`. |
| `cancel` | `action_token` | "Cancelled" (200), slot freed, waitlist offered. Less than 2 h before → "Please call us" (409). |
| `claim` | `waitlist.offer_token` | First click wins (200). Second click: "someone was faster" (409). After 12 h: "offer has expired" (409). |
| `attended` / `no_show` | `appointments.attendance_token` (staff Telegram only) | Records the outcome. A second tap changes nothing. |
| anything with `t=hacker-guess-123` | — | "This link does not work" (400) |
