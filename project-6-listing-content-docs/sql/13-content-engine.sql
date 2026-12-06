-- 13 - Listing Content Engine helpers (Project 6, section 6.3)
-- Applied as migration realty_17_content_engine.
-- Two functions keep the engine's database work atomic:
--   realty.start_content_job(jsonb)  -> save/refresh the listing, open a new content version, return facts + rules
--   realty.finish_content_job(...)   -> store the AI pack + guardrail result, set the status

alter table realty.listing_content
  add column if not exists source_event_id text,
  add column if not exists attempts integer not null default 0,
  add column if not exists revision_note text;

create unique index if not exists listing_content_source_event_uq
  on realty.listing_content (source_event_id) where source_event_id is not null;

create or replace function realty.start_content_job(p jsonb)
returns jsonb
language plpgsql
as $$
declare
  v_code      text := nullif(trim(p->>'listing_code'), '');
  v_action    text := coalesce(nullif(p->>'action', ''), 'new');
  v_event     text := nullif(p->>'source_event_id', '');
  v_prefix    text;
  v_next      int;
  v_version   int;
  v_max_rev   int;
  v_rules_ver int;
  v_content   bigint;
  v_existing  realty.listing_content;
  l           realty.listings;
  v_rules     jsonb;
begin
  -- 1. Idempotency: the same form submission twice = same answer, no second AI call.
  if v_event is not null then
    select * into v_existing from realty.listing_content where source_event_id = v_event;
    if found then
      return jsonb_build_object('duplicate', true, 'listing_code', v_existing.listing_code,
        'version', v_existing.version, 'content_id', v_existing.content_id, 'status', v_existing.status);
    end if;
  end if;

  if v_action = 'new' then
    -- 2a. New listing: make the next code for its type (LR-CDO-0xx, LR-HL-0xx, LR-LOT-0xx, LR-RNT-0xx).
    if v_code is null then
      v_prefix := case p->>'property_type' when 'condo' then 'LR-CDO-' when 'house_lot' then 'LR-HL-'
                    when 'lot' then 'LR-LOT-' when 'rental' then 'LR-RNT-' end;
      if v_prefix is null then raise exception 'unknown property_type %', p->>'property_type'; end if;
      perform pg_advisory_xact_lock(hashtext(v_prefix));   -- two forms at once cannot get the same code
      select coalesce(max(substring(listing_code from '(\d+)$')::int), 0) + 1 into v_next
        from realty.listings where listing_code like v_prefix || '%';
      v_code := v_prefix || lpad(v_next::text, 3, '0');
    end if;

    insert into realty.listings as t (listing_code, title, property_type, area, city, price_php, monthly_rent_php,
      bedrooms, floor_area_sqm, lot_area_sqm, pagibig_ok, status, highlights, features, agent_id, photo_url,
      content_status, updated_at)
    values (v_code, p->>'title', p->>'property_type', lower(p->>'area'), p->>'city',
      nullif(p->>'price_php', '')::numeric, nullif(p->>'monthly_rent_php', '')::numeric,
      nullif(p->>'bedrooms', '')::int, nullif(p->>'floor_area_sqm', '')::numeric, nullif(p->>'lot_area_sqm', '')::numeric,
      coalesce((p->>'pagibig_ok')::boolean, false), 'available', nullif(p->>'highlights', ''),
      coalesce(array(select jsonb_array_elements_text(p->'features')), '{}'), nullif(p->>'agent_id', ''),
      nullif(p->>'photo_url', ''), 'generating', now())
    on conflict (listing_code) do update set
      title = excluded.title, property_type = excluded.property_type, area = excluded.area, city = excluded.city,
      price_php = excluded.price_php, monthly_rent_php = excluded.monthly_rent_php, bedrooms = excluded.bedrooms,
      floor_area_sqm = excluded.floor_area_sqm, lot_area_sqm = excluded.lot_area_sqm, pagibig_ok = excluded.pagibig_ok,
      highlights = excluded.highlights, features = excluded.features,
      agent_id = coalesce(excluded.agent_id, t.agent_id), photo_url = coalesce(excluded.photo_url, t.photo_url),
      content_status = 'generating', updated_at = now();
  else
    -- 2b. Regenerate (revision): the listing must already exist; facts come from the table, not the request.
    if v_code is null or not exists (select 1 from realty.listings where listing_code = v_code) then
      return jsonb_build_object('duplicate', false, 'error', 'listing_not_found', 'listing_code', v_code);
    end if;
    update realty.listings set content_status = 'generating', updated_at = now() where listing_code = v_code;
  end if;

  select * into l from realty.listings where listing_code = v_code;

  -- 3. Open the next version. Older open versions are superseded (only one version waits for approval).
  select coalesce(max(version), 0) + 1 into v_version from realty.listing_content where listing_code = v_code;
  update realty.listing_content set status = 'superseded'
   where listing_code = v_code and status in ('draft', 'pending_approval', 'changes_requested');

  select coalesce((value #>> '{}')::int, 2) into v_max_rev from realty.app_settings where key = 'max_content_revisions';
  select max(version) into v_rules_ver from realty.content_rules where is_active;

  insert into realty.listing_content (listing_code, version, rules_version, pack, guardrail, ai_status, status,
    requested_by, execution_id, source_event_id, revision_note)
  values (v_code, v_version, v_rules_ver, '{}'::jsonb, '{}'::jsonb, 'ok', 'draft',
    nullif(p->>'requested_by', ''), nullif(p->>'execution_id', ''), v_event, nullif(p->>'revision_note', ''))
  returning content_id into v_content;

  select jsonb_agg(jsonb_build_object('key', rule_key, 'type', rule_type, 'value', value,
           'max_chars', max_chars, 'max_hashtags', max_hashtags) order by rule_type, rule_key)
    into v_rules from realty.content_rules where version = v_rules_ver and is_active;

  return jsonb_build_object(
    'duplicate', false, 'is_new_listing', v_action = 'new', 'listing_code', v_code, 'version', v_version,
    'content_id', v_content, 'max_revisions', coalesce(v_max_rev, 2), 'rules_version', v_rules_ver, 'rules', v_rules,
    'revision_note', nullif(p->>'revision_note', ''),
    'facts', jsonb_build_object(
      'listing_code', l.listing_code, 'title', l.title, 'property_type', l.property_type, 'area', l.area, 'city', l.city,
      'price_php', l.price_php, 'monthly_rent_php', l.monthly_rent_php, 'bedrooms', l.bedrooms,
      'floor_area_sqm', l.floor_area_sqm, 'lot_area_sqm', l.lot_area_sqm, 'pagibig_ok', l.pagibig_ok,
      'features', to_jsonb(l.features), 'highlights', l.highlights, 'agent_id', l.agent_id,
      'agent_name', (select full_name from realty.agents a where a.agent_id = l.agent_id), 'photo_url', l.photo_url));
end;
$$;

create or replace function realty.finish_content_job(p_content_id bigint, p_pack jsonb, p_guardrail jsonb,
  p_ai_status text, p_status text, p_attempts int)
returns jsonb
language plpgsql
as $$
declare
  c realty.listing_content;
begin
  update realty.listing_content
     set pack = coalesce(p_pack, '{}'::jsonb), guardrail = coalesce(p_guardrail, '{}'::jsonb),
         ai_status = p_ai_status, status = p_status, attempts = p_attempts
   where content_id = p_content_id
  returning * into c;
  if not found then raise exception 'content % not found', p_content_id; end if;
  update realty.listings set content_status = p_status, updated_at = now() where listing_code = c.listing_code;
  return jsonb_build_object('content_id', c.content_id, 'listing_code', c.listing_code, 'version', c.version,
    'status', c.status, 'ai_status', c.ai_status, 'attempts', c.attempts);
end;
$$;

grant execute on function realty.start_content_job(jsonb) to n8n_lunhaw;
grant execute on function realty.finish_content_job(bigint, jsonb, jsonb, text, text, int) to n8n_lunhaw;
