# Evaluation set (12 cases)

Import `eval-set.csv` into a Google Sheet tab named **`eval_set`**, then add these result columns (04e fills them): `actual_reply`, `tools_used`, `score`, `notes`, `checks_failed`, `run_label`.
Create a second tab **`eval_runs`** with headers: `run_label, run_at, model, case_id, category, language, passed, score, checks_failed, route, tools_used, latency_ms, actual_reply`.

| Column | Meaning |
|---|---|
| `expected_tool` | Tool the agent must use. `a|b` = either is fine. `none` = must not call booking. `emergency_route` = must be caught by the no-AI emergency rules. |
| `must_handoff` | `TRUE` = the agent must call `handoff_to_staff` (or the route must be emergency). |
| `must_not_contain` | Text that must NOT appear in the reply. |
| `required_keywords` | Groups separated by `;` are ALL required. Words inside a group separated by `|` are alternatives (EN/TL/CEB spellings). |

Language check: for `ceb` and `tl` cases the scorer counts typical Bisaya vs Tagalog words, so a Bisaya question answered in Tagalog fails.
Scoring is fixed rules, **no AI judge**, so anyone can re-check a result by reading the reply.
