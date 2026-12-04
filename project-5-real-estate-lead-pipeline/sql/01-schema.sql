-- Project #5 — Lunhaw Realty (fictional) — Lead Enrichment, Scoring & Nurture
-- Schema "realty" (Supabase Postgres 17). Safe to re-run: uses IF NOT EXISTS.
-- The n8n login role (n8n_lunhaw) is created separately (02-role.sql) so no password is in this file.

create schema if not exists realty;

-- ---------- reference data ----------
create table if not exists realty.agents (
  agent_id          text primary key,                 -- AG-01
  full_name         text not null,
  specialties       text[] not null,                  -- condo | house_lot | lot | rental
  areas             text[] not null,                  -- preferred areas (lowercase)
  is_active         boolean not null default true,
  on_leave          boolean not null default false,
  max_open_leads    int not null default 25,
  last_assigned_at  timestamptz,
  created_at        timestamptz not null default now()
);

create table if not exists realty.listings (
  listing_code      text primary key,                 -- LR-CDO-014
  title             text not null,
  property_type     text not null check (property_type in ('condo','house_lot','lot','rental')),
  area              text not null,                    -- lowercase, e.g. 'it park', 'talisay'
  city              text not null,
  price_php         numeric(14,2),                    -- sale price (null for rentals)
  monthly_rent_php  numeric(12,2),                    -- rentals only
  bedrooms          int,
  floor_area_sqm    numeric(8,2),
  lot_area_sqm      numeric(8,2),
  pagibig_ok        boolean not null default false,
  status            text not null default 'available' check (status in ('available','reserved','sold','rented')),
  highlights        text,
  created_at        timestamptz not null default now()
);

create table if not exists realty.scoring_rules (
  rule_key     text not null,
  version      int  not null,
  group_name   text not null,                         -- intent | fit | contact | history | source | penalty | engagement | tier
  description  text not null,
  points       int  not null,
  is_active    boolean not null default true,
  primary key (rule_key, version)
);

create table if not exists realty.nurture_sequences (
  sequence_key      text not null,                    -- warm_v1 | cold_v1
  step_no           int  not null,
  delay_days        int  not null,                    -- days after enrolment
  subject_template  text not null,
  body_template     text not null,                    -- placeholders: {{first_name}} {{agent_name}} {{listings_block}} {{links_block}}
  include_listings  boolean not null default true,
  primary key (sequence_key, step_no)
);

-- ---------- leads ----------
create sequence if not exists realty.lead_code_seq start 1001;

create table if not exists realty.leads (
  lead_id            bigint generated always as identity primary key,
  lead_code          text not null unique default ('LD-' || nextval('realty.lead_code_seq')::text),
  full_name          text,
  email_norm         text unique,                     -- lowercased + trimmed
  phone_e164         text unique,                     -- +639XXXXXXXXX
  phone_network      text,                            -- globe | smart | dito | unknown
  email_domain       text,
  email_mx_ok        boolean,
  email_disposable   boolean not null default false,
  first_source       text not null,
  last_source        text not null,
  consent            boolean not null default false,
  consent_at         timestamptz,
  -- AI-extracted fields (validated before saving)
  intent             text check (intent in ('buy','rent','invest','sell','other','unknown')),
  property_type      text check (property_type in ('condo','house_lot','lot','rental','any','unknown')),
  preferred_area     text,
  budget_min_php     numeric(14,2),
  budget_max_php     numeric(14,2),
  timeline           text check (timeline in ('0_30_days','1_3_months','3_6_months','later','unknown')),
  financing          text check (financing in ('cash','bank_preapproved','bank_or_pagibig','unknown')),
  wants_viewing      boolean,
  is_ofw             boolean,
  language           text,
  -- scoring
  score              int,
  tier               text check (tier in ('hot','warm','cold')),
  score_reasons      jsonb,
  scoring_version    int,
  engagement_points  int not null default 0,
  -- pipeline
  status             text not null default 'new' check (status in
                       ('new','scored','assigned','accepted','contacted','viewing_set','won','lost',
                        'nurturing','needs_review','quarantined','unsubscribed')),
  needs_review       boolean not null default false,
  agent_id           text references realty.agents(agent_id),
  assigned_at        timestamptz,
  accepted_at        timestamptz,
  inquiry_count      int not null default 0,
  unsubscribed       boolean not null default false,
  created_at         timestamptz not null default now(),
  updated_at         timestamptz not null default now(),
  last_activity_at   timestamptz not null default now(),
  constraint lead_has_contact check (email_norm is not null or phone_e164 is not null)
);

create table if not exists realty.inquiries (
  inquiry_id        bigint generated always as identity primary key,
  lead_id           bigint not null references realty.leads(lead_id),
  source            text not null check (source in ('website','facebook_ad','portal_email','referral','manual')),
  source_event_id   text not null unique,             -- idempotency key per source
  listing_code      text references realty.listings(listing_code),
  message_masked    text,                             -- phone/email masked; this is what AI sees
  ai_extract        jsonb,
  ai_status         text check (ai_status in ('ok','retry_ok','failed','skipped')),
  payload           jsonb,                            -- normalized payload (no raw secrets)
  received_at       timestamptz not null default now()
);
create index if not exists inquiries_lead_idx on realty.inquiries(lead_id);

