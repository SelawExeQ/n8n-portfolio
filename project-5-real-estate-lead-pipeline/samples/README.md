# Sample inputs (fictional)

| File | Send it how | Expected result |
|---|---|---|
| `website-lead.json` | POST to `/webhook/lunhaw/lead` with header `X-Lunhaw-Secret` | New lead, **Hot** (cash, within 30 days, viewing, budget fits LR-CDO-014) → Telegram offer with Accept / Pass |
| `facebook-lead.json` | Same webhook | AI reads the Bisaya message → cash, 1–3 months, viewing, OFW → **Hot** |
| `portal-email.txt` | Email it to the Gmail account 05m watches (subject must start with `[HomeFinder PH] New inquiry`) | 05m parses it → engine → **Hot** (pre-approved, this weekend, viewing) |

Send the same file twice: the second response is `duplicate_ignored`.
`example.com` has no mail server, so these leads get `email_mx_ok = false` and no acknowledgement email. Use your own test address to see the emails.
