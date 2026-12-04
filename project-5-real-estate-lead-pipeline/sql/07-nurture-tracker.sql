-- Section 5.6 — nurture dispatcher (05n) + engagement tracker (05t).
-- Listing facts in emails always come from realty.listings (never from AI).

-- 'sending' = picked by a 05n run, waiting for 05s to say sent / skipped (stops double sends if 2 runs overlap).
alter table realty.nurture_queue drop constraint if exists nurture_queue_status_check;
alter table realty.nurture_queue add constraint nurture_queue_status_check
  check (status in ('pending','sending','sent','skipped','cancelled','failed'));

-- 1) Enroll every Warm/Cold lead that may receive nurture emails and isn't enrolled yet.
--    Rules: consent given, has a usable email, not unsubscribed, not quarantined, not already with an agent who accepted.
create or replace function realty.enroll_nurture(p_exec text)
returns int
language plpgsql
as $$
declare r record; n int := 0; v_seq text;
begin
  for r in
    select l.lead_id, l.tier from realty.leads l
     where l.tier in ('warm','cold') and l.consent and not l.unsubscribed
       and l.email_norm is not null and not l.email_disposable and l.email_mx_ok is not false
       and l.status not in ('quarantined','accepted','contacted','viewing_set','won','lost','unsubscribed')
       and not exists (select 1 from realty.nurture_queue q where q.lead_id = l.lead_id)
  loop
    v_seq := r.tier || '_v1';
    insert into realty.nurture_queue (lead_id, sequence_key, step_no, due_at)
    select r.lead_id, s.sequence_key, s.step_no, now() + make_interval(days => s.delay_days)
      from realty.nurture_sequences s where s.sequence_key = v_seq
    on conflict do nothing;
    insert into realty.lead_events (lead_id, event_type, detail, execution_id)
    values (r.lead_id, 'nurture_enrolled', jsonb_build_object('sequence', v_seq), p_exec);
    n := n + 1;
  end loop;
  return n;
end;
$$;

-- 2) Up to 3 available listings that fit the lead: same type, budget fit first, same area first.
create or replace function realty.match_listings(p_lead bigint, p_limit int default 3)
returns jsonb
language sql
stable
as $$
  with l as (
    select le.*,
           coalesce(nullif(nullif(le.property_type,'any'),'unknown'), x.property_type) as want_type,
           coalesce(nullif(le.preferred_area,''), x.area) as want_area,
           x.listing_code as inquired
      from realty.leads le
      left join lateral (select x.* from realty.inquiries i join realty.listings x on x.listing_code = i.listing_code
                          where i.lead_id = le.lead_id order by i.received_at desc limit 1) x on true
     where le.lead_id = p_lead)
  select coalesce(jsonb_agg(m.j order by m.rk), '[]'::jsonb) from (
    select to_jsonb(x) as j,
           row_number() over (order by
             (l.budget_max_php is null or coalesce(x.price_php, x.monthly_rent_php) between coalesce(l.budget_min_php,0)*0.85 and l.budget_max_php*1.15) desc,
             (x.area = l.want_area) desc,
             (x.listing_code = l.inquired) desc,
             coalesce(x.price_php, x.monthly_rent_php)) as rk
      from realty.listings x, l
     where x.status = 'available'
       and (l.want_type is null or x.property_type = l.want_type)
       and (l.budget_max_php is null or coalesce(x.price_php, x.monthly_rent_php) <= l.budget_max_php * 1.3)  -- never far above budget
  ) m where m.rk <= p_limit;
$$;

-- 3) One 05n run: enroll, apply stop rules, then return the due emails (with listings + one-time link tokens).
create or replace function realty.nurture_batch(p_limit int, p_exec text)
returns setof jsonb
language plpgsql
as $$
declare
  q record; l realty.leads%rowtype; s realty.nurture_sequences%rowtype;
  v_stop text; v_listings jsonb; v_links jsonb; v_view jsonb; v_agent text; v_enrolled int; v_book_code text; c record; v_tok uuid;
