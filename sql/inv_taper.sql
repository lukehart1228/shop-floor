-- =====================================================================
-- inv_taper.sql — a tapered top counts as the rectangle it's glued up as (9 Dec 2026)
--
-- PROJ-00312 sheet 1 came in from the work order as 48" → 30" taper ×
-- 162" × 1.5", and Inventory couldn't read the width, so the sheet was
-- left out of the scrap rate and stood in the way of closing the month.
-- Setup had no way to fix it.
--
-- A taper is sold and glued up as a rectangle the width of its wide end,
-- so that is what its 0-scrap counts, the same rule as a round (diameter ×
-- diameter) and a boat (Luke, 9 Dec). This top: 48 × 162 × 8/4 stock.
--
-- 1. inv_widest(size): reads a size the way inv_inches() does; a size
--    written as two sizes with an arrow between them (48" → 30" taper,
--    48"->30", 30" → 48") reads as the bigger one. The words taper and
--    tapered are set aside, and curly inch marks (”) read as straight
--    ones. Anything else it still can't read stays unread.
-- 2. inv_top(): the width and length go through inv_widest() (thickness
--    as before). A size it still can't read now says where it's fixed:
--    on the work order, not in Setup.
-- 3. check_inv_taper(): the PASS/FAIL check, undoing itself.
--
-- Office only: inv_top() feeds Inventory's month list, its scrap rate and
-- the office's Needs you. inv_inches() is not changed, so Pace and the
-- floor TV read sizes exactly as before. Nothing a supervisor, Delivery,
-- sales or the TV sees changes.
--
-- Run order 67. Replaces inv_top() from inventory.sql (which already stops).
-- Safe to run twice. Registers itself: one paste. Ends with
-- check_inv_taper(): every row should say PASS.
-- =====================================================================

do $$ begin
  if to_regprocedure('public.sql_file_register(text,numeric,text,text,text[])') is not null then
    perform sql_file_register('inv_taper.sql', 67, 'inv_widest', 'check_inv_taper', '{inventory.sql}');
  end if;
  if to_regprocedure('public.sql_file_start(text,text[])') is not null then perform sql_file_start('inv_taper.sql', '{inventory.sql}'); end if;
end $$;

do $$ begin
  if to_regprocedure('public.inv_inches(text)') is null then raise exception 'Run inventory.sql first. This file comes after it.'; end if;
end $$;


-- ---------------------------------------------------------------------
-- 1. A size, or the wide end of a taper
-- ---------------------------------------------------------------------

create or replace function inv_widest(p text) returns numeric
language plpgsql immutable as $$
declare s text; parts text[]; part text; v numeric; best numeric;
begin
  if p is null then return null; end if;
  s := translate(p, '“”', '""');                       -- curly inch marks read as straight ones
  v := inv_inches(s);
  if v is not null then return v; end if;
  s := lower(trim(s));
  if s !~ '(→|->|⟶|➔)' then return null; end if;
  s := regexp_replace(s, '\m(tapered|taper)\M', ' ', 'g');
  parts := regexp_split_to_array(s, '\s*(→|->|⟶|➔)\s*');
  if cardinality(parts) < 2 then return null; end if;
  foreach part in array parts loop
    v := inv_inches(part);
    if v is null or v <= 0 then return null; end if;      -- every end must read, or none does
    best := greatest(coalesce(best, v), v);
  end loop;
  return best;
end $$;

revoke all on function inv_widest(text) from public, anon;
grant execute on function inv_widest(text) to authenticated;


-- ---------------------------------------------------------------------
-- 2. A top at full rectangle (round = diameter x diameter, taper = its
--    wide end) x stock thickness x how many
-- ---------------------------------------------------------------------

create or replace function inv_top(p_species text, p_width text, p_length text, p_thickness text, p_qty int,
  out width_in numeric, out length_in numeric, out thickness_in numeric, out stock text,
  out inventory_species text, out leave_out boolean, out board_feet numeric, out problem text)
language plpgsql stable security definer set search_path = public as $$
begin
  width_in := inv_widest(p_width);
  length_in := coalesce(inv_widest(p_length), width_in);
  thickness_in := inv_inches(p_thickness);
  select s.inventory_species, s.leave_out into inventory_species, leave_out from inv_species_for(p_species) s;
  if leave_out then return; end if;
  if width_in is null or length_in is null or thickness_in is null or width_in <= 0 or length_in <= 0 then
    problem := format('Can''t read the size (%s × %s × %s): fix it on the work order and upload it again',
                      coalesce(p_width, '?'), coalesce(p_length, '?'), coalesce(p_thickness, '?'));
    return;
  end if;
  stock := inv_stock_for(thickness_in);
  if stock is null then problem := format('No stock size for %s"', trim(to_char(thickness_in, 'FM990.999'))); return; end if;
  if inventory_species is null then problem := format('"%s" isn''t matched to an inventory species', coalesce(nullif(trim(p_species), ''), '(no species)')); return; end if;
  board_feet := round(width_in * length_in * inv_stock_in(stock) * coalesce(p_qty, 0) / 144, 3);
end $$;

revoke all on function inv_top(text, text, text, text, int) from public, anon;
grant execute on function inv_top(text, text, text, text, int) to authenticated;


-- ---------------------------------------------------------------------
-- 3. The check
-- ---------------------------------------------------------------------

