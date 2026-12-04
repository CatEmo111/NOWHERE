-- NOWHERE FULL schema. Execute todo este arquivo no Supabase SQL Editor.
create extension if not exists pgcrypto;
create table if not exists public.profiles(
 id uuid primary key references auth.users(id) on delete cascade,
 username text unique not null check(username ~ '^[a-z0-9_]{3,24}$'),
 display_name text default '',headline text default '',bio text default '',interests text default '',
 avatar_url text default '',wallpaper_url text default '',theme_color text default '#cce4e7',
 music_url text default '',custom_css text default '',created_at timestamptz default now());
create or replace function public.new_profile() returns trigger language plpgsql security definer set search_path=public as $$
declare u text; begin u:=lower(coalesce(new.raw_user_meta_data->>'username','user_'||substr(new.id::text,1,8)));
insert into public.profiles(id,username) values(new.id,u) on conflict(id) do nothing; return new; end; $$;
drop trigger if exists auth_user_profile on auth.users;
create trigger auth_user_profile after insert on auth.users for each row execute procedure public.new_profile();

create table if not exists public.posts(id uuid primary key default gen_random_uuid(),user_id uuid not null references profiles(id) on delete cascade,body text not null check(char_length(body) between 1 and 2000),like_count int not null default 0,created_at timestamptz default now());
create table if not exists public.comments(id uuid primary key default gen_random_uuid(),post_id uuid not null references posts(id) on delete cascade,user_id uuid not null references profiles(id) on delete cascade,body text not null check(char_length(body) between 1 and 500),created_at timestamptz default now());
create table if not exists public.likes(post_id uuid references posts(id) on delete cascade,user_id uuid references profiles(id) on delete cascade,created_at timestamptz default now(),primary key(post_id,user_id));
create table if not exists public.friendships(id uuid primary key default gen_random_uuid(),user_id uuid not null references profiles(id) on delete cascade,friend_id uuid not null references profiles(id) on delete cascade,status text not null default 'pending' check(status in('pending','accepted')),created_at timestamptz default now(),unique(user_id,friend_id),check(user_id<>friend_id));
create table if not exists public.messages(id uuid primary key default gen_random_uuid(),sender_id uuid not null references profiles(id) on delete cascade,recipient_id uuid not null references profiles(id) on delete cascade,body text not null check(char_length(body) between 1 and 2000),created_at timestamptz default now(),check(sender_id<>recipient_id));
create table if not exists public.communities(id uuid primary key default gen_random_uuid(),owner_id uuid not null references profiles(id) on delete cascade,name text not null check(char_length(name) between 2 and 60),description text default '',created_at timestamptz default now());
create table if not exists public.community_members(community_id uuid references communities(id) on delete cascade,user_id uuid references profiles(id) on delete cascade,created_at timestamptz default now(),primary key(community_id,user_id));
create table if not exists public.photos(id uuid primary key default gen_random_uuid(),user_id uuid not null references profiles(id) on delete cascade,image_url text not null,storage_path text not null,caption text default '',created_at timestamptz default now());
create table if not exists public.notifications(id uuid primary key default gen_random_uuid(),user_id uuid not null references profiles(id) on delete cascade,actor_id uuid references profiles(id) on delete set null,body text not null,created_at timestamptz default now());
create table if not exists public.reports(id uuid primary key default gen_random_uuid(),reporter_id uuid not null references profiles(id) on delete cascade,target_type text not null check(target_type in('post','profile')),target_id uuid not null,reason text not null check(char_length(reason) between 3 and 1000),status text not null default 'pending' check(status in('pending','reviewed','dismissed')),created_at timestamptz default now());

-- Trigger para contagem de curtidas e notificações de interação.
create or replace function public.count_likes() returns trigger language plpgsql security definer set search_path=public as $$ begin
if tg_op='INSERT' then update posts set like_count=(select count(*) from likes where post_id=new.post_id) where id=new.post_id; return new;
else update posts set like_count=(select count(*) from likes where post_id=old.post_id) where id=old.post_id; return old; end if; end; $$;
drop trigger if exists likes_count on public.likes;
create trigger likes_count after insert or delete on public.likes for each row execute procedure public.count_likes();
create or replace function public.notify_like() returns trigger language plpgsql security definer set search_path=public as $$ declare owner_id uuid; begin
select user_id into owner_id from posts where id=new.post_id;
if owner_id<>new.user_id then insert into notifications(user_id,actor_id,body) values(owner_id,new.user_id,'curtiu sua publicação.'); end if; return new; end; $$;
drop trigger if exists like_notice on public.likes;
create trigger like_notice after insert on public.likes for each row execute procedure public.notify_like();
create or replace function public.notify_friend() returns trigger language plpgsql security definer set search_path=public as $$ begin
insert into notifications(user_id,actor_id,body) values(new.friend_id,new.user_id,'enviou uma solicitação de amizade.');return new;end;$$;
drop trigger if exists friend_notice on public.friendships;
create trigger friend_notice after insert on public.friendships for each row execute procedure public.notify_friend();

