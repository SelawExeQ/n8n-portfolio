-- Least-privilege login for n8n. Replace <PASSWORD> (the real one lives only in db-password.local.txt).
-- n8n connects through the Supabase session pooler as user  n8n_lunhaw.<project-ref>
do $$ begin
  if not exists (select 1 from pg_roles where rolname = 'n8n_lunhaw') then
    create role n8n_lunhaw login password '<PASSWORD>';
  end if;
end $$;

grant usage on schema realty to n8n_lunhaw;
grant select, insert, update, delete on all tables in schema realty to n8n_lunhaw;
grant usage, select on all sequences in schema realty to n8n_lunhaw;
grant execute on function realty.assign_next_agent(text, text, text[]) to n8n_lunhaw;
alter role n8n_lunhaw set search_path = realty;

-- RLS: one policy per table that lets only n8n_lunhaw in
do $$
declare t text;
begin
  foreach t in array array['agents','listings','scoring_rules','nurture_sequences','leads','inquiries',
                           'assignments','nurture_queue','link_tokens','lead_events','message_log','run_log']
  loop
    if not exists (select 1 from pg_policies where schemaname='realty' and tablename=t and policyname='n8n_all') then
      execute format('create policy n8n_all on realty.%I for all to n8n_lunhaw using (true) with check (true)', t);
    end if;
  end loop;
end $$;
