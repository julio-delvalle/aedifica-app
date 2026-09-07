-- M2.1b (part 2): updated_at maintenance and profile provisioning on signup.
-- No RLS, grants, policies, RPCs, or seed data are added in this migration.

-- Generic updated_at maintenance. Not SECURITY DEFINER: it only touches the
-- row already being updated, under the caller's own privileges.
create function public.set_updated_at()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
    new.updated_at = now();
    return new;
end;
$$;

revoke execute on function public.set_updated_at() from public;

create trigger set_updated_at
    before update on public.profiles
    for each row
    execute function public.set_updated_at();

create trigger set_updated_at
    before update on public.parts
    for each row
    execute function public.set_updated_at();

create trigger set_updated_at
    before update on public.builds
    for each row
    execute function public.set_updated_at();

create trigger set_updated_at
    before update on public.user_inventory
    for each row
    execute function public.set_updated_at();

-- Provisions a public.profiles row when a new auth user is created.
-- SECURITY DEFINER is required so it can insert into public.profiles under
-- the auth.users insert trigger, which normally runs as the auth admin role.
create function public.handle_new_user()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
    selected_name text;
begin
    selected_name := btrim(coalesce(
        new.raw_user_meta_data ->> 'display_name',
        new.raw_user_meta_data ->> 'full_name',
        new.raw_user_meta_data ->> 'name',
        new.raw_user_meta_data ->> 'username'
    ));

    if selected_name = '' then
        selected_name := null;
    end if;

    insert into public.profiles (id, display_name)
    values (new.id, selected_name)
    on conflict (id) do nothing;

    return new;
end;
$$;

revoke execute on function public.handle_new_user() from public;

create trigger handle_new_user
    after insert on auth.users
    for each row
    execute function public.handle_new_user();
