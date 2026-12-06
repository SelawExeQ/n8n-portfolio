# SQL: run in this order

Run Project #5's [`sql/`](../../project-5-real-estate-lead-pipeline/sql/README.md) first. It creates the `realty` schema, the `n8n_lunhaw` role, the listings and the leads. Every file below uses `if not exists`, `on conflict` or `create or replace`, so it is safe to re-run.

| File | What it adds |
|---|---|
| `11-content-docs-schema.sql` | Tables `content_rules`, `app_settings`, `listing_content` (versions), `documents` (DOC-5001+), `field_accuracy`, `deal_events`, `ops_runs`. New columns on `listings`: photo, features, agent, content status. Grants and RLS |
| `12-content-docs-seed.sql` | Brand rules v1 (21 rows: tone, style, banned phrases, channel limits, disclaimer), document policies, listing features and agents |
| `13-content-engine.sql` | `start_content_job(jsonb)`: idempotent by submission ID, new listing code, next version, facts + active rules. `finish_content_job(…)`: save the pack, the guardrail report and the status |
| `14-content-approval.sql` | `content_job(id)`: everything 06a needs in one call, with `revisions_used`. `set_content_status(…)`: refuses to change published or superseded versions |
| `15-document-processor.sql` | `register_document(jsonb)`: SHA-256 dedupe. `doc_context(…)`: listing + lead match + policies. `save_extraction(…)` |
| `16-document-review.sql` | `doc_review(token)` and `review_document(jsonb)`: final record, `field_accuracy` rows, listing *under offer* or *reserved*, lead status, deal events, one-time link |
| `17-weekly-report.sql` | `content_docs_weekly(days)`: read-only numbers for 06r |
| `18-ops-monitor.sql` | `save_ops_runs(runs, published, days, source)`: idempotent upsert of n8n executions + health summary for 06o |

Later files replace functions from earlier ones on purpose: the history shows what changed after each test.