begin
  v_enrolled := realty.enroll_nurture(p_exec);

  for q in
    select * from realty.nurture_queue
     where status = 'pending' and due_at <= now()
     order by due_at
     limit p_limit
     for update skip locked
  loop
    select * into l from realty.leads where lead_id = q.lead_id;
    v_stop := case
      when l.unsubscribed then 'unsubscribed'
      when l.status in ('accepted','contacted','viewing_set','won','lost','unsubscribed','quarantined') then 'status ' || l.status
      when l.tier = 'hot' then 'lead is Hot now (agent handles it)'
      when l.email_norm is null or l.email_disposable or l.email_mx_ok is false then 'no usable email'
      when not l.consent then 'no consent'
    end;
    if v_stop is not null then
      -- stop the whole sequence for this lead, not only this step
      update realty.nurture_queue set status = 'cancelled', skip_reason = v_stop
       where lead_id = q.lead_id and status = 'pending';
      insert into realty.lead_events (lead_id, event_type, detail, execution_id)
      values (q.lead_id, 'nurture_stopped', jsonb_build_object('reason', v_stop, 'step', q.step_no), p_exec);
      continue;
    end if;

    select * into s from realty.nurture_sequences where sequence_key = q.sequence_key and step_no = q.step_no;
    v_listings := case when s.include_listings then realty.match_listings(q.lead_id, 3) else '[]'::jsonb end;

    -- one token per link; the token is the only key in the URL (no email or name in links)
    v_view := '[]'::jsonb;
    for c in select x->>'listing_code' as code from jsonb_array_elements(v_listings) x loop
      insert into realty.link_tokens (lead_id, action, listing_code) values (q.lead_id, 'view_listing', c.code) returning token into v_tok;
      v_view := v_view || jsonb_build_array(jsonb_build_object('listing_code', c.code, 'token', v_tok));
    end loop;
    v_book_code := coalesce(v_listings->0->>'listing_code',
                            (select i.listing_code from realty.inquiries i where i.lead_id = q.lead_id and i.listing_code is not null
                              order by i.received_at desc limit 1));
    v_links := jsonb_build_object('view', v_view);
    insert into realty.link_tokens (lead_id, action, listing_code) values (q.lead_id, 'book_viewing', v_book_code) returning token into v_tok;
    v_links := v_links || jsonb_build_object('book_viewing', v_tok);
    insert into realty.link_tokens (lead_id, action) values (q.lead_id, 'not_interested') returning token into v_tok;
    v_links := v_links || jsonb_build_object('not_interested', v_tok);
    insert into realty.link_tokens (lead_id, action) values (q.lead_id, 'unsubscribe') returning token into v_tok;
    v_links := v_links || jsonb_build_object('unsubscribe', v_tok);

    select a.full_name into v_agent from realty.agents a where a.agent_id = l.agent_id;
    update realty.nurture_queue set status = 'sending' where id = q.id;

    return next jsonb_build_object(
      'queue_id', q.id, 'lead_id', l.lead_id, 'lead_code', l.lead_code,
      'first_name', split_part(coalesce(l.full_name,''), ' ', 1),
      'agent_name', coalesce(split_part(v_agent, ' ', 1), 'our team'),
      'sequence_key', q.sequence_key, 'step_no', q.step_no,
      'subject_template', s.subject_template, 'body_template', s.body_template,
      'listings', v_listings, 'links', v_links, 'enrolled_this_run', v_enrolled);
  end loop;
end;
$$;

-- 4) 05s calls this after sending (or skipping) a nurture email.
create or replace function realty.finish_nurture_step(p_queue bigint, p_status text, p_reason text)
returns void
language sql
as $$
  update realty.nurture_queue
     set status = p_status, sent_at = case when p_status = 'sent' then now() end, skip_reason = p_reason
   where id = p_queue and p_queue > 0;
$$;

-- 5) 05t: one click on a tracked link. Points count only on the FIRST use of each token
--    (a double-click or an email scanner opening the link again changes nothing).
create or replace function realty.track_click(p_token text, p_exec text)
returns jsonb
language plpgsql
as $$
declare
  t realty.link_tokens%rowtype; l realty.leads%rowtype;
  v_first boolean; v_rule text; v_points int := 0; v_prev_tier text; v_r jsonb; v_promoted boolean := false;
  v_listing jsonb; v_agent jsonb; v_rank_old int; v_rank_new int;
