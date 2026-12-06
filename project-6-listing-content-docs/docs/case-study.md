# Case study: Listing Content & Document Processing

**Practice project, fictional brokerage (Lunhaw Realty, Cebu). Built and tested 4–5 Dec 2026 on an n8n Cloud trial. ₱0 budget.**

## Summary
A small brokerage loses time in two places: writing marketing copy for every listing, and retyping signed offers. I built a system in eight n8n workflows and eight SQL files that does both jobs:
- **Listings:** turns a short agent form into a checked content pack and a PDF flyer, gets the broker's approval in Telegram, and publishes.
- **Documents:** reads offer and reservation PDFs (typed or scanned), checks them against the database, and sends them to a human review page.

The AI only drafts and reads. Code checks every number, and a person approves anything public and any extracted document.

## What I measured
| Measure | Result | How it was measured |
|---|---|---|
| AI field accuracy on documents | **41 of 43 fields correct (95.3%)** | `field_accuracy`: AI value vs. the value a human approved, 5 documents |
| Guardrail catches | Wrong floor area, missing price, banned phrase, AI outage: all caught before the broker saw the copy | Engine runs #224–#227 |
| Duplicate protection | Same form submission → no second AI call. Same PDF bytes → no second read | #228, #246 |
| Prompt injection in a PDF | 0 fields changed. The document was flagged, not approved | DOC-5014 |
| Lab health | 199 real runs from 7 days, 3 real failures found (an earlier project), 2 quiet published workflows | 06o #257 |

## Test log
| Runs | Test | Result |
|---|---|---|
| #219–#221 | Setup check: Drive folders, Slides template, samples, PDF text + vision read, channel post | 8/8 after 2 fixes (see bugs 1–2) |
| #222 | Clean condo listing with a phone number in the notes | Passed on try 1; phone number removed before the AI |
| #223–#224 | Wrong sqm injected on try 1 | Bug 3 found, then fixed: caught + retry fixed it (and a real missing-price miss) |
| #225 | Banned phrase on every try | `needs_human` after 2 tries + alert |
| #226–#227 | AI down (model that does not exist) | Bug 4 found, then fixed: alert delivered |
| #228–#230 | Duplicate, bad input (6 reasons), form payload | All correct |
| #231–#234 | New listing → Request changes → v2 → Approve | Flyer, channel post, test email, `published` |
| #235–#236 | No answer, timeout 1 min | `needs_human` + alert |
| #237–#242 | Second approval; revision limit at 1 | Published; then stopped at v4 with a clear reason (after bug 5) |
| #243–#246 | 7 sample PDFs + 1 re-sent copy | 8/8 after bug 6 |
| #247–#254 | Review page: pre-fill, approve, correct, reject, unknown listing, reservation, re-submit, competing offer | 8/8 (bug 7 fixed before the run) |
| #255 | Weekly report on real data | Correct after bug 8 |
| #256–#257 | Ops Monitor on a real 7-day snapshot, run twice | Correct after bug 9 |

## Bugs found by testing (and fixed)
1. **Slides object IDs must be at least 5 characters.** `cta` was refused, so I renamed the IDs to `lr_cta` and similar.
2. **Gemini said "Bad request" on PDFs from GitHub.** Raw GitHub serves PDFs as `application/octet-stream`. Fix: set the MIME type to `application/pdf` before the document read.
3. **A stale node reference.** After I merged two guardrail nodes into one, the code still called the old node name. n8n's rename does not update `$('Old name')` inside Code nodes.
4. **The alert failed when the AI failed.** Telegram's default Markdown broke on the underscore in `ai_unavailable`. Fix: HTML mode + escaping. The same bug came back in the duplicate alert in 06p, with the same fix.
5. **The revision limit counted the wrong versions.** It counted AI-failure versions as broker revisions. It now counts only broker "changes" versions since the last publish.
6. **The Crypto node drops the file.** The hash step removed the PDF binary. Fix: take the binary from the download node.
7. **A whole branch would have failed on save.** The `doc_type` check did not allow `government_id`, so the "reject ID documents" path would have failed. Found while reading the schema for 6.6.
8. **The weekly report repeated stuck items.** It listed every stuck version of a listing. Now it shows only the latest one.
9. **Ops Monitor windows and failures.** A 7-day window on an old snapshot came back empty, and the failures list mixed test and live runs. The window is now anchored to the snapshot time, and the list shows live runs only. Execution IDs get an instance prefix, so a move to self-hosted n8n can't collide with old IDs.

## Findings that changed the design
- **The model's confidence was useless.** Gemini reported 1.0 for every field, including the wrong ones. So accuracy is measured from human corrections (`field_accuracy`).
- **Gemini often dropped the price** from portal text. The "price must be shown" guardrail catches it, and the retry fixes it.
- **The n8n Cloud trial locks the public API.** So the Ops Monitor has two inputs: the API (the real design, for self-hosting) and a JSON snapshot of real runs taken through the n8n MCP connection.

## Not tested yet
- A full live run on a phone by a second person: public form → approve in Telegram → channel post, and a PDF dropped into Drive → review link → approve.
- The 06o API path (needs an n8n API key, so it waits for the self-hosted move).
- Real portal or Facebook publishing. The demo publishes to a private Telegram channel.
- Load: tested with one listing or document at a time.

## What I would add for a real client
A retention rule for document personal data, GHL or CRM sync for "offer received", portal API publishing, and a broker dashboard on `field_accuracy` to decide which document fields can skip review.
