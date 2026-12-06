# Ops Monitor snapshot (5 Dec 2026, ~2 PM Manila)

The n8n Cloud free trial locks the public API, so 06o cannot read executions live yet.
These files are a real copy of the lab's executions from the last 7 days (28 Nov 06:00 UTC to 5 Dec 02:55 UTC, #44 to #255, 199 runs)
and all 43 workflow names, taken through the n8n MCP tools `search_workflow_executions` and `search_workflows`.
`ops-snapshot-2026-12-05.json` combines them with the same field names as the n8n API. It is committed to the portfolio repo (samples/ops-snapshot/) and 06o fetches it by raw URL when SOURCE = snapshot.
After the move to self-hosted n8n, set 06o Settings → SOURCE = n8n_api and add the `n8n API` credential.
