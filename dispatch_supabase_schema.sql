-- Dispatch Supabase schema
-- Paste this file into the Supabase SQL editor for a new project.
--
-- Sub no-login links:
--   The app should send either a JWT with a `dispatch_link_slug` claim or a
--   request header named `x-dispatch-token` / `x-dispatch-slug` containing the
--   link slug from `/s/<slug>`. RLS then exposes only the rows for that link.
--   Anonymous sub access is intentionally narrow: the linked dispatch row, its
--   house header, the dispatched items, their photos, and their trade labels.

begin;

create extension if not exists pgcrypto with schema public;

do $$
begin
  if not exists (
    select 1
    from pg_type t
    join pg_namespace n on n.oid = t.typnamespace
    where n.nspname = 'public' and t.typname = 'user_role'
  ) then
    create type public.user_role as enum ('pm', 'cm');
  end if;

  if not exists (
    select 1
    from pg_type t
    join pg_namespace n on n.oid = t.typnamespace
    where n.nspname = 'public' and t.typname = 'community_member_role'
  ) then
    create type public.community_member_role as enum ('pm', 'cm');
  end if;

  if not exists (
    select 1
    from pg_type t
    join pg_namespace n on n.oid = t.typnamespace
    where n.nspname = 'public' and t.typname = 'punch_type'
  ) then
    create type public.punch_type as enum (
      'pre_drywall',
      'general',
      'final',
      'third_party'
    );
  end if;

  if not exists (
    select 1
    from pg_type t
    join pg_namespace n on n.oid = t.typnamespace
    where n.nspname = 'public' and t.typname = 'punch_list_status'
  ) then
    create type public.punch_list_status as enum ('active', 'closed');
  end if;

  if not exists (
    select 1
    from pg_type t
    join pg_namespace n on n.oid = t.typnamespace
    where n.nspname = 'public' and t.typname = 'punch_item_priority'
  ) then
    create type public.punch_item_priority as enum ('critical', 'standard', 'low');
  end if;

  if not exists (
    select 1
    from pg_type t
    join pg_namespace n on n.oid = t.typnamespace
    where n.nspname = 'public' and t.typname = 'punch_item_status'
  ) then
    create type public.punch_item_status as enum ('open', 'assigned', 'done');
  end if;

  if not exists (
    select 1
    from pg_type t
    join pg_namespace n on n.oid = t.typnamespace
    where n.nspname = 'public' and t.typname = 'punch_item_source'
  ) then
    create type public.punch_item_source as enum (
      'walkthrough',
      'email',
      'manual',
      'inspection'
    );
  end if;

  if not exists (
    select 1
    from pg_type t
    join pg_namespace n on n.oid = t.typnamespace
    where n.nspname = 'public' and t.typname = 'dispatch_channel'
  ) then
    create type public.dispatch_channel as enum ('sms', 'email', 'both');
  end if;
end;
$$;

create table if not exists public.users (
  id uuid primary key references auth.users (id) on delete cascade,
  name text not null,
  email text not null,
  phone text,
  role public.user_role not null default 'cm',
  avatar_initials text,
  is_active boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint users_email_not_blank check (length(trim(email)) > 0),
  constraint users_name_not_blank check (length(trim(name)) > 0)
);

create table if not exists public.communities (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  city text not null,
  phase text,
  created_by_pm_id uuid not null references public.users (id) on delete restrict,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint communities_name_not_blank check (length(trim(name)) > 0),
  constraint communities_city_not_blank check (length(trim(city)) > 0)
);

create table if not exists public.community_members (
  community_id uuid not null references public.communities (id) on delete cascade,
  user_id uuid not null references public.users (id) on delete cascade,
  role public.community_member_role not null,
  created_at timestamptz not null default now(),
  primary key (community_id, user_id)
);

create table if not exists public.houses (
  id uuid primary key default gen_random_uuid(),
  community_id uuid not null references public.communities (id) on delete cascade,
  address text not null,
  lot text,
  city text not null,
  super_id uuid references public.users (id) on delete set null,
  walkthrough_date date,
  closing_date date,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint houses_address_not_blank check (length(trim(address)) > 0),
  constraint houses_city_not_blank check (length(trim(city)) > 0)
);

