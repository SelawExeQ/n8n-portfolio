# Case study: Patient Intake & No-Show Prevention

**Type:** practice project, fictional clinic and data. Not client work.
**Built with:** n8n Cloud 2.49.7, Google Sheets, Google Calendar, Gmail, Telegram Bot API, Google Gemini 3.5 Flash-Lite (free tier).
**Built and tested:** 29 Nov – 2 Dec 2026.

## 1. Problem
A small skin clinic (1 dermatologist, 2 aestheticians, about 25 visits a day) takes bookings through chat messages, retypes them by hand, sometimes books a risky treatment without noticing a pregnancy or a medicine, loses slots to no-shows, and has no time to call the waitlist when someone cancels.

## 2. Solution in one sentence
A patient books on a form or through the clinic's website; AI pulls safety details out of the note; staff approve with one tap in Telegram; the patient can confirm, move or cancel from the email; freed slots go to the waitlist automatically (first click wins); reminders and attendance taps keep no-shows low; and the owner gets a weekly no-show report.

## 3. Test log
Numbers are n8n execution IDs on the trial instance. All data is fictional. TEST_MODE was on for every run.

### Intake (03)
| # | Test | Result |
|---|---|---|
| 68 | "Not sure" + Bisaya note: dark spots, *buntis 4 months*, tretinoin, lidocaine allergy | ✅ `LASER-PIGMENT` (conf 0.8), flags `pregnant_or_breastfeeding` + `photosensitizing_medication`, allergy captured, doctor slot held, 200 JSON |
| 69 | Same patient + date again, through the other door | ✅ `duplicate_skipped`, no second hold |
| 70 | Bad payload (7 problems) | ✅ 400 listing all 7 errors, only `run_log` written |
| 71 | Basic Facial on a full Saturday | ✅ waitlisted |
| 72 | Repeat no-show patient with a different phone/email format | ✅ same `patient_id`, history kept, "deposit required by policy" in the review reason |

### Staff approval and booking (03 + 03s)
| # | Test | Result |
|---|---|---|
| 73 | Approve | ✅ Calendar event, slot booked, confirmation email with 3 links, "BOOKED" to staff |
| 74 | Decline | ✅ slot freed, appointment declined, polite follow-up email |
| 75 | Waitlisted request | ✅ waitlist email, no staff card |
| 108 | Staff never tap (30 min) | ✅ decision = timeout, request stays pending review, hold expires on its own. ⚠️ Bug 3 found in the alert |
| 109 | Approve after the slot was given away | ✅ no double booking: `needs_review` + "NOT BOOKED … please call". ⚠️ Bug 1 found in the log step |

### Patient links and waitlist (03r + 03w)
| # | Test | Result |
|---|---|---|
| 79–81 | Confirm → Reschedule page (8 times) → pick a new time | ✅ new slot booked first, old freed, Calendar event moved, email, old slot offered to the waitlist |
| 85 | Cancel | ✅ slot open, offers to 3 waitlist patients (oldest first) |
| 89 / 91 | Two patients claim the same offer | ✅ first wins (Calendar + booking), second sees "someone was faster" and stays on the waitlist |
| 92 | Fake token | ✅ 400, nothing read |
| 98 | Claim by a waitlist patient with no appointment row | ✅ new appointment created |
| 110 | Offer clicked after 12 h | ✅ 409 "offer has expired", back to waiting |
| 111 | Cancel less than 2 h before | ✅ 409 "please call us", nothing changed |
| 112 | Pick a time someone else holds | ✅ 409 "not available", old booking kept |

### Reminders, attendance, report (03c + 03d)
| # | Test | Result |
|---|---|---|
| 100 | Dispatcher at a simulated "Mon 12:00" | ✅ 24 h + 2 h reminders in **one** 03s call with 2 emails; 2 expired holds released |
| 102 | Dispatcher at "Tue 15:30" | ✅ 3 attendance questions with buttons |
| 103 / 105 / 106 | No-show tap / Attended tap / same button again | ✅ count 2 → `deposit_required`, kind email / attended / "already recorded, nothing changed" |
| 113 → 114 | Expired hold → waitlist (added in 3.7) | ✅ slot reopened and offered to a waitlist patient |
| 97 / 107 | Weekly reports | ✅ matched the hand count (8 booked, 5 attended, 2 no-shows, 28.6%, PHP 5,300 lost, 1 refilled) |

### Live checks on the published URLs
| Test | Result |
|---|---|
| API with a wrong secret / no secret | ✅ 403, no execution |
| Fake link token in a browser | ✅ 400 page |
| Reschedule page in a browser | ✅ 200, 8 time links |
| Public form in Chrome (#123 → #124) | ✅ thank-you page, engine held a slot, Telegram card (after Bug 2 was fixed) |

## 4. Bugs found and fixed
1. **A log step crashed after "slot lost" (#109).** The log expression read the Calendar node, which never runs on that path. Fix: check `$('Node').isExecuted` before reading a node from another branch.
2. **The public form returned HTTP 500 once published.** n8n does not allow a Form Trigger in a workflow that also has a Respond to Webhook node, and manual test runs don't check this. Fix: the form moved to its own small workflow (03b) that posts to the engine's secured API. Lesson: always test the published URL.
3. **The "NO DECISION" Telegram alert failed (#108).** The text contained `pending_review`, and Telegram read `_` as Markdown. Fix: all staff messages strip `_ * [ ]` and backticks.

Also fixed during the build: the message sub-workflow only sent the first email when called with several (a Code node ran once per item after a 1-item Gmail profile step). It now loops over all items, verified in #100.

## 5. Not tested (honest list)
- Two patients picking the same new time **in the same second**. The second re-check is reviewed only.
- The schedules themselves (every 30 min, Monday 8 AM). All dispatcher and report runs were manual to save trial executions.
- Fix 3 has not been re-run (another 30-minute wait). The same strip pattern works in the other workflows.
- A Gemini outage during intake. The fallback (`needs_review`) was tested in Project #2, not here.
- TEST_MODE off with real patient emails (never for this demo).

## 6. What I would change for a real clinic
- Move `slots` to Postgres (for example Supabase) for real row locking.
- Use a paid Gemini tier (no training on clinic data) and save minimal execution data.
- Add SMS or Viber reminders through 03s, and a deposit payment link for patients with `deposit_required`.
- Set the approval timeout to 4 hours and turn on the schedules.
