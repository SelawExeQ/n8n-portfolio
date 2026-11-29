# Post-Job Revenue Engine (n8n)

> **Practice project with fictional data.** The client is made up: "CoolBreeze Aircon Services", a small aircon cleaning and repair business in Cebu, Philippines. It is the same brand as [Project #1](../project-1-speed-to-lead/README.md), so the two systems tell one story: **lead → job → invoice → review → repeat job**.

## The business problem
Project #1 makes sure the business **gets** the job. This project makes sure it **earns everything the job is worth**. After a job, small service businesses lose money in four places:

| Leak | What usually happens | Cost |
|---|---|---|
| Slow invoice | Typed by hand days later, or forgotten | Late payment, cash-flow gaps |
| No review request | Nobody asks a happy customer for a Google review | Fewer new leads from Google Maps |
| Unhappy customer not caught | The complaint becomes a public 1-star review | Damaged reputation |
| No repeat business | Aircon needs cleaning every 3–4 months, but nobody reminds the customer | The easiest sale goes to a competitor |

## What the system does
1. **Technician submits a "Job Completed" form** (02b) → secured webhook (header secret).
2. **Validates** every field (and collects *all* errors), and **blocks duplicates** on `job_id`, so the same job never gets a second invoice.
3. **Prices come only from the `price_list` tab.** The form sends item codes and quantities, never prices. Unknown or inactive items → 422.
4. **Upserts the customer** (`customer_id` = SHA-256 of email + phone): job count and lifetime value.
5. **Invoice PDF**: Google Docs template → copy → fill 15 placeholders → export PDF → save to Drive → **email it with the PDF attached**.
6. **Feedback request** after a delay, using an n8n form that belongs to this execution (`$execution.resumeFormUrl`, with a signed link).
7. **Gemini reads the comment** (English or Bisaya) and returns JSON: sentiment, complaint yes/no, topics, summary, confidence.
   - **Rating 1–3 → recovery, always.** The AI cannot overrule a low rating.
   - **AI unsure or failed → `needs_review`.** A possibly-unhappy customer is never asked for a public review.
8. **Happy → "please leave a Google review" email.**
9. **Unhappy → Gemini drafts an apology** → a guardrail blocks money promises → **Telegram to the owner with ✅ / ✋ buttons (double confirm)**. The apology is sent only after the owner approves. Decline or 30-minute timeout → "please call them".
10. **Reactivation campaign** (02c): customers 90+ days since their last job, not opted out, not contacted in 30 days → personalized reminder emails in **batches with a pause** → Telegram summary.
11. **Weekly revenue report** (02d): jobs, PHP invoiced, unpaid and overdue invoices, average rating, top complaint topics, open complaints → Telegram. **No AI**, so every number can be checked in the sheet.
12. **One email sub-workflow** (02s) sends every customer email and holds the single **TEST_MODE** switch.

## Architecture
```mermaid
flowchart LR
  T[02b Technician form] -->|POST + secret header| W[Webhook]
  W --> V{Valid?} -- no --> V1[400 + log]
  V -- yes --> D{job_id exists?} -- yes --> D1[200 duplicate]
  D -- no --> P[Price from price_list] --> P2{All items OK?} -- no --> P3[422]
  P2 -- yes --> S[(jobs + customers)] --> R[200 to caller]
  R --> I[Docs template → PDF → Drive] --> E1[Invoice email via 02s]
  E1 --> F[Wait → feedback email → Wait for form]
  F -- no answer --> F0[feedback_no_response]
  F -- answer --> G[Gemini sentiment JSON → validate]
  G -- positive --> RV[Review request email]
  G -- recovery / needs_review --> A[Gemini apology draft → guardrail]
  A --> TG[Telegram: owner approves?]
  TG -- ✅ --> AP[Apology email]
  TG -- ✋ / timeout --> CALL[Telegram: please call them]
  C[02c Daily 9 AM] --> C1[Due customers → batches → reminder emails] --> C2[Telegram summary]
  WK[02d Monday 8 AM] --> WK1[Read sheets → numbers → Telegram]
  X[Any production failure] -.-> Z[00 Global Error Handler]
```

| Workflow file | Purpose | Nodes |
|---|---|---|
| `workflows/02-coolbreeze-post-job-revenue-engine.json` | Main engine: intake → invoice → feedback → AI → review / apology | 62 |
| `workflows/02s-coolbreeze-send-customer-email.json` | Sub-workflow: every customer email, TEST_MODE, logging | 9 |
| `workflows/02b-coolbreeze-job-completed-form.json` | Technician form → engine (the secret stays in an n8n credential) | 4 |
| `workflows/02c-coolbreeze-reactivation-campaign.json` | 90-day reactivation, batched | 18 |
| `workflows/02d-coolbreeze-weekly-revenue-report.json` | Weekly numbers to Telegram | 10 |
| `../project-1-speed-to-lead/workflows/00-global-error-handler.json` | Shared error workflow | 6 |

## Results from tests (n8n Cloud, 2026-11-28)
| Metric | Result |
|---|---|
| Job submitted → invoice PDF in the inbox | **~23 s** (PDF 53.8 kB, all 15 placeholders filled) |
| Webhook answer to the caller | ~3 s. The PDF work runs after the reply. |
| Same job sent twice | 200 duplicate, no second invoice |
| Bad payload | 400 with 7 reasons, all in one reply |
| Wrong or missing secret | **403**, no execution created |
| Hidden complaint: 4★ "Okay ra ang serbisyo pero nag-leak gihapon…" (Bisaya) | Gemini: `is_complaint: true`, conf 0.95 → recovery, **not** a review request |
| Gemini failure (model forced to fail) | `needs_review` → the owner decides. No review request was sent to a 5★ customer. |
| Owner approval: approve / decline / no answer in 30 min | ✅ apology sent / ✋ nothing sent / ⏰ "please call them today" |
| Reactivation | 2 of 10 customers due, each skip explained (opted out, contacted 13 days ago, only 74 days…). Second run: "Nothing to send today" (cooldown works). |
| Weekly report | Numbers checked by hand against the sheet: 8 jobs, PHP 15,300.00, 1 overdue, avg rating 4.3 |
| Cost | ₱0: n8n Cloud trial, Google Workspace free tools, Telegram, Gemini Flash-Lite free tier |

Full test log and bugs found: [`docs/case-study.md`](docs/case-study.md).

## Design decisions
- **Prices never come from the form or the AI.** Only `price_list` sets prices, and inactive items are rejected.
- **The AI only classifies and drafts.** Business rules decide the route. Every AI answer is checked against allowed values, and anything odd goes to `needs_review`.
- **Human in the loop for apologies.** The AI draft is shown to the owner, and nothing is sent without a double-confirmed ✅.
- **Guardrails on AI text:** apology drafts that mention refund / free / discount / PHP / peso / compensation / guarantee, or that are too long, are replaced by a safe template. Reminder openings that mention price, promo, health and similar words fall back to a template.
- **Prompt-injection safety:** customer text is wrapped in `<feedback>` / `<job>` / `<customer>` tags and treated as data.
- **One TEST_MODE switch** in 02s. While it is on, every customer email goes to the operator's own inbox, with `[TEST to …]` in the subject.
- **Respond first, then work.** The webhook answers before the PDF, AI and Telegram steps, so the form never times out.
- **One execution per job** for the feedback form (Wait → On Form Submitted), so no lookup is needed when the answer comes back.
- **Rate limiting** in the campaign: batches of 2, then a 10-second wait, max 50 per run.
- **Respect opt-outs** and a 30-day cooldown. Every reminder has a "reply STOP" line.

## How to import
1. Import `00-global-error-handler.json` from Project #1 first, then `02s`, `02`, `02b`, `02c`, `02d`.
2. Create the credentials and select them in the nodes:
   - Google Sheets, Gmail, Google Docs and Google Drive (OAuth2)
   - Telegram API
   - Google Gemini (PaLM) API
   - **Header Auth** (`X-CoolBreeze-Jobs-Secret`, with your own random value)
3. Replace the placeholders:
   - `YOUR_GOOGLE_SHEET_ID`, `YOUR_INVOICE_TEMPLATE_DOC_ID`, `YOUR_INVOICES_FOLDER_ID`
   - `YOUR_TELEGRAM_CHAT_ID`, `YOUR-INSTANCE.app.n8n.cloud`
   - `SEND_EMAIL_SUBWORKFLOW_ID` (the ID of your imported 02s)
4. Build the sheet and the invoice template from [`docs/data-schema.md`](docs/data-schema.md).
5. For each workflow, open **Settings → Error Workflow** and select `00 - Global Error Handler`.
6. Test with [`samples/`](samples/) while `TEST_MODE = true`.

## Security and privacy
- No secrets in this repo. The sheet, doc, folder, chat, workflow and credential IDs are replaced with placeholders.
- The webhook needs a secret header. The technician form calls it from the server side, so the secret never reaches the browser.
- Before real use:
  - rotate the secret and add Basic Auth to the technician form
  - set production timeouts (feedback 3 days, approval 4 hours)
  - save minimal execution data, because executions contain customer details
  - turn `TEST_MODE` off only on purpose

## Not in scope (possible upgrades)
- Online payment links (PayMongo / Xendit, which charge per transaction)
- SMS reminders (paid gateway)
- A real Google Business Profile review link (a placeholder URL is used)
- BIR-compliant sequential invoice numbers (uses the execution ID now; a counter row would fix it)
