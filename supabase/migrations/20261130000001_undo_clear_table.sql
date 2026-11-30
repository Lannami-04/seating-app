-- =====================================================================
-- 11 · Undo "Clear table"
--
-- "Clear table" marks the families and the seated party at a table as done and frees their chairs (or
-- removes a reservation / hold that hadn't arrived yet). If it was pressed by mistake, the "Cleared P4"
-- line in Recent changes now has an Undo button that puts the table back exactly as it was.
--
--   1. event_changes.undo_clear: what a clear took away (which families sat on which chairs, and the
--      party), saved on the "Cleared P4" line. event_changes.undone: true once it was undone.
--   2. clear_table: same as before (file 5), plus it saves that snapshot.
--   3. undo_clear_table: puts it back, all or nothing. Refused ("cannot_undo") once the table changed
--      after the clear (someone new sat there, it was reserved, checked, …).
--   4. get_event_state: same as before (file 10), plus canUndo on each Recent changes line.
--
-- Clears made BEFORE this file was run can't be undone (their chairs weren't saved).
-- Paste into the Supabase SQL Editor after the earlier files (after file 10, "count of the day").
-- =====================================================================

-- 1. The snapshot of a clear, and whether it was undone.
alter table public.event_changes
  add column if not exists undo_clear jsonb,
  add column if not exists undone boolean not null default false;

-- Every table an undo would fill again: the cleared table plus the party's other tables.
create or replace function private.undo_clear_tables(p_undo jsonb)
returns text[]
language sql immutable set search_path = ''
as $$
  select array[p_undo->>'tableId'] || coalesce(array(
    select jsonb_array_elements_text(
      case when jsonb_typeof(p_undo->'reservation'->'tableIds') = 'array' then p_undo->'reservation'->'tableIds' end)
  ), '{}');
$$;

-- A clear can be undone if it saved a snapshot, wasn't undone yet, nothing happened at those tables
-- since (no newer Recent changes line mentions them), and nobody sits / is reserved there now.
create or replace function private.can_undo_clear(p_event uuid, p_change bigint, p_undo jsonb, p_undone boolean)
returns boolean
language sql stable security invoker set search_path = ''
as $$
  select p_undo is not null and not p_undone
    and not exists (
      select 1 from public.event_changes ch
      where ch.event_id = p_event and ch.id > p_change and ch.table_ids && private.undo_clear_tables(p_undo))
    and not exists (
      select 1 from unnest(private.undo_clear_tables(p_undo)) as x where private.table_busy(p_event, x));
$$;

-- 2. clear_table: same as before, plus the snapshot.
create or replace function public.clear_table(p_event uuid, p_table text)
returns void
language plpgsql security invoker set search_path = ''
as $$
declare
  v_layout   uuid := private.lock_live_event(p_event);
  v_res      text;
  v_status   text;
  v_families jsonb;
  v_party    jsonb;
