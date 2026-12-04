-- Section 5.7 — numbers for the weekly broker digest (05d). One call, one JSON. No AI.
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
                                      else 'Hot, assigned but not accepted' end) order by score desc), '[]'::jsonb)
                        from realty.leads where status = 'needs_review' or (tier = 'hot' and status = 'assigned' and assigned_at < now() - interval '1 hour')),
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

grant execute on function realty.weekly_digest(int) to n8n_lunhaw;
