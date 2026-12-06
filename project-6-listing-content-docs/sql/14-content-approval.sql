-- 14 - Content approval + publishing (Project 6, section 6.4). Applied as migration realty_18_content_approval.

-- Everything the approval workflow (06a) needs for ONE content version, in one call.
create or replace function realty.content_job(p_content_id bigint)
returns jsonb
language sql stable
as $$
  select jsonb_build_object(
    'content_id', c.content_id, 'listing_code', c.listing_code, 'version', c.version, 'status', c.status,
    'pack', c.pack, 'revision_note', c.revision_note, 'requested_by', c.requested_by,
    'is_latest', c.version = (select max(version) from realty.listing_content x where x.listing_code = c.listing_code),
    'listing', jsonb_build_object('title', l.title, 'property_type', l.property_type, 'area', l.area, 'city', l.city,
       'price_php', l.price_php, 'monthly_rent_php', l.monthly_rent_php, 'bedrooms', l.bedrooms,
       'floor_area_sqm', l.floor_area_sqm, 'lot_area_sqm', l.lot_area_sqm, 'photo_url', l.photo_url, 'agent_id', l.agent_id),
    'agent_name', (select full_name from realty.agents a where a.agent_id = l.agent_id),
    'drive', (select value from realty.app_settings where key = 'drive_setup'),
    'timeout_min', coalesce((select (value #>> '{}')::int from realty.app_settings where key = 'approval_timeout_min'), 30),
    'max_revisions', coalesce((select (value #>> '{}')::int from realty.app_settings where key = 'max_content_revisions'), 2),
    -- Only broker change requests count toward the limit (versions made by 06a, source_event_id 'rev-...').
    -- AI failures and manual re-runs do not. The count restarts after the last published version.
    'revisions_used', (select count(*) from realty.listing_content r
       where r.listing_code = c.listing_code and r.version <= c.version and r.source_event_id like 'rev-%'
         and r.version > coalesce((select max(p.version) from realty.listing_content p
              where p.listing_code = c.listing_code and p.status = 'published' and p.version < c.version), 0)))
  from realty.listing_content c join realty.listings l on l.listing_code = c.listing_code
  where c.content_id = p_content_id;
$$;

-- One door for every decision: approved, published, changes_requested, needs_human.
-- Only the latest version can change, and a published version cannot be changed again.
create or replace function realty.set_content_status(p_content_id bigint, p_status text, p_note text default null,
  p_flyer_file_id text default null, p_flyer_url text default null)
returns jsonb
language plpgsql
as $$
declare
  c realty.listing_content;
begin
  select * into c from realty.listing_content where content_id = p_content_id for update;
  if not found then raise exception 'content % not found', p_content_id; end if;
  if c.status in ('published', 'superseded') and p_status <> c.status then
    return jsonb_build_object('ok', false, 'reason', 'already ' || c.status, 'content_id', c.content_id, 'status', c.status);
  end if;
  update realty.listing_content set
    status = p_status,
    approver_note = coalesce(p_note, approver_note),
    flyer_file_id = coalesce(p_flyer_file_id, flyer_file_id),
    flyer_url = coalesce(p_flyer_url, flyer_url),
    decided_at = case when p_status in ('approved', 'changes_requested', 'needs_human', 'published') then coalesce(decided_at, now()) else decided_at end,
    published_at = case when p_status = 'published' then now() else published_at end
  where content_id = p_content_id
  returning * into c;
  update realty.listings set content_status = p_status, updated_at = now() where listing_code = c.listing_code;
  return jsonb_build_object('ok', true, 'content_id', c.content_id, 'listing_code', c.listing_code, 'version', c.version,
    'status', c.status, 'decided_at', c.decided_at, 'published_at', c.published_at);
end;
$$;

grant execute on function realty.content_job(bigint) to n8n_lunhaw;
grant execute on function realty.set_content_status(bigint, text, text, text, text) to n8n_lunhaw;
