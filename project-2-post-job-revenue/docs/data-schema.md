# Data schema (Google Sheets, one spreadsheet, time zone Asia/Manila)

| Tab | One row per | Key | Written by |
|---|---|---|---|
| `jobs` | completed job | `job_id` (unique, duplicate guard) | 02 engine |
| `customers` | customer | `customer_id` = `CUST-` + first 8 hex of SHA-256(`email|phone`) | 02 engine (upsert), 02c (last_reactivation_at) |
| `price_list` | billable item | `item_code` | the owner (the **only** source of prices) |
| `feedback` | feedback answer | `feedback_id` = `FB-<job_id>` | 02 engine |
| `campaign_log` | reminder email | `campaign_log_id` = `CMP-yyyyMMdd-<customer_id>` | 02c |
| `run_log` | event | `run_id` | all workflows |

## Columns
**jobs**: `job_id | received_at | service_date | customer_id | customer_name | customer_email | customer_phone | city | technician | line_items | subtotal_php | discount_php | total_php | invoice_no | invoice_pdf_url | invoiced_at | payment_status | paid_at | status | feedback_requested_at | rating | sentiment_route | review_requested_at | recovery_sent_at | source_lead_id | notes`

`status` pipeline: `completed → invoiced → feedback_requested → reviewed_positive | recovery_open → recovery_sent`. Side paths: `feedback_no_response`, `needs_review`.
`payment_status`: `unpaid | paid | overdue`, set by the owner.
`source_lead_id` can link back to Project #1's `leads.lead_id`.

**customers**: `customer_id | name | email | phone | city | first_job_at | last_job_at | total_jobs | lifetime_value_php | last_reactivation_at | opted_out | notes`

**price_list**: `item_code | description | unit | unit_price_php | active`

**feedback**: `feedback_id | job_id | submitted_at | rating | comment | ai_sentiment | ai_is_complaint | ai_topics | ai_summary | ai_confidence | route | owner_action | owner_action_at`

**campaign_log**: `campaign_log_id | sent_at | campaign | customer_id | last_job_id | email_to | subject | status | details`

**run_log**: `run_id | timestamp | workflow | execution_id | job_id | event | status | duration_ms | details`

Errors go to `error_log`, which belongs to the shared `00 - Global Error Handler` from Project #1.

## Invoice template (Google Docs)
Placeholders: `{{invoice_no}} {{invoice_date}} {{job_id}} {{service_date}} {{technician}} {{customer_name}} {{customer_city}} {{customer_email}} {{customer_phone}} {{line_items}} {{subtotal}} {{discount}} {{total}} {{due_date}} {{next_service_date}}`

Flow: Drive **Copy** template → Docs **Replace All Text** (15×) → Drive **Download** as PDF → Drive **Upload** to `Invoices (generated)` → the PDF binary is attached to the email. The template itself is never edited.

## Gemini output contracts (validated in Code nodes)
Sentiment: `{"sentiment":"positive|neutral|negative","is_complaint":true,"topics":["leak","quality"],"summary":"one sentence","confidence":0.95}`
Apology draft: `{"subject":"…","body":"…"}`
Reactivation opening: `{"opening":"…"}`
Allowed topics: `punctuality, cleanliness, quality, price, attitude, communication, cooling, leak, noise, other`.
