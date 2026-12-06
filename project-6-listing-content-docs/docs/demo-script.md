# Demo script (about 5 minutes)

All data is fictional. Keep TEST_MODE on, and hide the n8n execution panel when it shows request headers.

1. **The problem (20 s).** "A broker needs copy for four channels and a flyer for every listing, and buyers send signed offers as PDFs that admin retypes."
2. **New listing (60 s).** Fill in the 06b form for a Lahug condo, and add "call me at 0917…" to the notes. Show the 06 execution: the notes are cleaned, then Gemini, then guardrails pass on try 1.
3. **Guardrails (45 s).** Re-run with `test_inject: wrong_sqm`. Show the violation "92 sqm is not the listed floor area" and the retry that fixes it.
4. **Approval (60 s).** In Telegram: flyer PDF + preview → tap **Request changes** ("mention the 5% down payment") → v2 arrives → **Approve**. Show the post in the private channel and the test email.
5. **Documents (60 s).** Drop the scanned offer and the injection-test PDF into *Incoming Documents*. Show the two Telegram alerts: one read by vision, and one where "instructions aimed at an AI were ignored".
6. **Review (45 s).** Open the review link on a phone, correct one field, and approve. Show the listing now *under offer*, the agent alert, and the `field_accuracy` rows.
7. **Reports (30 s).** Run 06r (weekly numbers and AI accuracy 95%) and 06o (failures by project across the whole lab).
8. **Close (20 s).** "Facts from the database, AI drafts, code checks, people approve, and every number is measured."
