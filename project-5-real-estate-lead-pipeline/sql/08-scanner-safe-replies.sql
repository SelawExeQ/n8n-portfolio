-- Section 5.6 fixes: scanner-safe links + reply detection.
-- 1) Email security scanners open every link in an email. So:
--    - Unsubscribe / Not interested / Book a viewing need a CONFIRM button (a POST). A GET only shows the page.
--    - "View details" counts only if it happens 60+ seconds after the email was sent (scanners click within seconds).
-- 2) A lead who REPLIES to a nurture email: +10 (rule eng_reply), nurture stops, the agent is alerted.


create or replace function realty.track_click(p_token text, p_exec text, p_confirm boolean)
returns jsonb
language plpgsql
as $$
declare
  t realty.link_tokens%rowtype; l realty.leads%rowtype;
  v_first boolean; v_rule text; v_points int := 0; v_prev_tier text; v_r jsonb; v_promoted boolean := false;
  v_listing jsonb; v_agent jsonb; v_rank_old int; v_rank_new int; v_ignored text;
begin
  if p_token is null or p_token !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then
    return jsonb_build_object('ok', false, 'reason', 'invalid');
  end if;
  select * into t from realty.link_tokens where token = p_token::uuid for update;
  if not found then return jsonb_build_object('ok', false, 'reason', 'invalid'); end if;
  if t.expires_at < now() then return jsonb_build_object('ok', false, 'reason', 'expired'); end if;

  select * into l from realty.leads where lead_id = t.lead_id for update;
  select to_jsonb(x) into v_listing from realty.listings x where x.listing_code = t.listing_code;

  -- strong actions: a GET only shows a confirm page; nothing is counted or changed
  if t.action in ('not_interested','unsubscribe','book_viewing') and not p_confirm then
    return jsonb_build_object('ok', true, 'needs_confirm', true, 'action', t.action, 'token', t.token,
      'already_done', t.use_count > 0, 'lead_code', l.lead_code,
      'first_name', split_part(coalesce(l.full_name,''), ' ', 1), 'listing', v_listing, 'alert', false);
  end if;

  v_first := t.use_count = 0;
  update realty.link_tokens set use_count = use_count + 1, first_used_at = coalesce(first_used_at, now()) where token = t.token;
  v_prev_tier := l.tier;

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
    elsif t.action = 'view_listing' and now() - t.created_at < interval '60 seconds' then
      v_ignored := 'too fast after sending (probably an email scanner)';
      insert into realty.lead_events (lead_id, event_type, detail, execution_id)
      values (l.lead_id, 'click_ignored', jsonb_build_object('action', t.action, 'reason', v_ignored), p_exec);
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
    'ok', true, 'needs_confirm', false, 'action', t.action, 'first_use', v_first, 'points', v_points, 'ignored', v_ignored,
    'lead_id', l.lead_id, 'lead_code', l.lead_code, 'first_name', split_part(coalesce(l.full_name,''), ' ', 1),
    'score', l.score, 'tier', l.tier, 'previous_tier', v_prev_tier, 'promoted', v_promoted,
    'alert', v_first and v_ignored is null and (t.action = 'book_viewing' or v_promoted),
    'listing', v_listing, 'agent', v_agent);
end;
$$;

-- 2) Reply detection. Matches the SENDER address to a lead. Stores only the Gmail message id (not the email text).
create or replace function realty.record_reply(p_from_email text, p_message_id text, p_exec text)
returns jsonb
language plpgsql
as $$
declare
  l realty.leads%rowtype; v_id bigint; v_points int; v_prev_tier text; v_r jsonb; v_promoted boolean; v_agent jsonb;
begin
  select * into l from realty.leads where email_norm = lower(trim(p_from_email)) for update;
  if not found then return jsonb_build_object('matched', false); end if;
  if exists (select 1 from realty.lead_events e where e.lead_id = l.lead_id and e.event_type = 'replied'
              and e.detail->>'message_id' = p_message_id) then
    return jsonb_build_object('matched', true, 'duplicate', true, 'lead_code', l.lead_code, 'alert', false);
  end if;
  v_id := l.lead_id;

  v_prev_tier := l.tier;
  select points into v_points from realty.scoring_rules
   where rule_key = 'eng_reply' and is_active and version = (select max(version) from realty.scoring_rules where is_active);
  v_points := coalesce(v_points, 0);

  update realty.leads set engagement_points = engagement_points + v_points, last_activity_at = now(), updated_at = now()
   where lead_id = l.lead_id;
  insert into realty.lead_events (lead_id, event_type, points_delta, detail, execution_id)
  values (l.lead_id, 'replied', v_points, jsonb_build_object('message_id', p_message_id), p_exec);
  -- a real conversation started: no more automatic nurture emails
  update realty.nurture_queue set status = 'cancelled', skip_reason = 'lead replied'
   where lead_id = l.lead_id and status = 'pending';

  v_r := realty.score_lead(l.lead_id, null, null, 'rescore', p_exec);
  v_promoted := (case v_r->>'tier' when 'hot' then 3 when 'warm' then 2 else 1 end)
              > (case v_prev_tier when 'hot' then 3 when 'warm' then 2 else 1 end);
  if v_promoted then
    insert into realty.lead_events (lead_id, event_type, detail, execution_id)
    values (l.lead_id, 'promoted', jsonb_build_object('from', v_prev_tier, 'to', v_r->>'tier', 'score', (v_r->>'score')::int, 'action', 'reply'), p_exec);
  end if;

  select * into l from realty.leads where lead_id = v_id;
  select jsonb_build_object('agent_id', a.agent_id, 'full_name', a.full_name, 'telegram_chat_id', a.telegram_chat_id)
    into v_agent from realty.agents a where a.agent_id = l.agent_id;
  return jsonb_build_object('matched', true, 'duplicate', false, 'action', 'reply', 'points', v_points,
    'lead_id', l.lead_id, 'lead_code', l.lead_code, 'first_name', split_part(coalesce(l.full_name,''), ' ', 1),
    'score', l.score, 'tier', l.tier, 'previous_tier', v_prev_tier, 'promoted', v_promoted,
    'unsubscribed', l.unsubscribed, 'alert', true, 'agent', v_agent);
end;
$$;

-- the old 2-argument version (5.6) now just means "not confirmed" (kept instead of dropped: no destructive change)
create or replace function realty.track_click(p_token text, p_exec text)
returns jsonb language sql as $$ select realty.track_click(p_token, p_exec, false); $$;

grant execute on function realty.track_click(text, text, boolean) to n8n_lunhaw;
grant execute on function realty.record_reply(text, text, text) to n8n_lunhaw;
