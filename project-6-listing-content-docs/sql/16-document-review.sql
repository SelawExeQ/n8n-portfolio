-- 16 - Human review of extracted documents (Project 6, section 6.6). Applied as migration realty_21_document_review.

-- Bug found while building 6.6: the doc_type check did not allow 'government_id',
-- so the "reject ID documents" path from 6.5 would have failed on save.
alter table realty.documents drop constraint if exists documents_doc_type_check;
alter table realty.documents add constraint documents_doc_type_check
  check (doc_type in ('offer','reservation','government_id','other','unknown'));
alter table realty.documents add column if not exists reviewed_by text;

-- What the review page shows. The token is the only key: no name or email in the link.
create or replace function realty.doc_review(p_token text)
returns jsonb
language plpgsql stable
as $$
declare
  d realty.documents;
begin
  if p_token is null or p_token !~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then
    return jsonb_build_object('ok', false, 'reason', 'invalid');
  end if;
  select * into d from realty.documents where review_token = p_token::uuid;
  if not found then return jsonb_build_object('ok', false, 'reason', 'not_found'); end if;
  if d.status <> 'pending_review' then
    return jsonb_build_object('ok', false, 'reason', 'already_' || d.status, 'doc_code', d.doc_code, 'reviewed_at', d.reviewed_at);
  end if;
  if d.review_expires_at < now() then
    return jsonb_build_object('ok', false, 'reason', 'expired', 'doc_code', d.doc_code);
  end if;
  return jsonb_build_object('ok', true, 'doc_code', d.doc_code, 'doc_type', d.doc_type, 'file_name', d.file_name,
    'drive_file_id', d.drive_file_id, 'method', d.extraction_method, 'ai_fields', d.ai_fields, 'ai_confidence', d.ai_confidence,
    'validation', d.validation, 'expires_at', d.review_expires_at,
    'listing', (select jsonb_build_object('listing_code', l.listing_code, 'title', l.title, 'price_php', l.price_php, 'status', l.status)
                from realty.listings l where l.listing_code = d.listing_code),
    'lead', (select jsonb_build_object('lead_code', x.lead_code, 'full_name', x.full_name, 'status', x.status)
             from realty.leads x where x.lead_id = d.lead_id));
end;
$$;

-- The reviewer's decision. One call does everything, in one transaction:
-- final record, field accuracy (AI value vs human value), pipeline updates, audit trail.
create or replace function realty.review_document(p jsonb)
returns jsonb
language plpgsql
as $$
declare
  d realty.documents;
  v_decision text := p->>'decision';
  v_final jsonb := p->'final_fields';
  v_listing realty.listings;
  v_lead realty.leads;
  v_lead_old text; v_listing_old text;
  v_agent text; v_total int := 0; v_correct int := 0;
  k text; a text; f text; ok boolean;
