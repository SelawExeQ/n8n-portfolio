# Sample payloads (fictional)
Send with your own secret (never commit it):
```bash
curl -X POST "https://YOUR-INSTANCE.app.n8n.cloud/webhook/coolbreeze/lead" \
  -H "Content-Type: application/json" \
  -H "X-CoolBreeze-Secret: $COOLBREEZE_SECRET" \
  -d @samples/website-form.json
```
Expected: `200 {"ok":true,"lead_id":"CB-…"}`. Without the header you get `403`.
