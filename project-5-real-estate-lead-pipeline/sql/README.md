# SQL: run in this order

All objects live in the `realty` schema. Every file uses `create … if not exists` or `create or replace`, so it is safe to re-run.

| File | What it adds |
|---|---|
| `01-schema.sql` | 12 tables (agents, listings, scoring_rules, nurture_sequences, leads, inquiries, assignments, nurture_queue, link_tokens, lead_events, message_log, run_log), indexes, Row Level Security |
| `02-role.sql` | Least-privilege login `n8n_lunhaw` (replace `<PASSWORD>`) + RLS policies |
| `03-seed.sql` | 4 fictional agents, fictional Cebu listings, scoring rules v1, nurture sequences warm_v1 and cold_v1 |
| `04-upsert-lead.sql` | `upsert_lead(jsonb)`: idempotency, dedupe by email or phone, row locks, conflict flag |
| `05-score-lead.sql` | `score_lead(…)`: rules from `scoring_rules`, AI fills gaps only, reasons, tier |
| `06-assign.sql` | Round-robin `assign_next_agent`, `lead_card`, `offer_lead`, `record_offer`, `escalate_lead` |
| `07-nurture-tracker.sql` | `enroll_nurture`, `match_listings`, `nurture_batch`, `finish_nurture_step`, first `track_click` |
| `08-scanner-safe-replies.sql` | `track_click` with confirm step + scanner filter, `record_reply` |
| `09-weekly-digest.sql` | `weekly_digest(days)` |
| `10-identity-mismatch.sql` | Fix found in the live test: a phone-only match with a different email no longer overwrites the existing lead. Replaces `upsert_lead` and `weekly_digest` |

Later files replace functions from earlier ones on purpose: the history shows what changed after each test.