-- RLS
do $$ declare t text; begin
foreach t in array array['profiles','posts','comments','likes','friendships','messages','communities','community_members','photos','notifications','reports'] loop
execute format('alter table public.%I enable row level security',t); end loop; end $$;
create policy "profiles read" on profiles for select using(true);
create policy "profile owner update" on profiles for update to authenticated using(auth.uid()=id) with check(auth.uid()=id);
create policy "posts read" on posts for select using(true);
create policy "posts insert" on posts for insert to authenticated with check(auth.uid()=user_id);
create policy "posts delete owner" on posts for delete to authenticated using(auth.uid()=user_id);
create policy "comments read" on comments for select using(true);
create policy "comments insert" on comments for insert to authenticated with check(auth.uid()=user_id);
create policy "comments delete owner" on comments for delete to authenticated using(auth.uid()=user_id);
create policy "likes read" on likes for select using(true);
create policy "likes insert" on likes for insert to authenticated with check(auth.uid()=user_id);
create policy "likes delete owner" on likes for delete to authenticated using(auth.uid()=user_id);
create policy "friendship participants read" on friendships for select to authenticated using(auth.uid()=user_id or auth.uid()=friend_id);
create policy "friendship send" on friendships for insert to authenticated with check(auth.uid()=user_id);
create policy "friendship recipient update" on friendships for update to authenticated using(auth.uid()=friend_id) with check(auth.uid()=friend_id);
create policy "friendship participant delete" on friendships for delete to authenticated using(auth.uid()=user_id or auth.uid()=friend_id);
create policy "message participants read" on messages for select to authenticated using(auth.uid()=sender_id or auth.uid()=recipient_id);
create policy "message sender insert" on messages for insert to authenticated with check(auth.uid()=sender_id);
create policy "communities public read" on communities for select using(true);
create policy "community owner create" on communities for insert to authenticated with check(auth.uid()=owner_id);
create policy "community owner delete" on communities for delete to authenticated using(auth.uid()=owner_id);
create policy "members read" on community_members for select using(true);
create policy "members join" on community_members for insert to authenticated with check(auth.uid()=user_id);
create policy "members leave" on community_members for delete to authenticated using(auth.uid()=user_id);
create policy "photos public read" on photos for select using(true);
create policy "photos owner insert" on photos for insert to authenticated with check(auth.uid()=user_id);
create policy "photos owner delete" on photos for delete to authenticated using(auth.uid()=user_id);
create policy "notifications own read" on notifications for select to authenticated using(auth.uid()=user_id);
create policy "reports reporter insert" on reports for insert to authenticated with check(auth.uid()=reporter_id);
create policy "reports reporter read" on reports for select to authenticated using(auth.uid()=reporter_id);

-- Bucket público para imagens de perfil/álbuns. Upload limitado a pasta com UUID do usuário.
insert into storage.buckets(id,name,public,file_size_limit,allowed_mime_types)
values('nowhere-photos','nowhere-photos',true,5242880,array['image/jpeg','image/png','image/webp','image/gif']) on conflict(id) do nothing;
create policy "photo bucket public read" on storage.objects for select using(bucket_id='nowhere-photos');
create policy "user uploads own folder" on storage.objects for insert to authenticated with check(bucket_id='nowhere-photos' and (storage.foldername(name))[1]=auth.uid()::text);
create policy "user deletes own files" on storage.objects for delete to authenticated using(bucket_id='nowhere-photos' and (storage.foldername(name))[1]=auth.uid()::text);

create index if not exists posts_created_idx on posts(created_at desc);
create index if not exists comments_post_idx on comments(post_id);
create index if not exists messages_inbox_idx on messages(recipient_id,created_at desc);
