-- Kalma AI Front-Desk Agent: database schema (Supabase Postgres + pgvector)
-- Run once in the Supabase SQL editor as the project owner.
-- Free tier is enough: 22 chunks x 3072 dimensions is far below the 500 MB limit.

create extension if not exists vector;

-- 1. Knowledge base chunks (written by 04i, searched by the agent's PGVector tool)
create table public.kb_chunks (
  id        uuid primary key default gen_random_uuid(),
  text      text,
  metadata  jsonb,          -- { doc_id, title, content_hash, ... }
  embedding vector(3072)    -- models/gemini-embedding-001
);
create index kb_chunks_doc_id_idx on public.kb_chunks ((metadata->>'doc_id'));
-- No vector index: pgvector's HNSW/IVFFlat indexes support at most 2,000 dimensions,
-- and an exact scan over a few hundred rows is fast anyway.

-- 2. One row per source Google Doc (content hash = skip unchanged docs on re-ingest)
create table public.kb_sources (
  doc_id       text primary key,
  title        text not null,
  content_hash text not null,
  chunk_count  integer not null default 0,
  ingested_at  timestamptz not null default now(),
  status       text not null default 'active' check (status in ('active', 'removed', 'error')),
  notes        text
);

-- 3. Chat memory (format used by the n8n Postgres Chat Memory node)
create table public.n8n_chat_histories (
  id         serial primary key,
  session_id varchar(255) not null,
  message    jsonb not null
);
create index n8n_chat_histories_session_idx on public.n8n_chat_histories (session_id);

-- 4. One row per patient message (phone and email are masked before insert)
create table public.chat_turns (
  turn_id                bigserial primary key,
  session_id             text not null,
  received_at            timestamptz not null default now(),
  user_message_sanitized text,
  reply                  text,
  route                  text not null default 'agent'
                         check (route in ('agent', 'emergency', 'guardrail_block', 'session_limit', 'ai_error', 'setup_check')),
  tools_used             text[] not null default '{}',
  kb_top_score           numeric,
  guard_result           text,
  handoff                boolean not null default false,
  booking_requested      boolean not null default false,
  output_blocked         boolean not null default false,
  latency_ms             integer,
  model                  text,
  execution_id           text,
  notes                  text            -- e.g. "safety_net: medical_topic"
);
create index chat_turns_session_idx  on public.chat_turns (session_id);
create index chat_turns_received_idx on public.chat_turns (received_at);

-- 5. Hand-offs to a human (reason no_answer = knowledge gap in the weekly report)
create table public.handoffs (
  handoff_id     bigserial primary key,
  session_id     text not null,
  created_at     timestamptz not null default now(),
  reason         text not null check (reason in ('medical', 'emergency', 'complaint', 'human_requested', 'no_answer', 'other')),
  summary        text,
  contact_masked text,
  status         text not null default 'open' check (status in ('open', 'closed')),
  closed_at      timestamptz,
  notes          text
);

-- 6. Least-privilege login for n8n (instead of the service_role key)
--    Replace the password with your own long random value. Never commit it.
create role n8n_kalma login password 'CHANGE_ME_LONG_RANDOM_PASSWORD';
grant usage, create on schema public to n8n_kalma;  -- CREATE: the memory node may run "create table if not exists"
grant select, insert, update, delete on all tables in schema public to n8n_kalma;
grant usage, select on all sequences in schema public to n8n_kalma;

-- 7. Row Level Security on, one policy for the n8n role only.
--    The public anon/authenticated API roles get no access at all.
do $$
declare t text;
begin
  foreach t in array array['kb_chunks', 'kb_sources', 'n8n_chat_histories', 'chat_turns', 'handoffs'] loop
    execute format('alter table public.%I enable row level security', t);
    execute format('create policy n8n_all on public.%I for all to n8n_kalma using (true) with check (true)', t);
  end loop;
end $$;