create table if not exists public.punch_lists (
  id uuid primary key default gen_random_uuid(),
  house_id uuid not null references public.houses (id) on delete cascade,
  type public.punch_type not null,
  created_by uuid references public.users (id) on delete set null,
  status public.punch_list_status not null default 'active',
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table if not exists public.trade_categories (
  id uuid primary key default gen_random_uuid(),
  label text not null,
  is_archived boolean not null default false,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint trade_categories_label_not_blank check (length(trim(label)) > 0)
);

create table if not exists public.trade_contacts (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  company text,
  phone text,
  email text,
  sla_hours integer not null default 48,
  is_active boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint trade_contacts_name_not_blank check (length(trim(name)) > 0),
  constraint trade_contacts_sla_positive check (sla_hours > 0),
  constraint trade_contacts_has_contact check (
    nullif(trim(coalesce(phone, '')), '') is not null
    or nullif(trim(coalesce(email, '')), '') is not null
  )
);

create table if not exists public.trade_contact_categories (
  contact_id uuid not null references public.trade_contacts (id) on delete cascade,
  trade_id uuid not null references public.trade_categories (id) on delete restrict,
  created_at timestamptz not null default now(),
  primary key (contact_id, trade_id)
);

create table if not exists public.punch_items (
  id uuid primary key default gen_random_uuid(),
  punch_list_id uuid not null references public.punch_lists (id) on delete cascade,
  text text not null,
  trade_id uuid references public.trade_categories (id) on delete restrict,
  priority public.punch_item_priority not null default 'standard',
  status public.punch_item_status not null default 'open',
  location text,
  source public.punch_item_source not null default 'walkthrough',
  assigned_to_contact_id uuid references public.trade_contacts (id) on delete set null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  completed_at timestamptz,
  constraint punch_items_text_not_blank check (length(trim(text)) > 0),
  constraint punch_items_completed_when_done check (
    (status = 'done' and completed_at is not null)
    or (status <> 'done')
  )
);

create table if not exists public.photos (
  id uuid primary key default gen_random_uuid(),
  punch_item_id uuid not null references public.punch_items (id) on delete cascade,
  storage_bucket text not null default 'punch-photos',
  storage_path text not null,
  thumbnail_path text,
  content_type text,
  size_bytes bigint,
  width integer,
  height integer,
  exif_taken_at timestamptz,
  exif_latitude numeric(9, 6),
  exif_longitude numeric(9, 6),
  uploaded_by uuid references public.users (id) on delete set null,
  position integer not null default 0,
  metadata jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint photos_storage_path_not_blank check (length(trim(storage_path)) > 0),
  constraint photos_size_non_negative check (size_bytes is null or size_bytes >= 0),
  constraint photos_dimensions_non_negative check (
    (width is null or width >= 0) and (height is null or height >= 0)
  )
);

create table if not exists public.dispatch_links (
  id uuid primary key default gen_random_uuid(),
  slug text not null,
  contact_id uuid not null references public.trade_contacts (id) on delete cascade,
  house_id uuid not null references public.houses (id) on delete cascade,
  sent_by uuid references public.users (id) on delete set null,
  sent_at timestamptz not null default now(),
  opened_at timestamptz,
  completed_at timestamptz,
  channel public.dispatch_channel not null default 'sms',
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint dispatch_links_slug_not_blank check (length(trim(slug)) > 0)
);

create table if not exists public.dispatch_link_items (
  dispatch_link_id uuid not null references public.dispatch_links (id) on delete cascade,
  punch_item_id uuid not null references public.punch_items (id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (dispatch_link_id, punch_item_id)
);

create table if not exists public.audit_log (
  id bigserial primary key,
  actor_user_id uuid references public.users (id) on delete set null,
  actor_contact_id uuid references public.trade_contacts (id) on delete set null,
  community_id uuid references public.communities (id) on delete set null,
  house_id uuid references public.houses (id) on delete set null,
  punch_item_id uuid references public.punch_items (id) on delete set null,
  action text not null,
  table_name text,
  record_id uuid,
  old_values jsonb,
  new_values jsonb,
  created_at timestamptz not null default now(),
  constraint audit_log_action_not_blank check (length(trim(action)) > 0)
);

create unique index if not exists users_email_unique_lower_idx
  on public.users (lower(email));

create index if not exists users_role_idx
  on public.users (role);

create index if not exists communities_created_by_pm_id_idx
  on public.communities (created_by_pm_id);

create index if not exists community_members_user_id_idx
  on public.community_members (user_id);

create index if not exists community_members_community_id_role_idx
  on public.community_members (community_id, role);

create index if not exists houses_community_id_idx
  on public.houses (community_id);

create index if not exists houses_super_id_idx
  on public.houses (super_id);

create index if not exists houses_closing_date_idx
  on public.houses (closing_date);

create index if not exists punch_lists_house_id_idx
  on public.punch_lists (house_id);

create index if not exists punch_lists_status_idx
  on public.punch_lists (status);

create index if not exists punch_lists_type_idx
  on public.punch_lists (type);

create unique index if not exists trade_categories_label_unique_lower_idx
  on public.trade_categories (lower(label));

create index if not exists trade_categories_is_archived_idx
  on public.trade_categories (is_archived);

create index if not exists trade_contacts_is_active_idx
  on public.trade_contacts (is_active);

create index if not exists trade_contact_categories_trade_id_idx
  on public.trade_contact_categories (trade_id);

create index if not exists punch_items_punch_list_id_idx
  on public.punch_items (punch_list_id);

create index if not exists punch_items_status_idx
  on public.punch_items (status);

create index if not exists punch_items_trade_id_idx
  on public.punch_items (trade_id);

create index if not exists punch_items_assigned_to_contact_id_idx
  on public.punch_items (assigned_to_contact_id);

create index if not exists punch_items_trade_id_status_idx
  on public.punch_items (trade_id, status);

create index if not exists punch_items_punch_list_id_status_idx
  on public.punch_items (punch_list_id, status);

create index if not exists photos_punch_item_id_idx
  on public.photos (punch_item_id);

create unique index if not exists dispatch_links_slug_unique_idx
  on public.dispatch_links (slug);

create index if not exists dispatch_links_contact_id_idx
  on public.dispatch_links (contact_id);

create index if not exists dispatch_links_house_id_idx
  on public.dispatch_links (house_id);

create index if not exists dispatch_links_completed_at_idx
  on public.dispatch_links (completed_at);

create index if not exists dispatch_link_items_punch_item_id_idx
  on public.dispatch_link_items (punch_item_id);

create index if not exists audit_log_actor_user_id_idx
  on public.audit_log (actor_user_id);

create index if not exists audit_log_actor_contact_id_idx
  on public.audit_log (actor_contact_id);

create index if not exists audit_log_community_id_idx
  on public.audit_log (community_id);

create index if not exists audit_log_house_id_idx
  on public.audit_log (house_id);

create index if not exists audit_log_punch_item_id_idx
  on public.audit_log (punch_item_id);

create index if not exists audit_log_created_at_idx
  on public.audit_log (created_at desc);

create or replace function public.set_updated_at()
returns trigger
language plpgsql
as $$
begin
  new.updated_at = now();
  return new;
end;
$$;

create or replace function public.set_punch_item_completed_at()
returns trigger
language plpgsql
as $$
begin
  if new.status = 'done' and new.completed_at is null then
    new.completed_at = now();
  elsif new.status <> 'done' then
    new.completed_at = null;
  end if;

  return new;
end;
$$;

create or replace function public.validate_dispatch_link_item()
returns trigger
language plpgsql
as $$
begin
  if not exists (
    select 1
    from public.dispatch_links dl
    join public.punch_items pi
      on pi.id = new.punch_item_id
    join public.punch_lists pl
      on pl.id = pi.punch_list_id
    where dl.id = new.dispatch_link_id
      and pl.house_id = dl.house_id
      and pi.assigned_to_contact_id = dl.contact_id
  ) then
    raise exception
      'dispatch_link_items row must reference an item from the link house assigned to the link contact';
  end if;

  return new;
end;
$$;

drop trigger if exists users_set_updated_at on public.users;
create trigger users_set_updated_at
before update on public.users
for each row execute function public.set_updated_at();

drop trigger if exists communities_set_updated_at on public.communities;
create trigger communities_set_updated_at
before update on public.communities
for each row execute function public.set_updated_at();

drop trigger if exists houses_set_updated_at on public.houses;
create trigger houses_set_updated_at
before update on public.houses
for each row execute function public.set_updated_at();

drop trigger if exists punch_lists_set_updated_at on public.punch_lists;
create trigger punch_lists_set_updated_at
before update on public.punch_lists
for each row execute function public.set_updated_at();

drop trigger if exists trade_categories_set_updated_at on public.trade_categories;
create trigger trade_categories_set_updated_at
before update on public.trade_categories
for each row execute function public.set_updated_at();

drop trigger if exists trade_contacts_set_updated_at on public.trade_contacts;
create trigger trade_contacts_set_updated_at
before update on public.trade_contacts
for each row execute function public.set_updated_at();

drop trigger if exists punch_items_set_updated_at on public.punch_items;
create trigger punch_items_set_updated_at
before update on public.punch_items
for each row execute function public.set_updated_at();

drop trigger if exists punch_items_set_completed_at on public.punch_items;
create trigger punch_items_set_completed_at
before insert or update of status, completed_at on public.punch_items
for each row execute function public.set_punch_item_completed_at();

drop trigger if exists photos_set_updated_at on public.photos;
create trigger photos_set_updated_at
before update on public.photos
for each row execute function public.set_updated_at();

drop trigger if exists dispatch_links_set_updated_at on public.dispatch_links;
create trigger dispatch_links_set_updated_at
before update on public.dispatch_links
for each row execute function public.set_updated_at();

drop trigger if exists dispatch_link_items_validate on public.dispatch_link_items;
create trigger dispatch_link_items_validate
before insert or update on public.dispatch_link_items
for each row execute function public.validate_dispatch_link_item();

create or replace function public.current_user_role()
returns text
language sql
stable
security definer
set search_path = public
as $$
  select u.role::text
  from public.users u
  where u.id = auth.uid()
    and u.is_active = true
  limit 1
$$;

create or replace function public.is_pm()
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select public.current_user_role() = 'pm'
$$;

create or replace function public.is_active_app_user()
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select public.current_user_role() in ('pm', 'cm')
$$;

create or replace function public.can_access_community(target_community_id uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select coalesce(public.is_pm(), false)
    or (
      target_community_id is not null
      and exists (
        select 1
        from public.community_members cm
        join public.users u on u.id = cm.user_id
        where cm.community_id = target_community_id
          and cm.user_id = auth.uid()
          and cm.role in ('pm', 'cm')
          and u.is_active = true
      )
    )
$$;

create or replace function public.can_access_house(target_house_id uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select coalesce(public.is_pm(), false)
    or (
      target_house_id is not null
      and exists (
        select 1
        from public.houses h
        where h.id = target_house_id
          and public.can_access_community(h.community_id)
      )
    )
$$;

create or replace function public.can_access_punch_list(target_punch_list_id uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select coalesce(public.is_pm(), false)
    or (
      target_punch_list_id is not null
      and exists (
        select 1
        from public.punch_lists pl
        where pl.id = target_punch_list_id
          and public.can_access_house(pl.house_id)
      )
    )
$$;

create or replace function public.can_access_punch_item(target_punch_item_id uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select coalesce(public.is_pm(), false)
    or (
      target_punch_item_id is not null
      and exists (
        select 1
        from public.punch_items pi
        where pi.id = target_punch_item_id
          and public.can_access_punch_list(pi.punch_list_id)
      )
    )
$$;

create or replace function public.current_dispatch_link_slug()
returns text
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  headers jsonb := '{}'::jsonb;
  claim_slug text;
  header_slug text;
begin
  claim_slug := nullif(auth.jwt() ->> 'dispatch_link_slug', '');

  begin
    headers := coalesce(
      nullif(current_setting('request.headers', true), '')::jsonb,
      '{}'::jsonb
    );
  exception
    when others then
      headers := '{}'::jsonb;
  end;

  header_slug := nullif(coalesce(
    headers ->> 'x-dispatch-token',
    headers ->> 'x-dispatch-slug'
  ), '');

  return coalesce(claim_slug, header_slug);
end;
$$;

create or replace function public.sub_can_access_dispatch_link(target_dispatch_link_id uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select target_dispatch_link_id is not null
    and public.current_dispatch_link_slug() is not null
    and exists (
      select 1
      from public.dispatch_links dl
      where dl.id = target_dispatch_link_id
        and dl.slug = public.current_dispatch_link_slug()
    )
$$;

create or replace function public.sub_can_access_punch_item(target_punch_item_id uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select target_punch_item_id is not null
    and public.current_dispatch_link_slug() is not null
    and exists (
      select 1
      from public.dispatch_links dl
      join public.dispatch_link_items dli
        on dli.dispatch_link_id = dl.id
      join public.punch_items pi
        on pi.id = dli.punch_item_id
      join public.punch_lists pl
        on pl.id = pi.punch_list_id
      where dl.slug = public.current_dispatch_link_slug()
        and dli.punch_item_id = target_punch_item_id
        and pl.house_id = dl.house_id
        and pi.assigned_to_contact_id = dl.contact_id
    )
$$;

alter table public.users enable row level security;
alter table public.communities enable row level security;
alter table public.community_members enable row level security;
alter table public.houses enable row level security;
alter table public.punch_lists enable row level security;
alter table public.trade_categories enable row level security;
alter table public.trade_contacts enable row level security;
alter table public.trade_contact_categories enable row level security;
alter table public.punch_items enable row level security;
alter table public.photos enable row level security;
alter table public.dispatch_links enable row level security;
alter table public.dispatch_link_items enable row level security;
alter table public.audit_log enable row level security;

drop policy if exists users_pm_all on public.users;
create policy users_pm_all
on public.users
for all
to authenticated
using (public.is_pm())
with check (public.is_pm());

drop policy if exists users_select_self on public.users;
create policy users_select_self
on public.users
for select
to authenticated
using (id = auth.uid());

drop policy if exists users_select_shared_community on public.users;
create policy users_select_shared_community
on public.users
for select
to authenticated
using (
  exists (
    select 1
    from public.community_members mine
    join public.community_members theirs
      on theirs.community_id = mine.community_id
    where mine.user_id = auth.uid()
      and theirs.user_id = users.id
  )
);

drop policy if exists communities_pm_all on public.communities;
create policy communities_pm_all
on public.communities
for all
to authenticated
using (public.is_pm())
with check (public.is_pm());

drop policy if exists communities_cm_select_member on public.communities;
create policy communities_cm_select_member
on public.communities
for select
to authenticated
using (public.can_access_community(id));

drop policy if exists community_members_pm_all on public.community_members;
create policy community_members_pm_all
on public.community_members
for all
to authenticated
using (public.is_pm())
with check (public.is_pm());

drop policy if exists community_members_cm_select_own_communities on public.community_members;
create policy community_members_cm_select_own_communities
on public.community_members
for select
to authenticated
using (public.can_access_community(community_id));

drop policy if exists houses_pm_all on public.houses;
create policy houses_pm_all
on public.houses
for all
to authenticated
using (public.is_pm())
with check (public.is_pm());

drop policy if exists houses_cm_select_community_houses on public.houses;
create policy houses_cm_select_community_houses
on public.houses
for select
to authenticated
using (public.can_access_community(community_id));

drop policy if exists houses_sub_select_dispatched_link on public.houses;
create policy houses_sub_select_dispatched_link
on public.houses
for select
to anon
using (
  exists (
    select 1
    from public.dispatch_links dl
    where dl.house_id = houses.id
      and dl.slug = public.current_dispatch_link_slug()
  )
);

drop policy if exists punch_lists_pm_all on public.punch_lists;
create policy punch_lists_pm_all
on public.punch_lists
for all
to authenticated
using (public.is_pm())
with check (public.is_pm());

drop policy if exists punch_lists_cm_manage_community_houses on public.punch_lists;
create policy punch_lists_cm_manage_community_houses
on public.punch_lists
for all
to authenticated
using (public.can_access_house(house_id))
with check (public.can_access_house(house_id));

drop policy if exists trade_categories_pm_all on public.trade_categories;
create policy trade_categories_pm_all
on public.trade_categories
for all
to authenticated
using (public.is_pm())
with check (public.is_pm());

drop policy if exists trade_categories_active_users_select on public.trade_categories;
create policy trade_categories_active_users_select
on public.trade_categories
for select
to authenticated
using (public.is_active_app_user());

drop policy if exists trade_categories_sub_select_dispatched_items on public.trade_categories;
create policy trade_categories_sub_select_dispatched_items
on public.trade_categories
for select
to anon
using (
  exists (
    select 1
    from public.dispatch_links dl
    join public.dispatch_link_items dli
      on dli.dispatch_link_id = dl.id
    join public.punch_items pi
      on pi.id = dli.punch_item_id
    join public.punch_lists pl
      on pl.id = pi.punch_list_id
    where dl.slug = public.current_dispatch_link_slug()
      and pi.trade_id = trade_categories.id
      and pl.house_id = dl.house_id
      and pi.assigned_to_contact_id = dl.contact_id
  )
);

drop policy if exists trade_contacts_pm_all on public.trade_contacts;
create policy trade_contacts_pm_all
on public.trade_contacts
for all
to authenticated
using (public.is_pm())
with check (public.is_pm());

drop policy if exists trade_contacts_active_users_select on public.trade_contacts;
create policy trade_contacts_active_users_select
on public.trade_contacts
for select
to authenticated
using (public.is_active_app_user());

drop policy if exists trade_contacts_sub_select_dispatched_contact on public.trade_contacts;
create policy trade_contacts_sub_select_dispatched_contact
on public.trade_contacts
for select
to anon
using (
  exists (
    select 1
    from public.dispatch_links dl
    where dl.contact_id = trade_contacts.id
      and dl.slug = public.current_dispatch_link_slug()
  )
);

drop policy if exists trade_contact_categories_pm_all on public.trade_contact_categories;
create policy trade_contact_categories_pm_all
on public.trade_contact_categories
for all
to authenticated
using (public.is_pm())
with check (public.is_pm());

drop policy if exists trade_contact_categories_active_users_select on public.trade_contact_categories;
create policy trade_contact_categories_active_users_select
on public.trade_contact_categories
for select
to authenticated
using (public.is_active_app_user());

drop policy if exists punch_items_pm_all on public.punch_items;
create policy punch_items_pm_all
on public.punch_items
for all
to authenticated
using (public.is_pm())
with check (public.is_pm());

drop policy if exists punch_items_cm_manage_community_houses on public.punch_items;
create policy punch_items_cm_manage_community_houses
on public.punch_items
for all
to authenticated
using (public.can_access_punch_list(punch_list_id))
with check (public.can_access_punch_list(punch_list_id));

drop policy if exists punch_items_sub_select_dispatched on public.punch_items;
create policy punch_items_sub_select_dispatched
on public.punch_items
for select
to anon
using (public.sub_can_access_punch_item(id));

drop policy if exists punch_items_sub_update_dispatched_status on public.punch_items;
create policy punch_items_sub_update_dispatched_status
on public.punch_items
for update
to anon
using (public.sub_can_access_punch_item(id))
with check (public.sub_can_access_punch_item(id));

drop policy if exists photos_pm_all on public.photos;
create policy photos_pm_all
on public.photos
for all
to authenticated
using (public.is_pm())
with check (public.is_pm());

drop policy if exists photos_cm_manage_accessible_items on public.photos;
create policy photos_cm_manage_accessible_items
on public.photos
for all
to authenticated
using (public.can_access_punch_item(punch_item_id))
with check (public.can_access_punch_item(punch_item_id));

drop policy if exists photos_sub_select_dispatched_items on public.photos;
create policy photos_sub_select_dispatched_items
on public.photos
for select
to anon
using (public.sub_can_access_punch_item(punch_item_id));

drop policy if exists dispatch_links_pm_all on public.dispatch_links;
create policy dispatch_links_pm_all
on public.dispatch_links
for all
to authenticated
using (public.is_pm())
with check (public.is_pm());

drop policy if exists dispatch_links_cm_manage_community_houses on public.dispatch_links;
create policy dispatch_links_cm_manage_community_houses
on public.dispatch_links
for all
to authenticated
using (public.can_access_house(house_id))
with check (public.can_access_house(house_id));

drop policy if exists dispatch_links_sub_select_own_slug on public.dispatch_links;
create policy dispatch_links_sub_select_own_slug
on public.dispatch_links
for select
to anon
using (slug = public.current_dispatch_link_slug());

drop policy if exists dispatch_links_sub_update_open_complete on public.dispatch_links;
create policy dispatch_links_sub_update_open_complete
on public.dispatch_links
for update
to anon
using (slug = public.current_dispatch_link_slug())
with check (slug = public.current_dispatch_link_slug());

drop policy if exists dispatch_link_items_pm_all on public.dispatch_link_items;
create policy dispatch_link_items_pm_all
on public.dispatch_link_items
for all
to authenticated
using (public.is_pm())
with check (public.is_pm());

drop policy if exists dispatch_link_items_cm_manage_community_houses on public.dispatch_link_items;
create policy dispatch_link_items_cm_manage_community_houses
on public.dispatch_link_items
for all
to authenticated
using (
  exists (
    select 1
    from public.dispatch_links dl
    where dl.id = dispatch_link_items.dispatch_link_id
      and public.can_access_house(dl.house_id)
  )
)
with check (
  exists (
    select 1
    from public.dispatch_links dl
    where dl.id = dispatch_link_items.dispatch_link_id
      and public.can_access_house(dl.house_id)
  )
  and public.can_access_punch_item(punch_item_id)
  and exists (
    select 1
    from public.dispatch_links dl
    join public.punch_items pi
      on pi.id = dispatch_link_items.punch_item_id
    join public.punch_lists pl
      on pl.id = pi.punch_list_id
    where dl.id = dispatch_link_items.dispatch_link_id
      and pl.house_id = dl.house_id
      and pi.assigned_to_contact_id = dl.contact_id
  )
);

drop policy if exists dispatch_link_items_sub_select_own_slug on public.dispatch_link_items;
create policy dispatch_link_items_sub_select_own_slug
on public.dispatch_link_items
for select
to anon
using (public.sub_can_access_dispatch_link(dispatch_link_id));

drop policy if exists audit_log_pm_select_insert on public.audit_log;
create policy audit_log_pm_select_insert
on public.audit_log
for all
to authenticated
using (public.is_pm())
with check (public.is_pm());

drop policy if exists audit_log_cm_select_accessible on public.audit_log;
create policy audit_log_cm_select_accessible
on public.audit_log
for select
to authenticated
using (
  public.can_access_community(community_id)
  or public.can_access_house(house_id)
  or public.can_access_punch_item(punch_item_id)
);

drop policy if exists audit_log_cm_insert_accessible on public.audit_log;
create policy audit_log_cm_insert_accessible
on public.audit_log
for insert
to authenticated
with check (
  public.can_access_community(community_id)
  or public.can_access_house(house_id)
  or public.can_access_punch_item(punch_item_id)
);

grant usage on schema public to anon, authenticated;
grant usage on type public.user_role to authenticated;
grant usage on type public.community_member_role to authenticated;
grant usage on type public.punch_type to authenticated;
grant usage on type public.punch_list_status to authenticated;
grant usage on type public.punch_item_priority to authenticated;
grant usage on type public.punch_item_status to authenticated;
grant usage on type public.punch_item_source to authenticated;
grant usage on type public.dispatch_channel to authenticated;
grant usage on type public.user_role to anon;
grant usage on type public.community_member_role to anon;
grant usage on type public.punch_type to anon;
grant usage on type public.punch_list_status to anon;
grant usage on type public.punch_item_priority to anon;
grant usage on type public.punch_item_status to anon;
grant usage on type public.punch_item_source to anon;
grant usage on type public.dispatch_channel to anon;

grant select, insert, update, delete on public.users to authenticated;
grant select, insert, update, delete on public.communities to authenticated;
grant select, insert, update, delete on public.community_members to authenticated;
grant select, insert, update, delete on public.houses to authenticated;
grant select, insert, update, delete on public.punch_lists to authenticated;
grant select, insert, update, delete on public.trade_categories to authenticated;
grant select, insert, update, delete on public.trade_contacts to authenticated;
grant select, insert, update, delete on public.trade_contact_categories to authenticated;
grant select, insert, update, delete on public.punch_items to authenticated;
grant select, insert, update, delete on public.photos to authenticated;
grant select, insert, update, delete on public.dispatch_links to authenticated;
grant select, insert, update, delete on public.dispatch_link_items to authenticated;
grant select, insert on public.audit_log to authenticated;
grant usage, select on sequence public.audit_log_id_seq to authenticated;

grant select on public.houses to anon;
grant select on public.trade_categories to anon;
grant select on public.trade_contacts to anon;
grant select on public.punch_items to anon;
grant update (status, completed_at) on public.punch_items to anon;
grant select on public.photos to anon;
grant select on public.dispatch_links to anon;
grant update (opened_at, completed_at) on public.dispatch_links to anon;
grant select on public.dispatch_link_items to anon;

grant execute on function public.current_user_role() to authenticated;
grant execute on function public.is_pm() to authenticated;
grant execute on function public.is_active_app_user() to authenticated;
grant execute on function public.can_access_community(uuid) to authenticated;
grant execute on function public.can_access_house(uuid) to authenticated;
grant execute on function public.can_access_punch_list(uuid) to authenticated;
grant execute on function public.can_access_punch_item(uuid) to authenticated;
grant execute on function public.current_dispatch_link_slug() to anon, authenticated;
grant execute on function public.sub_can_access_dispatch_link(uuid) to anon, authenticated;
grant execute on function public.sub_can_access_punch_item(uuid) to anon, authenticated;

commit;
