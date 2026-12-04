-- realty.score_lead(lead, inquiry, ai, ai_status, execution_id)
-- 1) Saves what Gemini read on the inquiry (ai_extract + ai_status).
-- 2) Lets AI fill only the GAPS on the lead: answers the person picked in a form always win.
--    Exception: wants_viewing / is_ofw become true if either source says true.
-- 3) Scores the lead from the active scoring_rules version (rules, never AI) and explains why.
-- 4) Tier from the tier_* rules; quarantine when we have no way to reach the person.
-- Reusable later: 05t (engagement) calls it with ai = null to re-score.
create or replace function realty.score_lead(
  p_lead bigint, p_inquiry bigint, p_ai jsonb, p_ai_status text, p_exec text)
returns jsonb
language plpgsql
as $$
declare
  l          realty.leads%rowtype;
  v_ver      int;
  v_hits     text[] := '{}';
  v_sum      int;
  v_reasons  jsonb;
  v_score    int;
  v_hot      int;
  v_warm     int;
  v_tier     text;
  v_prev_tier text;
  v_prev_score int;
  v_ref      numeric;
  v_lo       numeric;
  v_hi       numeric;
  v_match    boolean;
  v_reach    boolean;
  v_status   text;
  v_ok       boolean := p_ai_status in ('ok', 'retry_ok') and p_ai is not null;
