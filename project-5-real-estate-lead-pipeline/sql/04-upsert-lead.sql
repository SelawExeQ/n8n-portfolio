-- realty.upsert_lead(p jsonb) — one atomic, race-safe "save this inquiry" call for n8n.
-- 1) Same source_event_id seen before  -> duplicate_event (nothing changes)   [idempotency]
-- 2) Person found by email or phone    -> merge into that lead               [dedupe]
-- 3) Nobody found                       -> new lead; if a parallel request created the
--    same person a split second earlier (unique_violation), merge into that one instead.
-- Email and phone matching two DIFFERENT leads -> merge into the email match + needs_review.
create or replace function realty.upsert_lead(p jsonb)
returns jsonb
language plpgsql
as $$
declare
  v_email   text := nullif(lower(trim(p->>'email_norm')), '');
  v_phone   text := nullif(trim(p->>'phone_e164'), '');
  v_evt     text := p->>'source_event_id';
  v_src     text := p->>'source';
  v_le      bigint;
  v_lp      bigint;
  v_lead    bigint;
  v_is_new  boolean := false;
  v_conflict boolean := false;
  v_merged_by text;
  v_inq     bigint;
  v_count   int;
  v_code    text;
  v_listing jsonb;
  v_lcode   text := nullif(upper(trim(p->>'listing_code')), '');
