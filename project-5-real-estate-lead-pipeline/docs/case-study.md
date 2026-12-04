# Case study: Lunhaw Realty lead pipeline

**Practice project, fictional data, not client work.** Built and tested on n8n Cloud with Supabase Postgres, 3–4 Dec 2026, in about 60 executions.

## 1. Goal
A small Cebu brokerage loses buyers in three ways: slow first response, duplicate or forgotten leads, and no follow-up for people who aren't ready yet. The pipeline should:
- answer every inquiry within seconds,
- put a ready buyer in front of an agent within minutes, with a deadline,
- keep "later" buyers warm with useful emails until they are ready,
- show the broker each week what happened.

These are design goals. The test results below come from fictional test leads, not from a real business.

## 2. How a lead moves
1. **Intake (05, 05b, 05m).** Three sources become one shape. Validation rejects leads with no contact (400), honeypot spam gets a quiet 200, contact details are masked before any AI step.
2. **Save (SQL `upsert_lead`).** Idempotent by `source_event_id`, dedupe by email or phone with row locks, conflict flag.
3. **Understand (Gemini).** The masked message → strict JSON → code keeps allowed values only.
4. **Score (SQL `score_lead`).** Points from a rules table, with reasons. Hot ≥ 70, Warm 40–69, Cold < 40.
5. **Route (05a).** Hot: Telegram offer with a 5-minute deadline and up to 3 agents, then the broker. Warm: agent note. Cold: assigned quietly.
6. **Acknowledge (05s).** Template email with database facts only. TEST_MODE sends it to the test inbox.
7. **Nurture (05n → 05s).** Day 2/5/10 (Warm) or 3/14/30 (Cold), with matched listings and tracked links. Stops on unsubscribe, agent working the lead, Hot, no email or no consent.
8. **Engage (05t, 05r).** Views, viewing requests and replies add points and re-score. A lead who becomes Hot goes to an agent.
9. **Report (05d).** Monday digest from one SQL function.

## 3. Test log
| Run | Test | Result |
|---|---|---|
| #164 | Website lead, UAE (OFW) phone, listing code | ✅ New lead, listing found, `example.com` null MX detected, contacts masked in the message |
| #165 | Same event again | ✅ `duplicate_ignored` |
| #166 | Facebook lead, same email in capitals | ✅ Merged by email |
| #167 | No contact, no consent | ✅ 400 with 2 errors |
| #168 | Honeypot filled | ✅ 200, nothing saved |
| #169 | Portal email, disposable address | ✅ Flagged disposable, network hint, no consent |
| #170–171 | Same phone twice, 45 ms apart | ✅ 1 lead, 2 inquiries (row lock) |
| #172 | Email of one lead + phone of another | ✅ Merged by email, `needs_review` |
| #173 | Bisaya OFW, "cash, around 6M, inig uli nako next month" | ✅ **Hot 74** |
| #174 | Tagalog "tumitingin lang po, baka next year" | ✅ **Cold 9** |
| #175 | Prompt injection asking for score 100 | ✅ All AI fields unknown, **Cold 19** |
| #176 | Gemini broken on purpose | ✅ Saved and scored from form answers (Warm 67), `needs_review` |
| #177–178 | Portal email: good + changed format | ✅ Parsed → **Hot 80**; changed format → Telegram alert |
| #179–181 | Warm lead | ✅ Assigned to the matching agent, note + ack email |
| #182–184 | Hot lead, SLA 1 min, nobody taps | ✅ 3 timeouts → broker alert, lead `needs_review` |
| #185–187 | Hot lead, real tap | ✅ Offer 3 accepted in 3.3 min → contact card |
| #188–189 | Nurture enrolment + send | ✅ 4 eligible leads, 4 emails with matched listings |
| #194–199 | View, Book a viewing, repeat, unsubscribe, fake token, Hot without agent | ✅ +5 / +20 → Hot 86 + alert; no double count; unsubscribed; "not valid" page; 05a offer loop |
| #201 | Nurture after stop rules | ✅ 0 emails |
| #202–204 | Scanner-safe links | ✅ GET shows confirm only; POST counts; view within 60 s ignored |
| #205 | Reply detection | ✅ +10, Hot alert; stranger ignored; duplicate message counted once |
| #206–210 | Real taps in Gmail on the published tracker | ✅ 3 views +15; Not interested → confirm → unsubscribed, agent status kept |
| #211 | Weekly digest | ✅ Telegram + email, numbers checked against SQL |
| #212 | **Live public form, new person** | ❌ Bug (section 4) |
| #215 | Same test after the fix | ✅ New lead, Cold 36, auto-assigned, ack email |

## 4. Bugs found (and what they taught)
| # | Found by | Bug | Fix |
|---|---|---|---|
| 1 | Setup check | Postgres SSL "self-signed certificate in chain" | Add the Supabase root CA to the credential instead of disabling checks |
| 2 | Dedupe test | A later Facebook lead with a nickname overwrote the typed name | Keep the first name seen |
| 3 | AI test | "next month" became "within 30 days" (too Hot) | Tighter timeline rules in the prompt + examples in Bisaya |
| 4 | Nurture test | A ₱6.8M listing was suggested to a ₱3–5M buyer | Listings must be ≤ 130% of the budget maximum |
| 5 | Review | Email security scanners open every link, so they would unsubscribe people and fake viewing requests | Confirm page (POST) for strong actions; ignore views within 60 s |
| 6 | **Live end-to-end test** | A new person typed a phone that already belonged to a Hot lead. "Same phone = same person" merged them, overwrote the Hot lead's answers, and dropped her from **Hot 74 to Cold 39** | If only the phone matches and the stored email is different, keep the old answers, attach the inquiry, flag for review. Same email + new phone still merges normally |

**Bug 6 in plain words:** in the Philippines, families often share one phone, and prepaid SIMs get recycled. A rule that looks safe in a unit test ("dedupe by email or phone") can silently lose a ready buyer in real life. It was only found because the test went through the real public form with realistic data.

## 5. Not tested yet (honest list)
- The Monday schedule and the daily nurture schedule firing on their own (both run manually in the trial).
- Real agents with their own Telegram chats (TEST_MODE sends everything to one chat).
- A real Facebook Lead Ads connection (simulated with the same payload shape).
- Load: many leads per minute, Gmail sending limits.
- Sending flagged (identity-mismatch) leads straight to the broker instead of normal assignment.

## 6. What I would do for a real client
1. Turn TEST_MODE off one workflow at a time, starting with acknowledgement emails to a small group.
2. Connect Facebook Lead Ads through Meta's webhook and the brokerage's real portal emails.
3. Move nurture sending to a proper email service (SPF/DKIM, bounce handling).
4. Add a data retention rule and an access review for the database.