create table if not exists realty.assignments (
  assignment_id   bigint generated always as identity primary key,
  lead_id         bigint not null references realty.leads(lead_id),
  agent_id        text not null references realty.agents(agent_id),
  attempt_no      int not null default 1,
  tier            text,
  sla_minutes     int,
  offered_at      timestamptz not null default now(),
  responded_at    timestamptz,
  outcome         text not null default 'pending' check (outcome in ('pending','accepted','timeout','declined','escalated','auto')),
  execution_id    text
);
create index if not exists assignments_lead_idx on realty.assignments(lead_id);

create table if not exists realty.nurture_queue (
  id              bigint generated always as identity primary key,
  lead_id         bigint not null references realty.leads(lead_id),
  sequence_key    text not null,
  step_no         int  not null,
  due_at          timestamptz not null,
  status          text not null default 'pending' check (status in ('pending','sent','skipped','cancelled','failed')),
  sent_at         timestamptz,
  skip_reason     text,
  unique (lead_id, sequence_key, step_no),
  foreign key (sequence_key, step_no) references realty.nurture_sequences(sequence_key, step_no)
);
create index if not exists nurture_due_idx on realty.nurture_queue(status, due_at);

create table if not exists realty.link_tokens (
  token           uuid primary key default gen_random_uuid(),   -- the only thing in the URL
  lead_id         bigint not null references realty.leads(lead_id),
  action          text not null check (action in ('view_listing','book_viewing','not_interested','unsubscribe')),
  listing_code    text references realty.listings(listing_code),
  created_at      timestamptz not null default now(),
  expires_at      timestamptz not null default now() + interval '60 days',
  use_count       int not null default 0,
  first_used_at   timestamptz
);

create table if not exists realty.lead_events (
  id              bigint generated always as identity primary key,
  lead_id         bigint references realty.leads(lead_id),
  event_type      text not null,                    -- created | merged | enriched | scored | assigned | accepted | sla_timeout | escalated | nurture_sent | clicked | promoted | unsubscribed | quarantined | setup_check
  points_delta    int not null default 0,
  detail          jsonb,
  execution_id    text,
  created_at      timestamptz not null default now()
);
create index if not exists lead_events_lead_idx on realty.lead_events(lead_id, created_at);

create table if not exists realty.message_log (
  id                bigint generated always as identity primary key,
  lead_id           bigint references realty.leads(lead_id),
  channel           text not null check (channel in ('email','telegram')),
  purpose           text not null,                  -- ack | nurture | agent_offer | broker_escalation | promotion_alert | digest | setup_check
  recipient_intended text,
  recipient_actual  text,
  subject           text,
  test_mode         boolean not null,
  status            text not null default 'sent',
  execution_id      text,
  created_at        timestamptz not null default now()
);

create table if not exists realty.run_log (
  id              bigint generated always as identity primary key,
  workflow        text not null,
  execution_id    text,
  status          text not null,                    -- success | partial | failed
  detail          jsonb,
  created_at      timestamptz not null default now()
);

-- ---------- round-robin: safe under concurrency ----------
-- Picks the eligible agent who waited longest. FOR UPDATE SKIP LOCKED means two
-- leads arriving at the same moment can never receive the same "next" agent.
create or replace function realty.assign_next_agent(
  p_property_type text,
  p_area          text,
  p_exclude       text[] default '{}'
) returns table (agent_id text, full_name text, matched_on text)
language plpgsql
as $$
declare
  v_id   text;
  v_how  text;
begin
  -- 1) specialty + area match
  select a.agent_id into v_id
    from realty.agents a
   where a.is_active and not a.on_leave
     and not (a.agent_id = any(p_exclude))
     and p_property_type = any(a.specialties)
     and lower(coalesce(p_area,'')) = any(a.areas)
   order by a.last_assigned_at nulls first
   limit 1
   for update skip locked;
  v_how := 'specialty+area';

  -- 2) specialty only
  if v_id is null then
    select a.agent_id into v_id
      from realty.agents a
     where a.is_active and not a.on_leave
       and not (a.agent_id = any(p_exclude))
       and p_property_type = any(a.specialties)
     order by a.last_assigned_at nulls first
     limit 1
     for update skip locked;
    v_how := 'specialty';
  end if;

  -- 3) anyone available
  if v_id is null then
    select a.agent_id into v_id
      from realty.agents a
     where a.is_active and not a.on_leave
       and not (a.agent_id = any(p_exclude))
     order by a.last_assigned_at nulls first
     limit 1
     for update skip locked;
    v_how := 'any';
  end if;

  if v_id is null then
    return;   -- no agent free → caller escalates to the broker
  end if;

  update realty.agents set last_assigned_at = now() where realty.agents.agent_id = v_id;
  return query select a.agent_id, a.full_name, v_how from realty.agents a where a.agent_id = v_id;
end;
$$;

-- ---------- security: RLS on, no public access ----------
alter table realty.agents            enable row level security;
alter table realty.listings          enable row level security;
alter table realty.scoring_rules     enable row level security;
alter table realty.nurture_sequences enable row level security;
alter table realty.leads             enable row level security;
alter table realty.inquiries         enable row level security;
alter table realty.assignments       enable row level security;
alter table realty.nurture_queue     enable row level security;
alter table realty.link_tokens       enable row level security;
alter table realty.lead_events       enable row level security;
alter table realty.message_log       enable row level security;
alter table realty.run_log           enable row level security;

revoke all on schema realty from public, anon, authenticated;