begin
  if p->>'token' is null or p->>'token' !~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then
    return jsonb_build_object('ok', false, 'reason', 'invalid');
  end if;
  select * into d from realty.documents where review_token = (p->>'token')::uuid for update;
  if not found then return jsonb_build_object('ok', false, 'reason', 'not_found'); end if;
  if d.status <> 'pending_review' then return jsonb_build_object('ok', false, 'reason', 'already_' || d.status, 'doc_code', d.doc_code); end if;
  if d.review_expires_at < now() then return jsonb_build_object('ok', false, 'reason', 'expired', 'doc_code', d.doc_code); end if;

  if v_decision = 'reject' then
    update realty.documents set status = 'rejected', reject_reason = left(p->>'reject_reason', 300), reviewed_at = now(),
      reviewed_by = p->>'reviewer', execution_id = coalesce(p->>'execution_id', execution_id), updated_at = now()
    where document_id = d.document_id;
    insert into realty.deal_events (event_type, listing_code, lead_id, document_id, detail, execution_id)
    values ('doc_rejected', d.listing_code, d.lead_id, d.document_id, jsonb_build_object('reason', p->>'reject_reason'), p->>'execution_id');
    return jsonb_build_object('ok', true, 'decision', 'reject', 'doc_code', d.doc_code, 'doc_type', d.doc_type);
  end if;
  if v_decision is distinct from 'approve' then return jsonb_build_object('ok', false, 'reason', 'bad_decision'); end if;

  -- The corrected listing code must exist. Nothing is saved if it does not.
  select * into v_listing from realty.listings where listing_code = upper(v_final->>'listing_code');
  if not found then return jsonb_build_object('ok', false, 'reason', 'listing_not_found', 'listing_code', v_final->>'listing_code', 'doc_code', d.doc_code); end if;

  -- Lead: match again with the CORRECTED email / phone (the reviewer may have fixed a typo).
  select * into v_lead from realty.leads
   where (nullif(v_final->>'buyer_email', '') is not null and email_norm = lower(v_final->>'buyer_email'))
      or (nullif(p->>'phone_e164', '') is not null and phone_e164 = p->>'phone_e164')
   order by (email_norm = lower(coalesce(v_final->>'buyer_email', ''))) desc limit 1;
  if v_lead.lead_id is null and d.lead_id is not null then select * into v_lead from realty.leads where lead_id = d.lead_id; end if;

  -- Field accuracy: every field shown on the form, AI value vs the value the human approved.
  if d.ai_fields is not null then
    for k in select jsonb_object_keys(v_final) loop
      a := lower(trim(coalesce(d.ai_fields->>k, '')));
      f := lower(trim(coalesce(v_final->>k, '')));
      ok := a = f or (a ~ '^-?[0-9.]+$' and f ~ '^-?[0-9.]+$' and a::numeric = f::numeric);
      insert into realty.field_accuracy (document_id, doc_type, field, ai_value, final_value, correct, confidence)
      values (d.document_id, d.doc_type, k, d.ai_fields->>k, v_final->>k, ok, nullif(d.ai_confidence->>k, '')::numeric)
      on conflict (document_id, field) do update set final_value = excluded.final_value, correct = excluded.correct;
      v_total := v_total + 1; if ok then v_correct := v_correct + 1; end if;
    end loop;
  end if;

  update realty.documents set status = 'approved', final_fields = v_final, listing_code = v_listing.listing_code,
    lead_id = v_lead.lead_id, reviewed_at = now(), reviewed_by = p->>'reviewer',
    execution_id = coalesce(p->>'execution_id', execution_id), updated_at = now()
  where document_id = d.document_id;

  -- Pipeline: offer -> listing under_offer, lead offer_received. Reservation -> both reserved.
  -- Never move a record backwards (a sold listing or a won/lost lead stays as it is).
  v_listing_old := v_listing.status;
  if d.doc_type = 'offer' and v_listing.status = 'available' then
    update realty.listings set status = 'under_offer', updated_at = now() where listing_code = v_listing.listing_code;
  elsif d.doc_type = 'reservation' and v_listing.status in ('available', 'under_offer') then
    update realty.listings set status = 'reserved', updated_at = now() where listing_code = v_listing.listing_code;
  end if;
  if v_lead.lead_id is not null then
    v_lead_old := v_lead.status;
    if d.doc_type = 'offer' and v_lead.status not in ('offer_received', 'reserved', 'won', 'lost') then
      update realty.leads set status = 'offer_received', updated_at = now(), last_activity_at = now() where lead_id = v_lead.lead_id;
    elsif d.doc_type = 'reservation' and v_lead.status not in ('reserved', 'won', 'lost') then
      update realty.leads set status = 'reserved', updated_at = now(), last_activity_at = now() where lead_id = v_lead.lead_id;
    end if;
    insert into realty.lead_events (lead_id, event_type, points_delta, detail, execution_id)
    values (v_lead.lead_id, case when d.doc_type = 'offer' then 'offer_received' else 'reservation_received' end, 0,
            jsonb_build_object('doc_code', d.doc_code, 'listing_code', v_listing.listing_code), p->>'execution_id');
  end if;

  insert into realty.deal_events (event_type, listing_code, lead_id, document_id, detail, execution_id)
  values ('doc_approved', v_listing.listing_code, v_lead.lead_id, d.document_id, jsonb_build_object('fields', v_total, 'correct', v_correct), p->>'execution_id'),
         (case when d.doc_type = 'offer' then 'offer_received' else 'reservation_received' end, v_listing.listing_code, v_lead.lead_id, d.document_id,
          jsonb_build_object('amount', coalesce(v_final->>'offer_price_php', v_final->>'reservation_fee_php')), p->>'execution_id');

  v_agent := coalesce(v_lead.agent_id, v_listing.agent_id);
  return jsonb_build_object('ok', true, 'decision', 'approve', 'doc_code', d.doc_code, 'doc_type', d.doc_type,
    'final', v_final, 'accuracy', jsonb_build_object('fields', v_total, 'correct', v_correct),
    'listing', jsonb_build_object('listing_code', v_listing.listing_code, 'title', v_listing.title, 'price_php', v_listing.price_php,
       'old_status', v_listing_old, 'new_status', (select status from realty.listings where listing_code = v_listing.listing_code)),
    'lead', case when v_lead.lead_id is null then null else jsonb_build_object('lead_code', v_lead.lead_code, 'full_name', v_lead.full_name,
       'old_status', v_lead_old, 'new_status', (select status from realty.leads where lead_id = v_lead.lead_id)) end,
    'agent', (select jsonb_build_object('agent_id', g.agent_id, 'full_name', g.full_name, 'telegram_chat_id', g.telegram_chat_id)
              from realty.agents g where g.agent_id = v_agent));
end;
$$;

grant execute on function realty.doc_review(text) to n8n_lunhaw;
grant execute on function realty.review_document(jsonb) to n8n_lunhaw;
