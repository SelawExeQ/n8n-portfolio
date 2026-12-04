-- Section 5.7 fix (found by the end-to-end test, run #212):
-- A NEW person (Carlo, new email) typed a phone number that already belonged to LD-1004 (Rhea).
-- Old rule: phone match = same person -> Carlo's answers overwrote Rhea's and she dropped Hot 74 -> Cold 39.
-- New rule: matched on PHONE only, while the stored email is a different one = "identity mismatch":
--   the inquiry is still attached (nothing lost), old answers win (new ones only fill gaps), needs_review = true.
-- Same function as 04-upsert-lead.sql otherwise. CREATE OR REPLACE only (no destructive change).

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
  v_mismatch boolean := false;  -- matched on one key, but the OTHER key belongs to someone else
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
  -- Phone matched but the stored email is a different one: shared family phone,
  -- recycled SIM, typo. Do NOT treat it as the same person: attach the inquiry, keep the old answers, flag for review.
  if v_lead is not null and not v_conflict then
    -- Only a PHONE-only match is risky. Same email + new phone = same person who changed numbers (normal merge).
    select (v_le is null and v_email is not null and l.email_norm is not null and l.email_norm <> v_email)
      into v_mismatch from realty.leads l where l.lead_id = v_lead;
    v_mismatch := coalesce(v_mismatch, false);
  end if;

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
      property_type    = case when v_mismatch then coalesce(l.property_type, nullif(p->>'property_type','')) else coalesce(nullif(p->>'property_type',''), l.property_type) end,
      preferred_area   = case when v_mismatch then coalesce(l.preferred_area, nullif(p->>'preferred_area','')) else coalesce(nullif(p->>'preferred_area',''), l.preferred_area) end,
      budget_min_php   = case when v_mismatch then coalesce(l.budget_min_php, (nullif(p->>'budget_min_php',''))::numeric) else coalesce((nullif(p->>'budget_min_php',''))::numeric, l.budget_min_php) end,
      budget_max_php   = case when v_mismatch then coalesce(l.budget_max_php, (nullif(p->>'budget_max_php',''))::numeric) else coalesce((nullif(p->>'budget_max_php',''))::numeric, l.budget_max_php) end,
      timeline         = case when v_mismatch then coalesce(l.timeline, nullif(p->>'timeline','')) else coalesce(nullif(p->>'timeline',''), l.timeline) end,
      financing        = case when v_mismatch then coalesce(l.financing, nullif(p->>'financing','')) else coalesce(nullif(p->>'financing',''), l.financing) end,
      wants_viewing    = case when v_mismatch then coalesce(l.wants_viewing, (p->>'wants_viewing')::boolean) else coalesce((p->>'wants_viewing')::boolean, l.wants_viewing) end,
      is_ofw           = case when v_mismatch then coalesce(l.is_ofw, (p->>'is_ofw')::boolean) else coalesce((p->>'is_ofw')::boolean, l.is_ofw) end,
      needs_review     = l.needs_review or v_conflict or v_mismatch,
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
                             'merged_by', v_merged_by, 'conflict', v_conflict, 'identity_mismatch', v_mismatch,
                             'listing_code', v_lcode, 'listing_found', v_listing is not null),
          p->>'execution_id');

  return jsonb_build_object(
    'duplicate_event', false, 'lead_id', v_lead, 'lead_code', v_code, 'is_new', v_is_new,
    'merged_by', v_merged_by, 'conflict', v_conflict, 'identity_mismatch', v_mismatch, 'inquiry_id', v_inq, 'inquiry_count', v_count,
    'listing', v_listing, 'listing_code_unknown', (v_lcode is not null and v_listing is null));
end;
$$;

grant execute on function realty.upsert_lead(jsonb) to n8n_lunhaw;


-- The weekly digest also lists leads with the needs_review FLAG (not only status needs_review).
create or replace function realty.weekly_digest(p_days int)
returns jsonb
language sql
stable
as $$
  with p as (select now() - make_interval(days => p_days) as since),
  new_leads as (select l.* from realty.leads l, p where l.created_at >= p.since),
  asg as (select s.* from realty.assignments s, p where s.offered_at >= p.since),
  ev as (select e.* from realty.lead_events e, p where e.created_at >= p.since)
  select jsonb_build_object(
    'days', p_days,
    'from', (select since from p), 'to', now(),
    'new_leads', (select count(*) from new_leads),
    'by_source', (select coalesce(jsonb_object_agg(first_source, n), '{}'::jsonb) from (select first_source, count(*) n from new_leads group by 1) x),
    'by_tier', (select coalesce(jsonb_object_agg(coalesce(tier,'none'), n), '{}'::jsonb) from (select tier, count(*) n from new_leads group by 1) x),
    'hot', jsonb_build_object(
      'offered_leads', (select count(distinct lead_id) from asg where outcome <> 'auto'),
      'accepted', (select count(*) from asg where outcome = 'accepted'),
      'avg_minutes_to_accept', (select round(avg(extract(epoch from responded_at - offered_at) / 60.0)::numeric, 1) from asg where outcome = 'accepted'),
      'escalated_to_broker', (select count(*) from ev where event_type = 'escalated')),
    'agents', (select coalesce(jsonb_agg(x order by x->>'name'), '[]'::jsonb) from (
       select jsonb_build_object('agent_id', a.agent_id, 'name', a.full_name,
         'offers', count(*) filter (where s.outcome <> 'auto'),
         'accepted', count(*) filter (where s.outcome = 'accepted'),
         'passed', count(*) filter (where s.outcome = 'declined'),
         'timeouts', count(*) filter (where s.outcome = 'timeout'),
         'auto_assigned', count(*) filter (where s.outcome = 'auto'),
         'avg_min_to_accept', round(avg(extract(epoch from s.responded_at - s.offered_at) / 60.0) filter (where s.outcome = 'accepted')::numeric, 1)) x
         from asg s join realty.agents a on a.agent_id = s.agent_id group by a.agent_id, a.full_name) t),
    'needs_attention', (select coalesce(jsonb_agg(jsonb_build_object('lead_code', lead_code, 'tier', tier, 'score', score, 'status', status,
                          'why', case when status = 'needs_review' then 'needs review (no agent accepted, or data conflict / AI failed)'
                                      when needs_review then 'flagged: possible data conflict (e.g. shared phone, different email)'
                                      else 'Hot, assigned but not accepted' end) order by score desc), '[]'::jsonb)
                        from realty.leads where status = 'needs_review' or needs_review or (tier = 'hot' and status = 'assigned' and assigned_at < now() - interval '1 hour')),
    'nurture', jsonb_build_object(
      'emails_sent', (select count(*) from realty.message_log m, p where m.created_at >= p.since and m.purpose like 'nurture%' and m.status = 'sent'),
      'ack_emails_sent', (select count(*) from realty.message_log m, p where m.created_at >= p.since and m.purpose = 'ack' and m.status = 'sent'),
      'listing_views', (select count(*) from ev where event_type = 'clicked' and detail->>'action' = 'view_listing'),
      'viewing_requests', (select count(*) from ev where event_type = 'clicked' and detail->>'action' = 'book_viewing'),
      'replies', (select count(*) from ev where event_type = 'replied'),
      'promoted', (select count(*) from ev where event_type = 'promoted'),
      'unsubscribed', (select count(*) from ev where event_type = 'unsubscribed'),
      'scanner_clicks_ignored', (select count(*) from ev where event_type = 'click_ignored'))
  );
$$;
