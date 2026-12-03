-- Wellness From Within portal: change a client's email (the address they sign in with).
-- Run once in Supabase → SQL Editor → New query → Run, AFTER family.sql. Safe to run again.
--
-- Dawn's Details tab → "Email they sign in with" → Save details calls this.
--  • A client who already signs in: their portal sign-in moves to the new address, so they
--    sign in with the new email from now on and keep everything (forms, plans, reports,
--    messages, billing). Everyone on a family sign-in moves together.
--  • A record Dawn created (not signed in yet): just the email on the record changes.
-- Old forms keep the email that was on them when they were sent (history); portal emails
-- always go to the new address.

create or replace function public.admin_change_client_email(client_id text, new_email text) returns text
language plpgsql security definer set search_path = public, auth as $$
declare
  em   text := lower(trim(coalesce(new_email, '')));
  base text := split_part(coalesce(client_id, ''), '~', 1);
  uid  uuid;
  old  text;
begin
  if not public.is_admin() then raise exception 'not allowed'; end if;
  if em !~ '^[^\s@]+@[^\s@]+\.[^\s@]+$' then raise exception 'That email doesn''t look right'; end if;
  if base = '' or not exists (select 1 from docs where parent = 'clients' and id = client_id) then
    raise exception 'Client record not found';
  end if;
  if exists (select 1 from admins where lower(email) = em) then
    raise exception 'That is your own practitioner email';
  end if;

  -- A record Dawn created: only the record changes.
  if left(base, 2) = 'c-' then
    update docs set data = data || jsonb_build_object('email', em), updated_at = now()
      where parent = 'clients' and id = client_id;
    return 'record';
  end if;

  -- A portal sign-in: move the sign-in itself.
  begin uid := base::uuid; exception when others then raise exception 'Client record not found'; end;
  select lower(email) into old from auth.users where id = uid;
  if not found then raise exception 'This client''s portal sign-in wasn''t found'; end if;
  if exists (select 1 from admins where lower(email) = old) then raise exception 'not allowed'; end if;

  if old is distinct from em then
    if exists (select 1 from auth.users where lower(email) = em and id <> uid) then
      raise exception 'Another portal sign-in already uses %', em;
    end if;
    update auth.users
       set email = em,
           email_confirmed_at = coalesce(email_confirmed_at, now()),
           email_change = '', email_change_token_new = '', email_change_token_current = '',
           updated_at = now()
     where id = uid;
    update auth.identities
       set identity_data = coalesce(identity_data, '{}'::jsonb) || jsonb_build_object('email', em),
           updated_at = now()
     where user_id = uid and provider = 'email';
  end if;

  -- Every person on this sign-in gets the new address on their record.
  update docs set data = data || jsonb_build_object('email', em), updated_at = now()
    where parent = 'clients' and (id = base or left(id, length(base) + 1) = base || '~');
  return 'login';
end $$;
revoke all on function public.admin_change_client_email(text, text) from public, anon;
grant execute on function public.admin_change_client_email(text, text) to authenticated;