begin
  -- Who sits here now, and on which chairs (saved before the chairs are freed).
  select coalesce(jsonb_agg(jsonb_build_object(
           'id', f.id,
           'chairIds', coalesce((
             select jsonb_agg(a.chair_id) from public.chair_assignments a
             where a.event_id = f.event_id and a.family_id = f.id), '[]'::jsonb)
         ) order by f.id), '[]'::jsonb)
  into v_families
  from public.families f
  where f.event_id = p_event and f.table_id = p_table and f.status = 'seated';

  delete from public.chair_assignments a
  using public.families f
  where f.event_id = p_event and f.table_id = p_table and f.status = 'seated'
    and a.event_id = f.event_id and a.family_id = f.id;
  update public.families set status = 'done'
  where event_id = p_event and table_id = p_table and status = 'seated';

  select r.id, r.status into v_res, v_status
  from public.reservations r
  join public.reservation_tables rt on rt.event_id = r.event_id and rt.reservation_id = r.id
  where r.event_id = p_event and rt.table_id = p_table and rt.active
  limit 1;
  if v_status = 'reserved' then
    -- The whole reservation is deleted, so save all of it.
    select jsonb_build_object(
             'id', r.id, 'status', 'reserved', 'name', r.name, 'partySize', r.party_size,
             'held', r.held, 'createdAt', r.created_at,
             'tableIds', coalesce((
               select jsonb_agg(rt.table_id) from public.reservation_tables rt
               where rt.event_id = r.event_id and rt.reservation_id = r.id), '[]'::jsonb))
    into v_party
    from public.reservations r where r.event_id = p_event and r.id = v_res;
    delete from public.reservations where event_id = p_event and id = v_res;
  elsif v_status = 'seated' then
    -- The party stays in the list as done; save which of its tables were in use.
    v_party := jsonb_build_object('id', v_res, 'status', 'seated', 'tableIds', coalesce((
      select jsonb_agg(rt.table_id) from public.reservation_tables rt
      where rt.event_id = p_event and rt.reservation_id = v_res and rt.active), '[]'::jsonb));
    update public.reservations set status = 'done' where event_id = p_event and id = v_res;
    update public.reservation_tables set active = false where event_id = p_event and reservation_id = v_res;
  end if;

  perform private.log_change(p_event, format('Cleared %s', private.table_label(v_layout, p_table)), array[p_table]);
  -- Save the snapshot on the line just written (the event is locked, so it's the newest one).
  if jsonb_array_length(v_families) > 0 or v_party is not null then
    update public.event_changes
    set undo_clear = jsonb_build_object('tableId', p_table, 'families', v_families, 'reservation', v_party)
    where event_id = p_event
      and id = (select max(ch.id) from public.event_changes ch where ch.event_id = p_event);
  end if;
  perform private.bump_event(p_event);
end;
$$;

-- 3. Undo one clear. Any error undoes everything this function did (nothing half-restored).
create or replace function public.undo_clear_table(p_event uuid, p_change bigint)
returns void
language plpgsql security invoker set search_path = ''
as $$
declare
  v_layout uuid := private.lock_live_event(p_event);
  v_undo   jsonb;
  v_undone boolean;
  v_party  jsonb;
  v_family jsonb;
begin
  select ch.undo_clear, ch.undone into v_undo, v_undone
  from public.event_changes ch where ch.event_id = p_event and ch.id = p_change;
  if not coalesce(private.can_undo_clear(p_event, p_change, v_undo, v_undone), false) then
    raise exception 'cannot_undo' using errcode = 'P0001';
  end if;

  -- Families back on their chairs (a family removed since is skipped).
  for v_family in select * from jsonb_array_elements(v_undo->'families') loop
    update public.families set status = 'seated'
    where event_id = p_event and id = v_family->>'id' and status = 'done';
    if found then
      begin
        insert into public.chair_assignments (event_id, chair_id, layout_id, family_id)
        select p_event, c, v_layout, v_family->>'id' from jsonb_array_elements_text(v_family->'chairIds') as c;
      exception
        when unique_violation then raise exception 'chair_taken' using errcode = 'P0001';
        when foreign_key_violation then raise exception 'chair_not_found' using errcode = 'P0001';
      end;
    end if;
  end loop;

  -- The party: seated again, or the reservation / hold put back with the same id.
  v_party := v_undo->'reservation';
  if jsonb_typeof(v_party) = 'object' then
    if v_party->>'status' = 'seated' then
      update public.reservations set status = 'seated'
      where event_id = p_event and id = v_party->>'id' and status = 'done';
      if found then
        update public.reservation_tables set active = true
        where event_id = p_event and reservation_id = v_party->>'id'
          and table_id in (select jsonb_array_elements_text(v_party->'tableIds'));
      end if;
    else
      insert into public.reservations (event_id, id, name, party_size, status, held, created_at)
      values (p_event, v_party->>'id', v_party->>'name', (v_party->>'partySize')::int, 'reserved',
              (v_party->>'held')::boolean, (v_party->>'createdAt')::timestamptz)
      on conflict do nothing;
      if found then
        insert into public.reservation_tables (event_id, reservation_id, layout_id, table_id)
        select p_event, v_party->>'id', v_layout, x
        from jsonb_array_elements_text(v_party->'tableIds') as x
        where exists (select 1 from public.tables t where t.layout_id = v_layout and t.id = x);
      end if;
    end if;
  end if;

  update public.event_changes set undone = true where event_id = p_event and id = p_change;
  perform private.log_change(p_event,
    format('Undid clear of %s', private.table_label(v_layout, v_undo->>'tableId')),
    private.undo_clear_tables(v_undo));
  perform private.bump_event(p_event);
end;
$$;

-- 4. get_event_state: same as before, plus canUndo on each change.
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
        'tableIds', to_jsonb(c.table_ids),
        'canUndo', private.can_undo_clear(e.id, c.id, c.undo_clear, c.undone)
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

revoke execute on all functions in schema public from public, anon;
revoke execute on all functions in schema private from public, anon;
grant execute on all functions in schema public to authenticated;
grant execute on all functions in schema private to authenticated;
