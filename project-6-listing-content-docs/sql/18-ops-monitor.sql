-- Project 6, section 6.7: Lab Ops Monitor (capstone, workflow 06o).
-- Migration realty_23_ops_monitor.
-- 06o collects n8n executions for ALL six projects into realty.ops_runs and gets one health summary back.
-- Source of the executions:
--   * n8n_api  : the n8n public API (self-hosted, or a paid Cloud plan). The real design.
--   * snapshot : a JSON copy of real executions taken through the n8n MCP connection, committed to the repo
--                (samples/ops-snapshot/), because the Cloud free trial locks the public API ("Upgrade to use API").
--                (realty_23 also created an empty realty.ops_snapshot table; it is unused. Drop it with: drop table if exists realty.ops_snapshot;)
-- Both sources have the SAME shape as the API, so everything after the source switch is identical.

create index if not exists ops_runs_started_idx on realty.ops_runs (started_at);

-- Save runs (idempotent: execution_id is the primary key, so re-collecting the same week is safe)
-- and return the health summary for the last p_days.
-- p_runs:      [{execution_id, workflow_id, workflow_name, project, status, mode, started_at, stopped_at}]
-- p_published: [{id, name, project}]  published (active) workflows, to spot ones with no runs
create or replace function realty.save_ops_runs(p_runs jsonb, p_published jsonb, p_days int default 7, p_source text default 'n8n_api')
returns jsonb
language plpgsql
set search_path = realty, public
as $$
declare
  v_saved int;
  v_since timestamptz;
  v jsonb;
begin
  -- live API: the window ends now; snapshot: it ends at the newest run in the snapshot
  select case when p_source = 'snapshot' then coalesce(max(nullif(r->>'started_at', '')::timestamptz), now()) else now() end
           - make_interval(days => greatest(1, least(coalesce(p_days, 7), 90)))
    into v_since
  from jsonb_array_elements(coalesce(p_runs, '[]'::jsonb)) r;

  with src as (
    select r->>'execution_id' execution_id, r->>'workflow_id' workflow_id, r->>'workflow_name' workflow_name,
           r->>'project' project, coalesce(r->>'status', 'unknown') status, r->>'mode' mode,
           nullif(r->>'started_at', '')::timestamptz started_at, nullif(r->>'stopped_at', '')::timestamptz stopped_at
    from jsonb_array_elements(coalesce(p_runs, '[]'::jsonb)) r
    where coalesce(r->>'execution_id', '') <> '' and coalesce(r->>'workflow_id', '') <> ''
  ), up as (
    insert into ops_runs (execution_id, workflow_id, workflow_name, project, status, mode, started_at, stopped_at, duration_ms, collected_at)
    select execution_id, workflow_id, workflow_name, project, status, mode, started_at, stopped_at,
           case when stopped_at is not null and started_at is not null then (extract(epoch from (stopped_at - started_at)) * 1000)::int end, now()
    from src
    on conflict (execution_id) do update set
      status = excluded.status, stopped_at = excluded.stopped_at, duration_ms = excluded.duration_ms,
      workflow_name = excluded.workflow_name, project = excluded.project, collected_at = now()
    returning 1
  )
  select count(*) into v_saved from up;

  with w as (select * from ops_runs where started_at >= v_since),
  per as (
    select project,
           count(*) runs,
           count(*) filter (where mode = 'manual') test_runs,
           count(*) filter (where mode <> 'manual') live_runs,
           count(*) filter (where status in ('error', 'crashed')) failed,
           count(*) filter (where status in ('error', 'crashed') and mode <> 'manual') live_failed,
           count(distinct workflow_id) workflows,
           round((percentile_cont(0.5) within group (order by duration_ms) / 1000.0)::numeric, 1) median_s,
           round(max(duration_ms) / 60000.0, 1) max_min
    from w group by project
  )
  select jsonb_build_object(
    'source', p_source,
    'days', greatest(1, least(coalesce(p_days, 7), 90)),
    'saved', v_saved,
    'totals', (select jsonb_build_object('runs', count(*), 'live_runs', count(*) filter (where mode <> 'manual'),
                 'failed', count(*) filter (where status in ('error', 'crashed')),
                 'live_failed', count(*) filter (where status in ('error', 'crashed') and mode <> 'manual'),
                 'error_handler_runs', count(*) filter (where mode = 'error')) from w),
    'projects', coalesce((select jsonb_agg(to_jsonb(per) order by project) from per), '[]'::jsonb),
    'failures', coalesce((select jsonb_agg(jsonb_build_object('execution_id', execution_id, 'workflow', workflow_name, 'mode', mode, 'started_at', started_at) order by started_at desc)
                          from (select * from w where status in ('error', 'crashed') and mode <> 'manual' order by started_at desc limit 8) f), '[]'::jsonb),
    'stuck', coalesce((select jsonb_agg(jsonb_build_object('execution_id', execution_id, 'workflow', workflow_name, 'status', status, 'started_at', started_at))
                       from ops_runs where status in ('running', 'waiting', 'new') and started_at < now() - interval '1 day'), '[]'::jsonb),
    'quiet', coalesce((select jsonb_agg(p->>'name' order by p->>'name')
                       from jsonb_array_elements(coalesce(p_published, '[]'::jsonb)) p
                       where not exists (select 1 from w where w.workflow_id = p->>'id')), '[]'::jsonb)
  ) into v;
  return v;
end $$;

revoke all on function realty.save_ops_runs(jsonb, jsonb, int, text) from public;
grant execute on function realty.save_ops_runs(jsonb, jsonb, int, text) to n8n_lunhaw;