begin
  if p_inquiry is not null then
    update realty.inquiries set ai_extract = p_ai, ai_status = p_ai_status where inquiry_id = p_inquiry;
  end if;

  select * into l from realty.leads where lead_id = p_lead for update;
  if not found then raise exception 'lead % not found', p_lead; end if;
  v_prev_tier := l.tier;
  v_prev_score := l.score;

  -- AI fills gaps only
  if v_ok then
    update realty.leads set
      intent         = coalesce(nullif(intent,'unknown'), nullif(p_ai->>'intent',''), intent),
      property_type  = coalesce(nullif(nullif(property_type,'unknown'),'any'), nullif(nullif(p_ai->>'property_type',''),'unknown'), property_type),
      preferred_area = coalesce(nullif(preferred_area,''), nullif(p_ai->>'preferred_area','')),
      budget_min_php = coalesce(budget_min_php, (nullif(p_ai->>'budget_min_php',''))::numeric),
      budget_max_php = coalesce(budget_max_php, (nullif(p_ai->>'budget_max_php',''))::numeric),
      timeline       = coalesce(nullif(timeline,'unknown'), nullif(nullif(p_ai->>'timeline',''),'unknown'), timeline),
      financing      = coalesce(nullif(financing,'unknown'), nullif(nullif(p_ai->>'financing',''),'unknown'), financing),
      wants_viewing  = coalesce(wants_viewing, false) or coalesce((p_ai->>'wants_viewing')::boolean, false),
      is_ofw         = coalesce(is_ofw, false) or coalesce((p_ai->>'is_ofw')::boolean, false),
      language       = coalesce(language, nullif(p_ai->>'language',''))
    where lead_id = p_lead
    returning * into l;
  end if;

  -- which scoring rules apply
  select max(version) into v_ver from realty.scoring_rules where is_active;

  v_hits := v_hits || case l.timeline when '0_30_days' then 'timeline_0_30' when '1_3_months' then 'timeline_1_3'
                                      when '3_6_months' then 'timeline_3_6' end;
  if coalesce(l.wants_viewing, false) then v_hits := v_hits || 'wants_viewing'::text; end if;
  v_hits := v_hits || case l.financing when 'cash' then 'financing_cash' when 'bank_preapproved' then 'financing_preapproved'
                                       when 'bank_or_pagibig' then 'financing_bank_or_pagibig' end;

  -- budget fit: compare with the listing they asked about, else with available listings that fit type + area
  if l.budget_min_php is not null or l.budget_max_php is not null then
    v_lo := coalesce(l.budget_min_php, 0) * 0.85;
    v_hi := coalesce(l.budget_max_php * 1.15, 1e15);
    select coalesce(x.price_php, x.monthly_rent_php) into v_ref
      from realty.inquiries i join realty.listings x on x.listing_code = i.listing_code
     where i.lead_id = p_lead order by i.received_at desc limit 1;
    if v_ref is not null then
      v_match := v_ref between v_lo and v_hi;
    else
      select exists (
        select 1 from realty.listings x
         where x.status = 'available'
           and (l.property_type is null or l.property_type in ('any','unknown') or x.property_type = l.property_type)
           and (coalesce(l.preferred_area,'') = '' or x.area = l.preferred_area)
           and coalesce(x.price_php, x.monthly_rent_php) between v_lo and v_hi) into v_match;
    end if;
    v_hits := v_hits || case when v_match then 'budget_match' else 'budget_stated_mismatch' end;
  end if;

  if l.phone_e164 ~ '^\+639\d{9}$' then v_hits := v_hits || 'valid_ph_mobile'::text; end if;
  if l.email_mx_ok is true and not l.email_disposable then v_hits := v_hits || 'email_mx_ok'::text; end if;
  if l.full_name ~ '\S+\s+\S+' then v_hits := v_hits || 'full_name'::text; end if;
  if l.inquiry_count > 1 then v_hits := v_hits || 'repeat_inquiry'::text; end if;
  v_hits := v_hits || ('source_' || l.first_source);
  if l.email_disposable then v_hits := v_hits || 'penalty_disposable_email'::text; end if;

  select coalesce(sum(points), 0)::int,
         coalesce(jsonb_agg(jsonb_build_object('rule', rule_key, 'points', points, 'why', description) order by points desc), '[]'::jsonb)
    into v_sum, v_reasons
    from realty.scoring_rules
   where version = v_ver and is_active and rule_key = any(v_hits);

  if l.engagement_points <> 0 then
    v_reasons := v_reasons || jsonb_build_array(jsonb_build_object('rule','engagement','points',l.engagement_points,'why','Clicks and replies so far'));
  end if;
  v_score := greatest(0, least(100, v_sum + l.engagement_points));

  select points into v_hot  from realty.scoring_rules where rule_key = 'tier_hot_min'  and version = v_ver;
  select points into v_warm from realty.scoring_rules where rule_key = 'tier_warm_min' and version = v_ver;
  v_tier := case when v_score >= coalesce(v_hot, 70) then 'hot' when v_score >= coalesce(v_warm, 40) then 'warm' else 'cold' end;

  -- can we reach this person at all? (unknown MX is not "bad")
  v_reach := l.phone_e164 is not null or (l.email_norm is not null and not l.email_disposable and l.email_mx_ok is not false);
  v_status := case when l.status in ('new','scored','quarantined')
                   then case when v_reach then 'scored' else 'quarantined' end
                   else l.status end;

  update realty.leads set
    score = v_score, tier = v_tier, score_reasons = v_reasons, scoring_version = v_ver,
    status = v_status,
    needs_review = needs_review or (p_ai_status = 'failed'),
    updated_at = now()
  where lead_id = p_lead
  returning * into l;

  insert into realty.lead_events (lead_id, event_type, points_delta, detail, execution_id)
  values (p_lead, case when v_status = 'quarantined' then 'quarantined' else 'scored' end,
          v_score - coalesce(v_prev_score, 0),
          jsonb_build_object('score', v_score, 'tier', v_tier, 'previous_tier', v_prev_tier,
                             'scoring_version', v_ver, 'ai_status', p_ai_status, 'reasons', v_reasons),
          p_exec);

  return jsonb_build_object(
    'lead_id', l.lead_id, 'lead_code', l.lead_code, 'score', v_score, 'tier', v_tier,
    'previous_tier', v_prev_tier, 'tier_changed', v_prev_tier is distinct from v_tier,
    'status', v_status, 'needs_review', l.needs_review, 'ai_status', p_ai_status,
    'scoring_version', v_ver, 'reasons', v_reasons,
    'profile', jsonb_build_object('intent', l.intent, 'property_type', l.property_type, 'preferred_area', l.preferred_area,
      'budget_min_php', l.budget_min_php, 'budget_max_php', l.budget_max_php, 'timeline', l.timeline,
      'financing', l.financing, 'wants_viewing', l.wants_viewing, 'is_ofw', l.is_ofw, 'language', l.language));
end;
$$;

grant execute on function realty.score_lead(bigint, bigint, jsonb, text, text) to n8n_lunhaw;
