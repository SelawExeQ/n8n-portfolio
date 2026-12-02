# Demo video script (about 2 minutes)

**Setup:** laptop with 4 tabs: (1) the public booking form, (2) Gmail, (3) the Google Sheet (`appointments` and `waitlist` tabs), (4) the n8n canvas. Phone with Telegram open on the clinic bot chat. Use fictional patient data only (`@example.com`). TEST_MODE stays on, so every "patient" email lands in your own inbox.

| Time | On screen | You say |
|---|---|---|
| 0–10 s | Booking form | "Skin clinics lose money when a treatment chair stays empty. This n8n system handles intake, safety checks, reminders and the waitlist, so fewer slots are wasted." |
| 10–25 s | Fill the form: "Not sure", Wed afternoon, note in Bisaya: *Naa koy dark spots. Buntis ko 4 months.* Submit. | "Patients write the way they talk, even in Bisaya. The AI only reads this note. It never sees the name or phone." |
| 25–40 s | Phone: Telegram card with service, slot, flags *pregnant*, AI summary | "Gemini suggested a pigmentation service but flagged the pregnancy. Flagged requests always go to a human. The slot is held so nobody else takes it." |
| 40–50 s | Tap **Approve booking** → "BOOKED" message; show the Calendar event | "Staff approve with one tap. The system re-checks the slot, then creates the calendar event and books it." |
| 50–60 s | Gmail: "[TEST to …] Booked: …" with Confirm / Reschedule / Cancel | "The patient gets a confirmation with secure links. No login needed, and nobody can guess another patient's link." |
| 60–75 s | Click **Cancel** on an existing booking → page "Cancelled". Gmail: "Slot open" offer to a waitlist patient | "When someone cancels, the slot is offered to the waitlist within seconds." |
| 75–85 s | Click **Claim** in the offer → "It's yours". Click again from a second offer → "Someone was faster" | "First click wins. The second patient gets a polite page, not a double booking." |
| 85–100 s | Telegram: "ATTENDANCE?" with Attended / No-show → tap No-show; Gmail: "We missed you" | "After each visit staff mark attendance with one tap. A no-show gets a kind rebook email, and after two the clinic's deposit rule kicks in. That's a rule, not AI." |
| 100–115 s | Telegram: weekly report (no-show rate, revenue lost, slots refilled) | "Every Monday the owner sees the no-show rate and the money it cost. Every number comes from the sheet, so it can be checked." |
| 115–120 s | n8n canvas overview | "Seven n8n workflows, Google Sheets, Calendar, Gmail, Telegram and Gemini's free tier. Built and tested with fictional data." |

## Before recording
- Run 03c once manually (with `RUN_AT` set to a time after a booked visit) so an "ATTENDANCE?" card is ready.
- Make sure a waitlist patient matches the slot you will cancel (same provider type, weekday and time window).
- Clear old TEST emails in Gmail so the new ones are easy to see.
- Hide your real email address and bot token. Show only fictional patients.