create or replace function check_inv_taper()
returns table (step int, check_name text, result text, if_it_failed text)
language plpgsql set search_path = public as $$   -- not security definer: it reads the month list as a manager
declare
  res jsonb := '[]';
  mgr uuid; v_month date; v_job uuid; v_wo uuid; s_tap uuid; s_rect uuid; s_bad uuid;
  v_species text; v_thick numeric;
  a numeric; b numeric; t text; t2 text; ok boolean; msg text;
begin
  -- 1: the sizes
  ok := inv_widest('48" → 30" taper') = 48 and inv_widest('48"->30"') = 48 and inv_widest('30" → 48" tapered') = 48
        and inv_widest('30 1/2" → 24"') = 30.5 and inv_widest('48” → 30” taper') = 48 and inv_widest('36"') = 36 and inv_widest('30-1/2"') = 30.5
        and inv_widest('about 3 ft') is null and inv_widest('48" → wide') is null and inv_widest(null) is null;
  res := res || check_row(1, 'A taper reads as its wide end (48" → 30" taper is 48"); plain sizes read as before; nonsense still doesn''t', ok,
    'One of the sizes was read wrongly. Bring this line to Claude in a chat.');

  -- 2: Pace and the TV untouched
  ok := inv_inches('48" → 30" taper') is null and inv_inches('36"') = 36;
  res := res || check_row(2, 'The size reader Pace and the floor TV use is unchanged', ok,
    'inv_inches() changed. Bring this line to Claude in a chat.');

  select id into mgr from profiles where role in ('manager', 'admin') and active and not is_test limit 1;
  select species into v_species from inv_items where list_key = 'lumber' and species is not null and not retired order by sort_order limit 1;
  select from_in into v_thick from inv_thickness_rules where retired_at is null order by id limit 1;
  if mgr is null or v_species is null or v_thick is null then
    res := res || check_row(3, 'A manager, a lumber species and a thickness rule to try it with', false,
      concat_ws(' ', case when mgr is null then 'No manager login.' end, case when v_species is null then 'No lumber item.' end,
                case when v_thick is null then 'No thickness rule.' end));
    return query select (x->>'step')::int, x->>'name', x->>'result', x->>'msg' from jsonb_array_elements(res) x;
    return;
  end if;

  begin    -- everything below is undone at the end, whatever happens
    v_month := inv_current_month();
    insert into jobs (monday_item_id, project_id, name, is_active, phase, delivery_date)
      values (-999973, 'INVTAPER', 'Taper check - undone automatically', true, 'In Production', v_month + 40) returning id into v_job;
    insert into work_orders (job_id, created_at) values (v_job, (v_month - 1)::timestamp at time zone 'America/Indiana/Indianapolis') returning id into v_wo;
    insert into sheets (work_order_id, sheet_number, qty, item_code, species, shape, width, length, thickness)
      values (v_wo, 1, 2, 'IT-1', v_species, 'Taper', '48" → 30" taper', '162"', v_thick::text || '"') returning id into s_tap;
    insert into sheets (work_order_id, sheet_number, qty, item_code, species, shape, width, length, thickness)
      values (v_wo, 2, 2, 'IT-2', v_species, 'Rectangle', '48"', '162"', v_thick::text || '"') returning id into s_rect;
    insert into sheets (work_order_id, sheet_number, qty, item_code, species, shape, width, length, thickness)
      values (v_wo, 3, 1, 'IT-3', v_species, 'Rectangle', 'about 3 ft', '60"', v_thick::text || '"') returning id into s_bad;
    insert into sheet_progress (sheet_id, department, qty_required, qty_done) values
      (s_tap, 'milling', 2, 0), (s_rect, 'milling', 2, 0), (s_bad, 'milling', 1, 0);

    -- 3: on the month list, as a manager sees it
    perform set_config('request.jwt.claims', json_build_object('sub', mgr, 'role', 'authenticated')::text, true);
    begin
      execute 'set local role authenticated';
      select board_feet, problem into a, t from v_inv_pool where sheet_id = s_tap;
      select board_feet into b from v_inv_pool where sheet_id = s_rect;
      select problem into t2 from v_inv_pool where sheet_id = s_bad;
      execute 'reset role';
      ok := a is not null and t is null and a = b;
      msg := format('Two 48" → 30" tapers × 162" should count the same as two 48" × 162" rectangles; got %s (%s) and %s.', a, coalesce(t, 'no problem'), b);
    exception when others then execute 'reset role'; ok := false; msg := 'Error: ' || sqlerrm;
    end;
    res := res || check_row(3, 'On Inventory''s month list a tapered top counts as the full rectangle of its wide end', coalesce(ok, false), msg);

    ok := t2 like 'Can''t read the size%work order%';
    res := res || check_row(4, 'A size that still can''t be read says to fix it on the work order', coalesce(ok, false),
      format('Got "%s".', coalesce(t2, 'nothing')));

    raise exception 'undo' using errcode = 'P0099';
  exception
    when sqlstate 'P0099' then null;
    when others then res := res || check_row(9, 'The check ran to its end', false, 'Error: ' || sqlerrm);
  end;
  perform set_config('request.jwt.claims', '', true);
  return query select (x->>'step')::int, x->>'name', x->>'result', x->>'msg' from jsonb_array_elements(res) x;
end $$;
revoke all on function check_inv_taper() from public, anon, authenticated;

select * from check_inv_taper();
