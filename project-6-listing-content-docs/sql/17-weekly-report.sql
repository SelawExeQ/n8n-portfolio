-- Project 6, section 6.7: weekly content & documents report (used by 06r).
-- Migration realty_22_weekly_report. Read-only: it only SELECTs.
-- One call returns everything the Telegram message needs, so the workflow stays simple.
create or replace function realty.content_docs_weekly(p_days int default 7)
returns jsonb
language sql
stable
set search_path = realty, public
as $$
with w as (select now() - make_interval(days => greatest(1, least(coalesce(p_days, 7), 90))) as since),
c as (select lc.* from listing_content lc, w where lc.created_at >= w.since),
d as (select dd.* from documents dd, w where dd.created_at >= w.since),
fa_all as (select field, count(*) n, count(*) filter (where correct) ok from field_accuracy group by field),
fa_week as (select count(*) n, count(*) filter (where correct) ok from field_accuracy f, w where f.created_at >= w.since)
select jsonb_build_object(
  'days', greatest(1, least(coalesce(p_days, 7), 90)),
  'since', (select since from w),
  'content', jsonb_build_object(
    'versions', (select count(*) from c),
    'listings', (select count(distinct listing_code) from c),
    'published', (select count(*) from listing_content lc, w where lc.published_at >= w.since),
    'broker_revisions', (select count(*) from c where source_event_id like 'rev-%'),
    'guardrail_retries', (select count(*) from c where ai_status = 'retried'),
    'ai_failed', (select count(*) from c where ai_status = 'failed'),
    'median_minutes_to_publish', (select round(percentile_cont(0.5) within group (order by extract(epoch from (published_at - created_at)) / 60)::numeric, 1)
                                  from listing_content lc, w where lc.published_at >= w.since)
  ),
  'documents', jsonb_build_object(
    'received', (select count(*) from d),
    'by_type', coalesce((select jsonb_object_agg(doc_type, n) from (select coalesce(doc_type, 'unknown') doc_type, count(*) n from d group by 1) x), '{}'::jsonb),
    'by_status', coalesce((select jsonb_object_agg(status, n) from (select status, count(*) n from d group by 1) x), '{}'::jsonb),
    'read_by_vision', (select count(*) from d where extraction_method = 'vision'),
    'duplicates_blocked', (select count(*) from deal_events e, w where e.event_type = 'doc_duplicate' and e.created_at >= w.since),
    'median_hours_to_review', (select round(percentile_cont(0.5) within group (order by extract(epoch from (reviewed_at - created_at)) / 3600)::numeric, 1)
                               from documents dd, w where dd.reviewed_at >= w.since)
  ),
  'deals', jsonb_build_object(
    'offers', (select count(*) from deal_events e, w where e.event_type = 'offer_received' and e.created_at >= w.since),
    'reservations', (select count(*) from deal_events e, w where e.event_type = 'reservation_received' and e.created_at >= w.since),
    'listings_under_offer', (select count(*) from listings where status = 'under_offer'),
    'listings_reserved', (select count(*) from listings where status = 'reserved')
  ),
  'accuracy', jsonb_build_object(
    'week_fields', (select n from fa_week),
    'week_correct', (select ok from fa_week),
    'all_fields', (select coalesce(sum(n), 0) from fa_all),
    'all_correct', (select coalesce(sum(ok), 0) from fa_all),
    -- fields the AI got wrong at least once, worst first: these are the ones to double-check
    'weak_fields', coalesce((select jsonb_agg(jsonb_build_object('field', field, 'ok', ok, 'n', n) order by ok::numeric / n, n desc)
                             from fa_all where ok < n), '[]'::jsonb)
  ),
  'stuck', jsonb_build_object(
    -- latest version per listing only, and only when that latest version is stuck at needs_human
    'content_needs_human', coalesce((select jsonb_agg(jsonb_build_object('listing_code', listing_code, 'version', version, 'ai_status', ai_status) order by created_at)
                                     from (select distinct on (listing_code) * from listing_content order by listing_code, version desc) latest
                                     where status = 'needs_human'), '[]'::jsonb),
    'content_waiting_approval', (select count(*) from listing_content where status = 'pending_approval' and created_at < now() - interval '1 day'),
    'docs_waiting_review', coalesce((select jsonb_agg(jsonb_build_object('doc_code', doc_code, 'doc_type', doc_type, 'hours', round(extract(epoch from (now() - created_at)) / 3600), 'link_expired', review_expires_at < now()) order by created_at)
                                     from documents where status = 'pending_review'), '[]'::jsonb)
  )
);
$$;

revoke all on function realty.content_docs_weekly(int) from public;
grant execute on function realty.content_docs_weekly(int) to n8n_lunhaw;
