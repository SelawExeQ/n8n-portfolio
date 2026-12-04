-- Project #6 — Lunhaw Realty (fictional) — Listing Content & Document Processing
-- Adds to schema "realty" from Project #5. Safe to re-run (IF NOT EXISTS / ON CONFLICT).

-- ---------- listings: content fields + new status ----------
alter table realty.listings add column if not exists photo_url       text;      -- public image URL Slides can fetch
alter table realty.listings add column if not exists features        text[] not null default '{}';  -- the ONLY amenities AI may mention
alter table realty.listings add column if not exists agent_id        text references realty.agents(agent_id);
alter table realty.listings add column if not exists content_status  text not null default 'none';
alter table realty.listings add column if not exists updated_at      timestamptz not null default now();

alter table realty.listings drop constraint if exists listings_status_check;
alter table realty.listings add  constraint listings_status_check
  check (status in ('available','under_offer','reserved','sold','rented','draft'));
alter table realty.listings drop constraint if exists listings_content_status_check;
alter table realty.listings add  constraint listings_content_status_check
  check (content_status in ('none','generating','pending_approval','changes_requested','approved','published','needs_human'));

-- leads: two new pipeline statuses for documents
alter table realty.leads drop constraint if exists leads_status_check;
alter table realty.leads add  constraint leads_status_check check (status in
  ('new','scored','assigned','accepted','contacted','viewing_set','offer_received','reserved','won','lost',
   'nurturing','needs_review','quarantined','unsubscribed'));

-- ---------- brand rules (versioned) ----------
create table if not exists realty.content_rules (
  version     int  not null,
  rule_key    text not null,
  rule_type   text not null check (rule_type in ('tone','banned_phrase','required_phrase','channel','style')),
  value       text not null,             -- phrase, tone text, or channel description
  max_chars   int,                       -- channel rules only
  max_hashtags int,                      -- channel rules only
  is_active   boolean not null default true,
  primary key (version, rule_key)
);

-- ---------- small key/value settings (document policies) ----------
create table if not exists realty.app_settings (
  key         text primary key,
  value       jsonb not null,
  description text,
  updated_at  timestamptz not null default now()
);

-- ---------- generated content (one row per version) ----------
create table if not exists realty.listing_content (
  content_id      bigint generated always as identity primary key,
  listing_code    text not null references realty.listings(listing_code),
  version         int  not null,
  rules_version   int  not null,
  pack            jsonb,                 -- {portal_description, facebook_post, facebook_post_taglish, instagram_caption, hashtags[], flyer_headline, flyer_bullets[], chat_blurb}
  guardrail       jsonb,                 -- {passed, errors[], warnings[], attempts}
  ai_status       text not null default 'ok' check (ai_status in ('ok','retried','failed')),
  flyer_file_id   text,                  -- Drive file id of the PDF
  flyer_url       text,
  status          text not null default 'draft' check (status in
                    ('draft','pending_approval','changes_requested','approved','published','needs_human','superseded')),
  approver_note   text,                  -- "Request changes" text from the broker
  requested_by    text,                  -- agent_id who submitted the listing
  execution_id    text,
  created_at      timestamptz not null default now(),
  decided_at      timestamptz,
  published_at    timestamptz,
  unique (listing_code, version)
);

-- ---------- documents ----------
create sequence if not exists realty.doc_code_seq start 5001;

create table if not exists realty.documents (
  document_id       bigint generated always as identity primary key,
  doc_code          text not null unique default ('DOC-' || nextval('realty.doc_code_seq')::text),
  file_hash         text not null unique,                 -- sha256 of the bytes = duplicate guard
  drive_file_id     text,
  file_name         text,
  source            text not null default 'drive' check (source in ('drive','gmail','manual')),
  mime_type         text,
  extraction_method text check (extraction_method in ('text','vision')),
  text_chars        int,
  doc_type          text check (doc_type in ('offer','reservation','other','unknown')),
  ai_fields         jsonb,                                -- exactly what the AI returned (after schema check)
  ai_confidence     jsonb,                                -- {field: 0..1}
  validation        jsonb,                                -- {errors[], warnings[], checks{}}
  final_fields      jsonb,                                -- what the human approved
  listing_code      text references realty.listings(listing_code),
  lead_id           bigint references realty.leads(lead_id),
  status            text not null default 'received' check (status in
                      ('received','extracted','pending_review','approved','rejected','unsupported','needs_human')),
  review_token      uuid not null unique default gen_random_uuid(),
  review_expires_at timestamptz not null default now() + interval '3 days',
  reviewed_at       timestamptz,
  reject_reason     text,
  execution_id      text,
  created_at        timestamptz not null default now(),
  updated_at        timestamptz not null default now()
);
create index if not exists documents_status_idx on realty.documents(status);

-- ---------- AI accuracy, one row per reviewed field ----------
create table if not exists realty.field_accuracy (
  id           bigint generated always as identity primary key,
  document_id  bigint not null references realty.documents(document_id),
  doc_type     text not null,
  field        text not null,
  ai_value     text,
  final_value  text,
  correct      boolean not null,
  confidence   numeric(4,3),
  created_at   timestamptz not null default now(),
  unique (document_id, field)
);

-- ---------- deal / content audit trail ----------
create table if not exists realty.deal_events (
  id            bigint generated always as identity primary key,
  event_type    text not null,     -- content_generated | content_approved | content_changes_requested | content_published | doc_received | doc_duplicate | doc_extracted | doc_approved | doc_rejected | offer_received | reservation_received
  listing_code  text references realty.listings(listing_code),
  lead_id       bigint references realty.leads(lead_id),
  document_id   bigint references realty.documents(document_id),
  content_id    bigint references realty.listing_content(content_id),
  detail        jsonb,
  execution_id  text,
  created_at    timestamptz not null default now()
);

-- ---------- capstone: ops monitor ----------
create table if not exists realty.ops_runs (
  execution_id   text primary key,           -- n8n execution id = safe to re-collect
  workflow_id    text not null,
  workflow_name  text,
  project        text,                       -- P1..P6 / shared (from the name prefix)
  status         text not null,
  mode           text,
  started_at     timestamptz,
  stopped_at     timestamptz,
  duration_ms    int,
  collected_at   timestamptz not null default now()
);

-- ---------- security: same pattern as Project #5 ----------
alter table realty.content_rules   enable row level security;
alter table realty.app_settings    enable row level security;
alter table realty.listing_content enable row level security;
alter table realty.documents       enable row level security;
alter table realty.field_accuracy  enable row level security;
alter table realty.deal_events     enable row level security;
alter table realty.ops_runs        enable row level security;

grant select, insert, update, delete on all tables in schema realty to n8n_lunhaw;
grant usage, select on all sequences in schema realty to n8n_lunhaw;

do $$
declare t text;
begin
  foreach t in array array['content_rules','app_settings','listing_content','documents','field_accuracy','deal_events','ops_runs']
  loop
    if not exists (select 1 from pg_policies where schemaname='realty' and tablename=t and policyname='n8n_all') then
      execute format('create policy n8n_all on realty.%I for all to n8n_lunhaw using (true) with check (true)', t);
    end if;
  end loop;
end $$;
