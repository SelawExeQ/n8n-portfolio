-- Section 5.5 — assignment + SLA helpers (all called by 05a / 05s).
-- Agents are fictional, so in TEST_MODE every Telegram offer goes to Kel's chat.
-- telegram_chat_id is where a REAL agent's offers would go after TEST_MODE is switched off.
alter table realty.agents add column if not exists telegram_chat_id text;

-- One JSON "card" with everything a message needs: lead, agent, latest listing, latest message.
create or replace function realty.lead_card(p_lead bigint)
returns jsonb
language sql
stable
as $$
  select jsonb_build_object(
    'lead', to_jsonb(l) - 'score_reasons',
    'reasons', coalesce(l.score_reasons, '[]'::jsonb),
    'first_name', split_part(coalesce(l.full_name, ''), ' ', 1),
    'agent', (select jsonb_build_object('agent_id', a.agent_id, 'full_name', a.full_name, 'telegram_chat_id', a.telegram_chat_id)
                from realty.agents a where a.agent_id = l.agent_id),
    'inquiry', (select jsonb_build_object('inquiry_id', i.inquiry_id, 'source', i.source, 'listing_code', i.listing_code,
                                          'message_masked', i.message_masked, 'received_at', i.received_at)
                  from realty.inquiries i where i.lead_id = l.lead_id order by i.received_at desc limit 1),
    'listing', (select to_jsonb(x) from realty.inquiries i join realty.listings x on x.listing_code = i.listing_code
                 where i.lead_id = l.lead_id order by i.received_at desc limit 1),
    'open_offer', (select jsonb_build_object('assignment_id', s.assignment_id, 'agent_id', s.agent_id, 'offered_at', s.offered_at)
                     from realty.assignments s where s.lead_id = l.lead_id and s.outcome = 'pending'
                    order by s.offered_at desc limit 1))
  from realty.leads l where l.lead_id = p_lead;
$$;

-- Pick the next agent (round-robin, row lock) and record the offer.
-- p_pending = true for Hot leads (agent must Accept within the SLA); false = assigned directly ("auto").
create or replace function realty.offer_lead(
  p_lead bigint, p_exclude text[], p_attempt int, p_pending boolean, p_sla int, p_exec text)
returns jsonb
language plpgsql
as $$
declare
  l       realty.leads%rowtype;
  v_agent text;
  v_name  text;
  v_how   text;
  v_asg   bigint;
begin
  select * into l from realty.leads where lead_id = p_lead for update;
  if not found then raise exception 'lead % not found', p_lead; end if;

  select a.agent_id, a.full_name, a.matched_on into v_agent, v_name, v_how
    from realty.assign_next_agent(
           -- type and area: what the lead said, else the listing they asked about (migration realty_08)
           coalesce(nullif(nullif(l.property_type, 'any'), 'unknown'), (select x.property_type from realty.inquiries i join realty.listings x on x.listing_code = i.listing_code where i.lead_id = l.lead_id order by i.received_at desc limit 1), 'unknown'),
           coalesce(nullif(l.preferred_area, ''), (select x.area from realty.inquiries i join realty.listings x on x.listing_code = i.listing_code where i.lead_id = l.lead_id order by i.received_at desc limit 1)),
           coalesce(p_exclude, '{}')) a;

  if v_agent is null then
    return jsonb_build_object('found', false, 'lead_id', p_lead, 'lead_code', l.lead_code, 'attempt', p_attempt);
  end if;

  insert into realty.assignments (lead_id, agent_id, attempt_no, tier, sla_minutes, outcome, execution_id)
  values (p_lead, v_agent, p_attempt, l.tier, case when p_pending then p_sla end,
          case when p_pending then 'pending' else 'auto' end, p_exec)
  returning assignment_id into v_asg;

  update realty.leads set agent_id = v_agent, assigned_at = now(),
         status = case when status in ('new','scored','assigned','needs_review') then 'assigned' else status end,
         updated_at = now()
   where lead_id = p_lead;

  insert into realty.lead_events (lead_id, event_type, detail, execution_id)
  values (p_lead, 'assigned', jsonb_build_object('agent_id', v_agent, 'matched_on', v_how, 'attempt', p_attempt,
          'assignment_id', v_asg, 'mode', case when p_pending then 'offer_with_sla' else 'auto' end, 'sla_minutes', p_sla), p_exec);

  return jsonb_build_object('found', true, 'lead_id', p_lead, 'lead_code', l.lead_code, 'assignment_id', v_asg,
                            'agent_id', v_agent, 'agent_name', v_name, 'matched_on', v_how, 'attempt', p_attempt);
end;
$$;

-- Record what the agent did with a Hot offer: accepted | declined | timeout.
create or replace function realty.record_offer(p_assignment bigint, p_outcome text, p_exec text)
returns jsonb
language plpgsql
as $$
declare
  s realty.assignments%rowtype;
  v_mins numeric;
begin
  if p_outcome not in ('accepted','declined','timeout') then raise exception 'bad outcome %', p_outcome; end if;
  update realty.assignments set outcome = p_outcome, responded_at = now()
   where assignment_id = p_assignment and outcome = 'pending'
  returning * into s;
  if not found then
    return jsonb_build_object('updated', false, 'assignment_id', p_assignment);
  end if;
  v_mins := round(extract(epoch from (s.responded_at - s.offered_at)) / 60.0, 1);

  if p_outcome = 'accepted' then
    update realty.leads set status = 'accepted', accepted_at = now(), updated_at = now() where lead_id = s.lead_id;
  end if;

  insert into realty.lead_events (lead_id, event_type, detail, execution_id)
  values (s.lead_id, case p_outcome when 'accepted' then 'accepted' when 'timeout' then 'sla_timeout' else 'declined' end,
          jsonb_build_object('agent_id', s.agent_id, 'assignment_id', s.assignment_id, 'attempt', s.attempt_no, 'minutes', v_mins), p_exec);

  return jsonb_build_object('updated', true, 'assignment_id', s.assignment_id, 'lead_id', s.lead_id,
                            'agent_id', s.agent_id, 'outcome', p_outcome, 'minutes', v_mins);
end;
$$;

-- Nobody accepted in time (or no agent free): hand the lead to the broker.
create or replace function realty.escalate_lead(p_lead bigint, p_tried text[], p_exec text)
returns jsonb
language plpgsql
as $$
declare v_code text;
begin
  update realty.leads set agent_id = null, status = 'needs_review', needs_review = true, updated_at = now()
   where lead_id = p_lead returning lead_code into v_code;
  insert into realty.lead_events (lead_id, event_type, detail, execution_id)
  values (p_lead, 'escalated', jsonb_build_object('tried_agents', p_tried), p_exec);
  return jsonb_build_object('lead_id', p_lead, 'lead_code', v_code, 'tried_agents', p_tried);
end;
$$;

grant execute on function realty.lead_card(bigint) to n8n_lunhaw;
grant execute on function realty.offer_lead(bigint, text[], int, boolean, int, text) to n8n_lunhaw;
grant execute on function realty.record_offer(bigint, text, text) to n8n_lunhaw;
grant execute on function realty.escalate_lead(bigint, text[], text) to n8n_lunhaw;
