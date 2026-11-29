# Case study: Post-Job Revenue Engine

**Type:** practice project, fictional business and data. Not client work.
**Built with:** n8n Cloud 2.49.7, Google Sheets / Docs / Drive, Gmail, Telegram Bot API, Google Gemini 3.5 Flash-Lite (free tier).
**Built and tested:** 2026-11-28.

## 1. Problem
A 3-technician aircon business (~60 jobs a month) sends invoices late, never asks for reviews, finds out about unhappy customers only from public reviews, and forgets to remind past customers about their next cleaning.

## 2. Solution in one sentence
The technician taps "Job done" on a form. Within about 23 seconds the customer has a PDF invoice. A few minutes later they get a feedback form. Happy customers are asked for a Google review. Unhappy ones reach the owner privately, with an AI-drafted apology he approves on Telegram. 90 days later the customer gets a "time for your next cleaning" reminder.

## 3. Test log
| # | Test | Execution | Result |
|---|---|---|---|
| A | Valid job | #27 | ✅ INV-20261128-27, PHP 4,800.00, PDF emailed, customer LTV 3,000 → 7,800, 23.4 s |
| B | Duplicate job_id | #29 | ✅ 200 duplicate, no new row, no email |
| C | Bad payload | #30 | ✅ 400, 7 reasons |
| D | Inactive + unknown item | #31 | ✅ 422, nothing saved |
| E | Wrong / missing secret | (none) | ✅ 403, no execution |
| F | 5★ happy | #44 | ✅ positive, conf 0.95 → review request |
| G | 4★ Bisaya hidden complaint, owner approves | #51 | ✅ complaint detected → AI apology passed the guardrail → sent after ✅ |
| H | No feedback in 60 min | #38, #39 | ✅ `feedback_no_response`, nothing else sent |
| I | Gemini fails | #60 | ✅ `needs_review`, owner asked, no review request |
| J | Owner declines | #60 | ✅ no apology sent (follow-up message bug found, see below) |
| K | Owner doesn't answer in 30 min | #64 | ✅ "No decision in 30 min… Please call them today" |
| L | Live technician form → published engine | #63 → #64 | ✅ invoice + feedback + 2★ "still noisy" → AI: negative, topics noise + quality |
| M | Reactivation | #55, #59 | ✅ 2 due emailed, 8 skipped with reasons. Rerun: nothing due, cooldown works. |
| N | Weekly report | #58 | ✅ every number checked by hand against the sheet |

About 41 executions were used for the whole build and test (sub-workflow runs included).

## 4. Bugs found and fixed
| Symptom | Cause | Fix |
|---|---|---|
| Run stopped at Save Feedback: "`columns.schema` is required" | Google Sheets **Append** with manual mapping needs the column schema (Update does not) | Added the schema to all 5 append nodes |
| Telegram 400 "can't parse entities" on the approval message | Telegram parses the message as Markdown; an `_` or `*` in AI or customer text had no closing pair | Strip `_ * [ ] < > ~ | #` from any text that contains data |
| Same 400 error on the "please call them" message | The bot's *own* word `recovery_open` contains an underscore | Same strip, applied to every Telegram text. Lesson: even your own constants count. |
| Owner got no message when nobody was due for reactivation | The Code node returned 0 items, so the rest of the flow never ran | Return one "nothing due" item + an If node, so the owner always gets a summary |
| Email arrived without the PDF | Drive Upload does not pass the binary on | Re-attach the binary from the Download node in a Code node |
| Phones saved as `639171234567` | Sheets treats `+` as a math sign | Cell Format → **Use Raw** |

## 5. What I would add for a real client
- A payment link on the invoice, with an automatic `paid` status from the payment webhook
- Sequential invoice numbers from a counter row, if the client needs them for tax
- A real Google review link
- SMS for customers who don't read email
- A customer portal or a CRM (for example GoHighLevel) in place of the sheet when job volume grows

## 6. Skills shown
Webhook security (header auth), input validation, idempotency, document generation (Docs → PDF), sub-workflows, Wait / form resume inside an execution, AI structured output with validation and fallbacks, prompt-injection defense, human-in-the-loop approval, batching and rate limiting, scheduling, error workflows, logging, test design.
