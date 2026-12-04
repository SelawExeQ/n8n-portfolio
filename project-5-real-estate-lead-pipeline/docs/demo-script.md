# Demo video script (about 5 minutes)

Record with TEST_MODE on. Use fictional names and an unused phone number. Hide the n8n URL bar and any execution that shows the webhook secret header.

| Time | Show | Say |
|---|---|---|
| 0:00 | README diagram | "A small brokerage gets leads from its website, Facebook ads and property portals. This pipeline answers in seconds, scores every lead, and gets ready buyers to an agent within 5 minutes." |
| 0:30 | Fill the public form on a phone: cash, within 30 days, viewing | "I'm a buyer who is ready now." |
| 1:00 | n8n execution of 05: validate → enrich → upsert → Gemini → score | "The AI only reads the message, without my name or phone. The score comes from a rules table, with a reason for every point." |
| 1:30 | Supabase `lead_events` + score reasons | "Here is why this lead is Hot." |
| 1:50 | Telegram offer with Accept / Pass and the deadline | "The agent sees the need, but not my phone number, until they accept." |
| 2:10 | Tap Accept → contact card | "Accepted in under a minute. If nobody accepts, it moves to the next agent, then the broker." |
| 2:40 | Gmail: acknowledgement + a nurture email with listings | "People who aren't ready get useful emails with matching listings from the database. No AI writes prices." |
| 3:10 | Tap View details, then Book a viewing → confirm page → Telegram alert | "Clicks add points. Book a viewing turns a Warm lead Hot and alerts the agent. Email scanners can't fake this because it needs a real button press." |
| 3:50 | Weekly digest in Telegram and email | "Every Monday the broker sees response times, missed offers and who needs attention." |
| 4:20 | Case study, bug 6 | "My live test found a real bug: a shared phone number merged two people. I fixed it so the system keeps the original lead and flags it for review." |
| 4:45 | Closing | "Fictional data, free tools, about 60 test runs." |
