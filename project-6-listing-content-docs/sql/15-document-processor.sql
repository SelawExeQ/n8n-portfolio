-- 15 - Document processor (Project 6, section 6.5). Applied as migration realty_20_document_processor.

-- Step 1 of every file: register it by its SHA-256 fingerprint.
-- Same bytes again = duplicate: no new row, nothing is read twice, no extra AI call.
create or replace function realty.register_document(p jsonb)
returns jsonb
language plpgsql
as $$
declare
  d realty.documents;
  existing realty.documents;
begin
  insert into realty.documents (file_hash, drive_file_id, file_name, source, mime_type, execution_id)
  values (p->>'file_hash', p->>'drive_file_id', left(p->>'file_name', 200), coalesce(p->>'source', 'drive'),
          p->>'mime_type', p->>'execution_id')
  on conflict (file_hash) do nothing
  returning * into d;

  if d.document_id is null then
    select * into existing from realty.documents where file_hash = p->>'file_hash';
    insert into realty.deal_events (event_type, listing_code, lead_id, document_id, detail, execution_id)
    values ('doc_duplicate', existing.listing_code, existing.lead_id, existing.document_id,
            jsonb_build_object('file_name', p->>'file_name', 'drive_file_id', p->>'drive_file_id'), p->>'execution_id');
    return jsonb_build_object('duplicate', true, 'document_id', existing.document_id, 'doc_code', existing.doc_code,
      'status', existing.status, 'first_file_name', existing.file_name, 'first_seen', existing.created_at);
  end if;

  insert into realty.deal_events (event_type, document_id, detail, execution_id)
  values ('doc_received', d.document_id, jsonb_build_object('file_name', d.file_name, 'source', d.source), p->>'execution_id');
  return jsonb_build_object('duplicate', false, 'document_id', d.document_id, 'doc_code', d.doc_code, 'status', d.status);
end;
$$;

-- Step 2: the facts the business checks need, read from OUR records (never from the document).
-- Input: listing_code, email, phone (E.164), buyer_name. Output: listing, matching lead, policy settings.
create or replace function realty.doc_context(p jsonb)
returns jsonb
language sql stable
as $$
  with l as (
    select listing_code, title, property_type, price_php, monthly_rent_php, status, agent_id
    from realty.listings where listing_code = upper(nullif(p->>'listing_code', ''))
  ), m as (
    select lead_id, lead_code, full_name, email_norm, phone_e164, status, agent_id,
      case when email_norm = lower(nullif(p->>'email', '')) then 'email' else 'phone' end as matched_by
    from realty.leads
    where (nullif(p->>'email', '') is not null and email_norm = lower(p->>'email'))
       or (nullif(p->>'phone', '') is not null and phone_e164 = p->>'phone')
    order by (email_norm = lower(coalesce(p->>'email', ''))) desc, last_activity_at desc nulls last
    limit 1
  )
  select jsonb_build_object(
    'listing', (select to_jsonb(l) from l),
    'lead', (select to_jsonb(m) from m),
    'settings', jsonb_build_object(
      'min_field_confidence', (select (value #>> '{}')::numeric from realty.app_settings where key = 'min_field_confidence'),
      'offer_lowball_pct', (select (value #>> '{}')::numeric from realty.app_settings where key = 'offer_lowball_pct'),
      'offer_above_list_pct', (select (value #>> '{}')::numeric from realty.app_settings where key = 'offer_above_list_pct'),
      'reservation_fee_band', (select value from realty.app_settings where key = 'reservation_fee_band')));
$$;

-- Step 3: save what the AI read plus the check results. The document now waits for a human (6.6 review page).
create or replace function realty.save_extraction(p_document_id bigint, p jsonb)
returns jsonb
language plpgsql
as $$
declare
  d realty.documents;
  v_listing text := (select listing_code from realty.listings where listing_code = upper(nullif(p->>'listing_code', '')));
  v_lead bigint := nullif(p->>'lead_id', '')::bigint;
begin
  update realty.documents set
    extraction_method = p->>'extraction_method',
    text_chars        = nullif(p->>'text_chars', '')::int,
    doc_type          = p->>'doc_type',
    ai_fields         = p->'ai_fields',
    ai_confidence     = p->'ai_confidence',
    validation        = p->'validation',
    listing_code      = v_listing,
    lead_id           = v_lead,
    status            = p->>'status',
    reject_reason     = nullif(p->>'reject_reason', ''),
    execution_id      = coalesce(p->>'execution_id', execution_id),
    review_expires_at = now() + interval '3 days',
    updated_at        = now()
  where document_id = p_document_id
  returning * into d;
  if not found then raise exception 'document % not found', p_document_id; end if;

  insert into realty.deal_events (event_type, listing_code, lead_id, document_id, detail, execution_id)
  values ('doc_extracted', d.listing_code, d.lead_id, d.document_id,
          jsonb_build_object('doc_type', d.doc_type, 'method', d.extraction_method, 'status', d.status,
                             'errors', p->'validation'->'errors', 'warnings', p->'validation'->'warnings'),
          p->>'execution_id');

  return jsonb_build_object('document_id', d.document_id, 'doc_code', d.doc_code, 'status', d.status,
    'review_token', d.review_token, 'review_expires_at', d.review_expires_at, 'listing_code', d.listing_code, 'lead_id', d.lead_id);
end;
$$;

grant execute on function realty.register_document(jsonb) to n8n_lunhaw;
grant execute on function realty.doc_context(jsonb) to n8n_lunhaw;
grant execute on function realty.save_extraction(bigint, jsonb) to n8n_lunhaw;