begin
  if p_token is null or p_token !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then
    return jsonb_build_object('ok', false, 'reason', 'invalid');
  end if;
  select * into t from realty.link_tokens where token = p_token::uuid for update;
  if not found then return jsonb_build_object('ok', false, 'reason', 'invalid'); end if;
  if t.expires_at < now() then return jsonb_build_object('ok', false, 'reason', 'expired'); end if;

  v_first := t.use_count = 0;
  update realty.link_tokens set use_count = use_count + 1, first_used_at = coalesce(first_used_at, now()) where token = t.token;

  select * into l from realty.leads where lead_id = t.lead_id for update;
  v_prev_tier := l.tier;
  select to_jsonb(x) into v_listing from realty.listings x where x.listing_code = t.listing_code;

  if v_first then
    if t.action in ('not_interested','unsubscribe') then
      update realty.leads set unsubscribed = true,
             status = case when status in ('accepted','contacted','viewing_set','won') then status else 'unsubscribed' end,
             updated_at = now(), last_activity_at = now()
       where lead_id = l.lead_id;
      update realty.nurture_queue set status = 'cancelled', skip_reason = t.action
       where lead_id = l.lead_id and status = 'pending';
      insert into realty.lead_events (lead_id, event_type, detail, execution_id)
      values (l.lead_id, 'unsubscribed', jsonb_build_object('action', t.action), p_exec);
    else
      v_rule := case t.action when 'view_listing' then 'eng_view_listing' when 'book_viewing' then 'eng_book_viewing' end;
      select points into v_points from realty.scoring_rules
       where rule_key = v_rule and is_active and version = (select max(version) from realty.scoring_rules where is_active);
      v_points := coalesce(v_points, 0);
      update realty.leads set engagement_points = engagement_points + v_points,
             wants_viewing = case when t.action = 'book_viewing' then true else wants_viewing end,
             last_activity_at = now(), updated_at = now()
       where lead_id = l.lead_id;
      insert into realty.lead_events (lead_id, event_type, points_delta, detail, execution_id)
      values (l.lead_id, 'clicked', v_points, jsonb_build_object('action', t.action, 'listing_code', t.listing_code), p_exec);

      v_r := realty.score_lead(l.lead_id, null, null, 'rescore', p_exec);
      v_rank_old := case v_prev_tier when 'hot' then 3 when 'warm' then 2 else 1 end;
      v_rank_new := case v_r->>'tier' when 'hot' then 3 when 'warm' then 2 else 1 end;
      v_promoted := v_rank_new > v_rank_old;
      if v_promoted then
        insert into realty.lead_events (lead_id, event_type, detail, execution_id)
        values (l.lead_id, 'promoted', jsonb_build_object('from', v_prev_tier, 'to', v_r->>'tier', 'score', (v_r->>'score')::int, 'action', t.action), p_exec);
      end if;
      if v_r->>'tier' = 'hot' then
        update realty.nurture_queue set status = 'cancelled', skip_reason = 'lead is Hot now (agent handles it)'
         where lead_id = l.lead_id and status = 'pending';
      end if;
    end if;
  end if;

  select * into l from realty.leads where lead_id = t.lead_id;
  select jsonb_build_object('agent_id', a.agent_id, 'full_name', a.full_name, 'telegram_chat_id', a.telegram_chat_id)
    into v_agent from realty.agents a where a.agent_id = l.agent_id;

  return jsonb_build_object(
    'ok', true, 'action', t.action, 'first_use', v_first, 'points', v_points,
    'lead_id', l.lead_id, 'lead_code', l.lead_code, 'first_name', split_part(coalesce(l.full_name,''), ' ', 1),
    'score', l.score, 'tier', l.tier, 'previous_tier', v_prev_tier, 'promoted', v_promoted,
    -- tell a human only when it matters: a NEW "book viewing" click, or a tier jump
    'alert', v_first and (t.action = 'book_viewing' or v_promoted),
    'listing', v_listing, 'agent', v_agent);
end;
$$;

grant execute on function realty.enroll_nurture(text) to n8n_lunhaw;
grant execute on function realty.match_listings(bigint, int) to n8n_lunhaw;
grant execute on function realty.nurture_batch(int, text) to n8n_lunhaw;
grant execute on function realty.finish_nurture_step(bigint, text, text) to n8n_lunhaw;
grant execute on function realty.track_click(text, text) to n8n_lunhaw;
