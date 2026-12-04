-- SnapLite initial database schema. Apply using Supabase SQL Editor or Supabase CLI.
create extension if not exists pgcrypto;

create table if not exists public.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  username text unique not null check (username ~ '^[a-z0-9_]{3,24}$'),
  display_name text not null check (char_length(display_name) between 1 and 28),
  avatar_path text,
  created_at timestamptz not null default now()
);

create or replace function public.create_profile_for_new_user()
returns trigger language plpgsql security definer set search_path = '' as $$
declare uname text;
begin
  uname := lower(coalesce(new.raw_user_meta_data->>'username', split_part(new.email, '@', 1)));
  uname := regexp_replace(uname, '[^a-z0-9_]', '', 'g');
  if char_length(uname) < 3 then uname := 'user_' || substr(replace(new.id::text, '-', ''), 1, 10); end if;
  insert into public.profiles(id, username, display_name)
  values(new.id, uname, left(coalesce(nullif(new.raw_user_meta_data->>'display_name',''), uname), 28))
  on conflict (id) do nothing;
  return new;
exception when unique_violation then
  insert into public.profiles(id, username, display_name)
  values(new.id, 'user_' || substr(replace(new.id::text, '-', ''), 1, 12), left(coalesce(nullif(new.raw_user_meta_data->>'display_name',''), 'SnapLite user'), 28))
  on conflict (id) do nothing;
  return new;
end; $$;

drop trigger if exists on_auth_user_created on auth.users;
create trigger on_auth_user_created after insert on auth.users for each row execute function public.create_profile_for_new_user();

create table if not exists public.friend_requests (
  id uuid primary key default gen_random_uuid(),
  requester_id uuid not null references public.profiles(id) on delete cascade,
  recipient_id uuid not null references public.profiles(id) on delete cascade,
  status text not null default 'pending' check(status in ('pending','accepted','declined','cancelled')),
  created_at timestamptz not null default now(),
  unique(requester_id, recipient_id), check(requester_id <> recipient_id)
);
create table if not exists public.blocks (
  blocker_id uuid not null references public.profiles(id) on delete cascade,
  blocked_id uuid not null references public.profiles(id) on delete cascade,
  created_at timestamptz not null default now(), primary key(blocker_id,blocked_id), check(blocker_id <> blocked_id)
);
create table if not exists public.conversations (
  id uuid primary key default gen_random_uuid(),
  name text,
  is_group boolean not null default false,
  created_by uuid not null references public.profiles(id) on delete restrict,
  created_at timestamptz not null default now(), updated_at timestamptz not null default now()
);
create table if not exists public.conversation_members (
  conversation_id uuid not null references public.conversations(id) on delete cascade,
  user_id uuid not null references public.profiles(id) on delete cascade,
  role text not null default 'member' check(role in ('owner','admin','member')),
  joined_at timestamptz not null default now(), primary key(conversation_id,user_id)
);
create table if not exists public.messages (
  id uuid primary key default gen_random_uuid(),
  conversation_id uuid not null references public.conversations(id) on delete cascade,
  sender_id uuid not null references public.profiles(id) on delete cascade,
  body text not null check(char_length(body) between 1 and 1500),
  created_at timestamptz not null default now(), deleted_at timestamptz
);
create index if not exists messages_conversation_created_idx on public.messages(conversation_id,created_at);
create table if not exists public.reports (
  id uuid primary key default gen_random_uuid(), reporter_id uuid not null references public.profiles(id) on delete cascade,
  conversation_id uuid references public.conversations(id) on delete set null,
  message_id uuid references public.messages(id) on delete set null,
  reported_user_id uuid references public.profiles(id) on delete set null,
  reason text not null check(char_length(reason) between 2 and 80), details text not null default '' check(char_length(details)<=1000),
  status text not null default 'pending' check(status in ('pending','reviewing','actioned','dismissed')), created_at timestamptz not null default now()
);
create table if not exists public.user_roles (
  user_id uuid primary key references public.profiles(id) on delete cascade,
  role text not null check(role in ('moderator','admin'))
);

