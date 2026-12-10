-- Run this once in your Supabase project: SQL Editor, paste, Run.
-- It makes a table for shelves, a table for the notes readers leave each other, one public bucket for shelf photos,
-- and the rules for who may write what. It is safe to run again after an update.

-- Shelves: one row per reader. "data" holds the name, link, photo id and the list of books with their lines.
create table if not exists public.shelves (
  id uuid primary key references auth.users (id) on delete cascade,
  data jsonb not null,
  updated_at timestamptz not null default now(),
  constraint shelves_data_small check (pg_column_size(data) < 60000)
);
alter table public.shelves enable row level security;

-- Let the web page reach the table through the Data API. The row rules below still decide what each visitor may do.
grant select on public.shelves to anon, authenticated;
grant insert, update, delete on public.shelves to authenticated;

-- Anyone may read every shelf. A reader may write only the row that carries their own id.
drop policy if exists "shelves are public" on public.shelves;
create policy "shelves are public" on public.shelves for select using (true);
drop policy if exists "readers add their own shelf" on public.shelves;
create policy "readers add their own shelf" on public.shelves for insert to authenticated with check (auth.uid() = id);
drop policy if exists "readers change their own shelf" on public.shelves;
create policy "readers change their own shelf" on public.shelves for update to authenticated using (auth.uid() = id) with check (auth.uid() = id);
drop policy if exists "readers remove their own shelf" on public.shelves;
create policy "readers remove their own shelf" on public.shelves for delete to authenticated using (auth.uid() = id);

-- Shelf photos: a public bucket, JPEG only, 1 MB at most. A reader writes only inside the folder named after their id.
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('photos', 'photos', true, 1048576, array['image/jpeg'])
on conflict (id) do update set public = true, file_size_limit = 1048576, allowed_mime_types = array['image/jpeg'];

drop policy if exists "readers add their own photos" on storage.objects;
create policy "readers add their own photos" on storage.objects for insert to authenticated
  with check (bucket_id = 'photos' and (storage.foldername(name))[1] = auth.uid()::text);
drop policy if exists "readers see their own photos" on storage.objects;
create policy "readers see their own photos" on storage.objects for select to authenticated
  using (bucket_id = 'photos' and (storage.foldername(name))[1] = auth.uid()::text);
drop policy if exists "readers remove their own photos" on storage.objects;
create policy "readers remove their own photos" on storage.objects for delete to authenticated
  using (bucket_id = 'photos' and (storage.foldername(name))[1] = auth.uid()::text);

-- Notes: one line a reader leaves on another reader's shelf. Anyone may read them.
-- A note is signed by its writer's own shelf, so only a reader who has saved a shelf can leave one.
create table if not exists public.hellos (
  id uuid primary key default gen_random_uuid(),
  shelf_id uuid references public.shelves (id) on delete cascade,
  author_id uuid not null default auth.uid() references public.shelves (id) on delete cascade,
  body text not null check (char_length(body) between 1 and 200),
  created_at timestamptz not null default now()
);
-- A note with no shelf_id is on the host's shelf, the one built into the page.
alter table public.hellos alter column shelf_id drop not null;
create index if not exists hellos_by_shelf on public.hellos (shelf_id, created_at desc);
alter table public.hellos enable row level security;

grant select on public.hellos to anon, authenticated;
grant insert, delete on public.hellos to authenticated;

-- A reader writes under their own id, never on their own shelf, and at most 20 notes a day.
-- The writer of a note and the owner of the shelf it is on may each remove it. A note on the host's shelf
-- (no shelf_id) can be removed by its writer, or by the site's owner in the Supabase Table Editor.
drop policy if exists "notes are public" on public.hellos;
create policy "notes are public" on public.hellos for select using (true);
drop policy if exists "readers leave notes as themselves" on public.hellos;
create policy "readers leave notes as themselves" on public.hellos for insert to authenticated
  with check (
    author_id = auth.uid() and (shelf_id is null or shelf_id <> auth.uid())
    and (select count(*) from public.hellos h where h.author_id = auth.uid() and h.created_at > now() - interval '1 day') < 20
  );
drop policy if exists "writers and shelf owners remove notes" on public.hellos;
create policy "writers and shelf owners remove notes" on public.hellos for delete to authenticated
  using (auth.uid() = author_id or auth.uid() = shelf_id);

-- Christmas card (/xmas): anyone signs once they open the page, no shelf needed. Anyone may read the card.
-- A signer writes under their own anonymous id, at most 5 scraps a day, and may remove their own.
-- The site's owner removes anything else in the Supabase Table Editor.
create table if not exists public.xmas_signatures (
  id uuid primary key default gen_random_uuid(),
  author_id uuid not null default auth.uid() references auth.users (id) on delete cascade,
  name text not null check (char_length(name) between 1 and 40),
  handle text check (handle ~ '^[A-Za-z0-9_]{1,15}$'),
  body text not null check (char_length(body) between 1 and 160),
  paper text not null default 'yellow' check (paper in ('yellow','lime','pink','orange','lilac','white')),
  sticker text not null default 'star' check (sticker in ('star','tree','gift','bauble','cane','flake')),
  created_at timestamptz not null default now()
);
create index if not exists xmas_by_time on public.xmas_signatures (created_at desc);
alter table public.xmas_signatures enable row level security;

grant select on public.xmas_signatures to anon, authenticated;
grant insert, delete on public.xmas_signatures to authenticated;

drop policy if exists "the card is public" on public.xmas_signatures;
create policy "the card is public" on public.xmas_signatures for select using (true);
drop policy if exists "signers sign as themselves" on public.xmas_signatures;
create policy "signers sign as themselves" on public.xmas_signatures for insert to authenticated
  with check (
    author_id = auth.uid()
    and (select count(*) from public.xmas_signatures x where x.author_id = auth.uid() and x.created_at > now() - interval '1 day') < 5
  );
drop policy if exists "signers remove their own scrap" on public.xmas_signatures;
create policy "signers remove their own scrap" on public.xmas_signatures for delete to authenticated
  using (auth.uid() = author_id);
