-- =====================================================================
-- 10 · Count of the day
--
-- At the start of service the hostess types how many guests are expected today (e.g. 250). The live
-- seating screen shows how many are still to come: that number minus every guest seated so far.
-- Guests who leave are not added back (the app works that out from families / reservations, which
-- stay in the list as "done"); this file only stores the typed number so every tablet shares it.
--
--   1. events.expected_guests: the typed number. Empty = not set yet. A new live seating (a new
--      event row) starts empty again, so the count resets when live seating ends.
--   2. set_expected_guests: sets or clears it, writes it to Recent changes, every tablet reloads.
--   3. get_event_state: same as before (file 5), plus expectedGuests.
-- Paste into the Supabase SQL Editor after the earlier files.
-- =====================================================================

-- 1. The typed number.
alter table public.events
  add column if not exists expected_guests int check (expected_guests between 1 and 10000);

-- 2. Set (or clear with null) the count of the day.
create or replace function public.set_expected_guests(p_event uuid, p_count int)
returns void
language plpgsql security invoker set search_path = ''
as $$
begin
  perform private.lock_live_event(p_event);
  if p_count is not null and (p_count < 1 or p_count > 10000) then
    raise exception 'bad_count' using errcode = 'P0001';
  end if;
  update public.events set expected_guests = p_count where id = p_event and expected_guests is distinct from p_count;
  if found then
    perform private.log_change(p_event,
      case when p_count is null then 'Count of the day cleared' else format('Count of the day set to %s', p_count) end);
    perform private.bump_event(p_event);
  end if;
end;
$$;

revoke all on function public.set_expected_guests(uuid, int) from public, anon;
grant execute on function public.set_expected_guests(uuid, int) to authenticated;

-- 3. get_event_state: same as before, plus expectedGuests.
create or replace function public.get_event_state(p_event uuid)
returns jsonb
language sql stable security invoker set search_path = ''
as $$
  select jsonb_build_object(
    'id', e.id,
    'layoutId', e.layout_id,
    'version', e.version,
    'ended', e.ended_at is not null,
    'nextFamilyNumber', e.next_family_number,
    'nextReservationNumber', e.next_reservation_number,
    'expectedGuests', e.expected_guests,
    'families', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', f.id,
        'tableId', f.table_id,
        'chairIds', coalesce((
          select jsonb_agg(a.chair_id order by c.number)
          from public.chair_assignments a
          join public.chairs c on c.layout_id = a.layout_id and c.id = a.chair_id
          where a.event_id = f.event_id and a.family_id = f.id), '[]'::jsonb),
        'color', f.color,
        'status', f.status,
        'guestCount', f.guest_count,
        'createdAt', (extract(epoch from f.created_at) * 1000)::bigint
      ) order by f.created_at, f.id)
      from public.families f where f.event_id = e.id), '[]'::jsonb),
    'reservations', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', r.id,
        'name', r.name,
        'tableIds', coalesce((
          select jsonb_agg(rt.table_id order by rt.table_id)
          from public.reservation_tables rt
          where rt.event_id = r.event_id and rt.reservation_id = r.id), '[]'::jsonb),
        'partySize', r.party_size,
        'status', r.status,
        'held', r.held,
        'createdAt', (extract(epoch from r.created_at) * 1000)::bigint
      ) order by r.created_at, r.id)
      from public.reservations r where r.event_id = e.id), '[]'::jsonb),
    'heldTableIds', coalesce((
      select jsonb_agg(h.table_id order by h.table_id)
      from public.held_tables h where h.event_id = e.id), '[]'::jsonb),
    -- The 40 newest changes, newest first.
    'changes', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', c.id,
        'at', (extract(epoch from c.at) * 1000)::bigint,
        'message', c.message,
        'deviceId', c.device_id,
        'tableIds', to_jsonb(c.table_ids)
      ) order by c.id desc)
      from (select * from public.event_changes ch where ch.event_id = e.id order by ch.id desc limit 40) c), '[]'::jsonb),
    'checks', coalesce((
      select jsonb_agg(jsonb_build_object(
        'tableId', k.table_id,
        'at', (extract(epoch from k.checked_at) * 1000)::bigint
      ))
      from public.table_checks k where k.event_id = e.id), '[]'::jsonb)
  )
  from public.events e
  where e.id = p_event;
$$;