create or replace function public.is_conversation_member(cid uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists(select 1 from public.conversation_members cm where cm.conversation_id=cid and cm.user_id=(select auth.uid()))
$$;
create or replace function public.are_friends(a uuid,b uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists(select 1 from public.friend_requests fr where fr.status='accepted' and ((fr.requester_id=a and fr.recipient_id=b) or (fr.requester_id=b and fr.recipient_id=a)))
$$;
create or replace function public.is_blocked_between(a uuid,b uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists(select 1 from public.blocks bl where (bl.blocker_id=a and bl.blocked_id=b) or (bl.blocker_id=b and bl.blocked_id=a))
$$;

create or replace function public.send_friend_request(target_username text)
returns uuid language plpgsql security definer set search_path = '' as $$
declare target uuid; rid uuid;
begin
  if auth.uid() is null then raise exception 'Sign in required'; end if;
  select id into target from public.profiles where username=lower(target_username);
  if target is null or target=auth.uid() then raise exception 'User not found'; end if;
  if public.is_blocked_between(auth.uid(),target) then raise exception 'Request unavailable'; end if;
  if public.are_friends(auth.uid(),target) then raise exception 'Already friends'; end if;
  insert into public.friend_requests(requester_id,recipient_id) values(auth.uid(),target)
  on conflict(requester_id,recipient_id) do update set status='pending',created_at=now()
  returning id into rid;
  return rid;
end; $$;
create or replace function public.respond_friend_request(request_id uuid, accept_request boolean)
returns void language plpgsql security definer set search_path = '' as $$
begin
  update public.friend_requests set status=case when accept_request then 'accepted' else 'declined' end
  where id=request_id and recipient_id=auth.uid() and status='pending';
  if not found then raise exception 'Request unavailable'; end if;
  if accept_request then
    -- Create an authorized direct conversation on acceptance.
    insert into public.conversations(created_by,is_group) values(auth.uid(),false) returning id into request_id;
    insert into public.conversation_members(conversation_id,user_id,role)
    select request_id, p, case when p=auth.uid() then 'owner' else 'member' end
    from (select auth.uid() as p union select requester_id from public.friend_requests where id=(select id from public.friend_requests where recipient_id=auth.uid() and status='accepted' order by created_at desc limit 1)) s;
  end if;
end; $$;

create or replace function public.create_group(group_name text)
returns uuid language plpgsql security definer set search_path = '' as $$
declare cid uuid;
begin
  if auth.uid() is null then raise exception 'Sign in required'; end if;
  if char_length(trim(group_name)) not between 1 and 60 then raise exception 'Invalid group name'; end if;
  insert into public.conversations(name,is_group,created_by) values(trim(group_name),true,auth.uid()) returning id into cid;
  insert into public.conversation_members(conversation_id,user_id,role) values(cid,auth.uid(),'owner');
  return cid;
end; $$;

alter table public.profiles enable row level security;
alter table public.friend_requests enable row level security;
alter table public.blocks enable row level security;
alter table public.conversations enable row level security;
alter table public.conversation_members enable row level security;
alter table public.messages enable row level security;
alter table public.reports enable row level security;
alter table public.user_roles enable row level security;

drop policy if exists "profiles visible to authenticated" on public.profiles;
create policy "profiles visible to authenticated" on public.profiles for select to authenticated using(true);
drop policy if exists "profile self update" on public.profiles;
create policy "profile self update" on public.profiles for update to authenticated using(id=auth.uid()) with check(id=auth.uid());
drop policy if exists "friend requests participants read" on public.friend_requests;
create policy "friend requests participants read" on public.friend_requests for select to authenticated using(requester_id=auth.uid() or recipient_id=auth.uid());
drop policy if exists "friend requests sender insert" on public.friend_requests;
create policy "friend requests sender insert" on public.friend_requests for insert to authenticated with check(requester_id=auth.uid() and not public.is_blocked_between(requester_id,recipient_id));
drop policy if exists "friend request participants update" on public.friend_requests;
create policy "friend request participants update" on public.friend_requests for update to authenticated using(recipient_id=auth.uid() or requester_id=auth.uid()) with check(recipient_id=auth.uid() or requester_id=auth.uid());
drop policy if exists "blocks self manage" on public.blocks;
create policy "blocks self manage" on public.blocks for all to authenticated using(blocker_id=auth.uid()) with check(blocker_id=auth.uid());
drop policy if exists "conversations member read" on public.conversations;
create policy "conversations member read" on public.conversations for select to authenticated using(public.is_conversation_member(id));
drop policy if exists "conversation members member read" on public.conversation_members;
create policy "conversation members member read" on public.conversation_members for select to authenticated using(public.is_conversation_member(conversation_id));
drop policy if exists "messages member read" on public.messages;
create policy "messages member read" on public.messages for select to authenticated using(public.is_conversation_member(conversation_id));
drop policy if exists "messages member insert" on public.messages;
create policy "messages member insert" on public.messages for insert to authenticated with check(sender_id=auth.uid() and public.is_conversation_member(conversation_id) and not exists(select 1 from public.conversation_members cm join public.blocks b on b.blocker_id=cm.user_id and b.blocked_id=auth.uid() where cm.conversation_id=messages.conversation_id));
drop policy if exists "message sender soft delete" on public.messages;
create policy "message sender soft delete" on public.messages for update to authenticated using(sender_id=auth.uid()) with check(sender_id=auth.uid());
drop policy if exists "reporter creates report" on public.reports;
create policy "reporter creates report" on public.reports for insert to authenticated with check(reporter_id=auth.uid());
drop policy if exists "reporter or moderator reads reports" on public.reports;
create policy "reporter or moderator reads reports" on public.reports for select to authenticated using(reporter_id=auth.uid() or exists(select 1 from public.user_roles r where r.user_id=auth.uid() and r.role in ('admin','moderator')));
drop policy if exists "moderator updates reports" on public.reports;
create policy "moderator updates reports" on public.reports for update to authenticated using(exists(select 1 from public.user_roles r where r.user_id=auth.uid() and r.role in ('admin','moderator'))) with check(exists(select 1 from public.user_roles r where r.user_id=auth.uid() and r.role in ('admin','moderator')));
drop policy if exists "roles self read" on public.user_roles;
create policy "roles self read" on public.user_roles for select to authenticated using(user_id=auth.uid());

grant execute on function public.send_friend_request(text) to authenticated;
grant execute on function public.respond_friend_request(uuid,boolean) to authenticated;
grant execute on function public.create_group(text) to authenticated;
grant execute on function public.is_conversation_member(uuid) to authenticated;
grant execute on function public.are_friends(uuid,uuid) to authenticated;
grant execute on function public.is_blocked_between(uuid,uuid) to authenticated;

do $$ begin alter publication supabase_realtime add table public.messages; exception when duplicate_object then null; when undefined_object then null; end $$;