begin
  if v_evt is null or v_evt = '' then
    raise exception 'source_event_id is required';
  end if;

  -- 1) idempotency: this exact event was already saved
  select i.lead_id into v_lead from realty.inquiries i where i.source_event_id = v_evt;
  if found then
    select lead_code into v_code from realty.leads where lead_id = v_lead;
    return jsonb_build_object('duplicate_event', true, 'lead_id', v_lead, 'lead_code', v_code);
  end if;

  -- listing lookup (facts come from the database, never from AI)
  if v_lcode is not null then
    select to_jsonb(l) into v_listing from realty.listings l where l.listing_code = v_lcode;
  end if;

  -- 2) find the person (lock the rows so parallel requests wait their turn)
  if v_email is not null then
    select lead_id into v_le from realty.leads where email_norm = v_email for update;
  end if;
  if v_phone is not null then
    select lead_id into v_lp from realty.leads where phone_e164 = v_phone for update;
  end if;
  v_conflict := (v_le is not null and v_lp is not null and v_le <> v_lp);
  v_lead := coalesce(v_le, v_lp);
  v_merged_by := case
    when v_le is not null and v_lp is not null and not v_conflict then 'email+phone'
    when v_le is not null then 'email'
    when v_lp is not null then 'phone'
  end;

  -- 3) new person
  if v_lead is null then
    begin
      insert into realty.leads (
        full_name, email_norm, phone_e164, phone_network, email_domain, email_mx_ok, email_disposable,
        first_source, last_source, consent, consent_at,
        property_type, preferred_area, budget_min_php, budget_max_php, timeline, financing, wants_viewing, is_ofw)
      values (
        nullif(p->>'full_name',''), v_email, v_phone, nullif(p->>'phone_network',''), nullif(p->>'email_domain',''),
        (p->>'email_mx_ok')::boolean, coalesce((p->>'email_disposable')::boolean, false),
        v_src, v_src, coalesce((p->>'consent')::boolean, false),
        case when coalesce((p->>'consent')::boolean, false) then now() end,
        nullif(p->>'property_type',''), nullif(p->>'preferred_area',''),
        (nullif(p->>'budget_min_php',''))::numeric, (nullif(p->>'budget_max_php',''))::numeric,
        nullif(p->>'timeline',''), nullif(p->>'financing',''), (p->>'wants_viewing')::boolean, (p->>'is_ofw')::boolean)
      returning lead_id into v_lead;
      v_is_new := true;
    exception when unique_violation then
      select lead_id into v_lead from realty.leads
       where (v_email is not null and email_norm = v_email) or (v_phone is not null and phone_e164 = v_phone)
       order by lead_id limit 1 for update;
      v_merged_by := 'race';
    end;
  end if;

  -- merge: fill gaps, newer structured answers win, never steal another lead's email/phone
  if not v_is_new then
    update realty.leads l set
      full_name        = coalesce(l.full_name, nullif(p->>'full_name','')),  -- keep the first name we saw (FB profile names are often nicknames)
      email_norm       = coalesce(l.email_norm, case when v_conflict or v_le is not null then null else v_email end),
      phone_e164       = coalesce(l.phone_e164, case when v_conflict or v_lp is not null then null else v_phone end),
      phone_network    = coalesce(l.phone_network, nullif(p->>'phone_network','')),
      email_domain     = coalesce(l.email_domain, nullif(p->>'email_domain','')),
      email_mx_ok      = coalesce(l.email_mx_ok, (p->>'email_mx_ok')::boolean),
      email_disposable = l.email_disposable or coalesce((p->>'email_disposable')::boolean, false),
      last_source      = v_src,
      consent          = l.consent or coalesce((p->>'consent')::boolean, false),
      consent_at       = coalesce(l.consent_at, case when coalesce((p->>'consent')::boolean, false) then now() end),
      property_type    = coalesce(nullif(p->>'property_type',''), l.property_type),
      preferred_area   = coalesce(nullif(p->>'preferred_area',''), l.preferred_area),
      budget_min_php   = coalesce((nullif(p->>'budget_min_php',''))::numeric, l.budget_min_php),
      budget_max_php   = coalesce((nullif(p->>'budget_max_php',''))::numeric, l.budget_max_php),
      timeline         = coalesce(nullif(p->>'timeline',''), l.timeline),
      financing        = coalesce(nullif(p->>'financing',''), l.financing),
      wants_viewing    = coalesce((p->>'wants_viewing')::boolean, l.wants_viewing),
      is_ofw           = coalesce((p->>'is_ofw')::boolean, l.is_ofw),
      needs_review     = l.needs_review or v_conflict,
      unsubscribed     = l.unsubscribed,
      updated_at       = now()
    where l.lead_id = v_lead;
  end if;

  -- the inquiry itself (a second guard against the same event arriving twice at once)
  insert into realty.inquiries (lead_id, source, source_event_id, listing_code, message_masked, payload)
  values (v_lead, v_src, v_evt, case when v_listing is not null then v_lcode end,
          nullif(p->>'message_masked',''), coalesce(p->'payload', '{}'::jsonb))
  on conflict (source_event_id) do nothing
  returning inquiry_id into v_inq;

  if v_inq is null then
    select lead_code into v_code from realty.leads where lead_id = v_lead;
    return jsonb_build_object('duplicate_event', true, 'lead_id', v_lead, 'lead_code', v_code, 'race', true);
  end if;

  update realty.leads
     set inquiry_count = inquiry_count + 1, last_activity_at = now()
   where lead_id = v_lead
  returning inquiry_count, lead_code into v_count, v_code;

  insert into realty.lead_events (lead_id, event_type, detail, execution_id)
  values (v_lead, case when v_is_new then 'created' else 'merged' end,
          jsonb_build_object('source', v_src, 'source_event_id', v_evt, 'inquiry_id', v_inq,
                             'merged_by', v_merged_by, 'conflict', v_conflict,
                             'listing_code', v_lcode, 'listing_found', v_listing is not null),
          p->>'execution_id');

  return jsonb_build_object(
    'duplicate_event', false, 'lead_id', v_lead, 'lead_code', v_code, 'is_new', v_is_new,
    'merged_by', v_merged_by, 'conflict', v_conflict, 'inquiry_id', v_inq, 'inquiry_count', v_count,
    'listing', v_listing, 'listing_code_unknown', (v_lcode is not null and v_listing is null));
end;
$$;

grant execute on function realty.upsert_lead(jsonb) to n8n_lunhaw;
