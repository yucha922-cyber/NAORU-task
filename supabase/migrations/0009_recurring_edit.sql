-- 0009: 繰り返しタスクの先の回を、自動作成（前日）を待たずに編集できるようにする
--   ・「この回だけ」… その回のタスクを今すぐ作成して編集（materialize_occurrence）
--   ・「これ以降すべて」… 繰り返し設定を途中で分割し、以降の回だけ新しい内容にする
--     分割した設定どうしは series_id でつながり、同じ日のタスクを二重に作らない
-- 追加のみ。再実行しても安全。

alter table public.task_templates add column if not exists series_id uuid;
update public.task_templates set series_id = id where series_id is null;
create index if not exists task_templates_series_idx on public.task_templates (series_id);

-- series_id: 新規は自分自身。分割で作る設定は同じ店舗の既存シリーズのみ指定可。変更は不可
create or replace function public.task_templates_series()
returns trigger language plpgsql set search_path = public as $$
begin
  if tg_op = 'UPDATE' then
    new.series_id := old.series_id;
    return new;
  end if;
  if new.series_id is null or new.series_id = new.id then
    new.series_id := new.id;
  elsif not exists (select 1 from public.task_templates where series_id = new.series_id and store_id = new.store_id) then
    raise exception '繰り返し設定が見つかりません';
  end if;
  return new;
end $$;
drop trigger if exists task_templates_series on public.task_templates;
create trigger task_templates_series before insert or update on public.task_templates
  for each row execute function public.task_templates_series();

-- その日に発生するか（generate_recurring_tasks と同じ規則）
create or replace function public.template_occurs_on(t public.task_templates, d date)
returns boolean language sql stable set search_path = public as $$
  select d >= t.start_date and (t.end_date is null or d <= t.end_date) and case t.frequency
    when 'daily' then true
    when 'weekly' then extract(dow from d)::int = any (t.weekdays)
    when 'interval' then ((d - t.start_date) % greatest(t.interval_days, 1)) = 0
    when 'monthly' then extract(day from d)::int
      = least(t.day_of_month, extract(day from (date_trunc('month', d) + interval '1 month - 1 day'))::int)
    else false end
$$;

-- テンプレートの1回分のタスクを作成（既にあれば作らない）。group のメンバーも引き継ぐ
create or replace function public.insert_occurrence(t public.task_templates, d date)
returns uuid language plpgsql security definer set search_path = public as $$
declare v_id uuid;
begin
  -- 同じシリーズ（分割前の設定を含む）で、その日のタスクが既にある（削除済みを含む）なら作らない
  if exists (select 1 from public.tasks x join public.task_templates y on y.id = x.template_id
             where y.series_id = coalesce(t.series_id, t.id) and x.occurrence_date = d) then
    return null;
  end if;
  insert into public.tasks (store_id, title, description, assignee_id, priority, category,
                            due_date, due_time, template_id, occurrence_date, created_by, assignment_mode, color_id)
  values (t.store_id, t.title, t.description, case when t.assignment_mode = 'single' then t.assignee_id else null end,
          t.priority, t.category, d, t.due_time, t.id, d, t.created_by, t.assignment_mode, t.color_id)
  on conflict (template_id, occurrence_date) where template_id is not null do nothing
  returning id into v_id;
  if v_id is not null and t.assignment_mode = 'group' then
    insert into public.task_assignees (task_id, user_id, store_id)
    select v_id, m.user_id, t.store_id from public.memberships m
    where m.store_id = t.store_id and m.active and m.user_id = any (t.assignee_ids)
    on conflict do nothing;
  end if;
  return v_id;
end $$;
revoke execute on function public.insert_occurrence(public.task_templates, date) from public, anon, authenticated;

-- ===== 繰り返し生成（0005 と同じ。1回分の作成を insert_occurrence に共通化） =====
create or replace function public.generate_recurring_tasks(p_store uuid)
returns int language plpgsql security definer set search_path = public as $$
declare
  v_tz text; v_today date; v_until date; v_d date; v_count int := 0; t public.task_templates;
begin
  if auth.uid() is not null and not public.is_member(p_store) then raise exception '権限がありません'; end if;
  perform pg_advisory_xact_lock(hashtext('gen:' || p_store::text));
  select timezone into v_tz from public.stores where id = p_store;
  if v_tz is null then return 0; end if;
  v_today := (now() at time zone v_tz)::date;
  v_until := v_today + 1;
  for t in select * from public.task_templates where store_id = p_store and active loop
    v_d := greatest(coalesce(t.last_generated_date + 1, t.start_date), v_today - 7, t.start_date);
    while v_d <= v_until and (t.end_date is null or v_d <= t.end_date) loop
      if public.template_occurs_on(t, v_d) and public.insert_occurrence(t, v_d) is not null then
        v_count := v_count + 1;
      end if;
      v_d := v_d + 1;
    end loop;
    update public.task_templates set last_generated_date = greatest(coalesce(last_generated_date, v_until), v_until)
    where id = t.id;
  end loop;
  return v_count;
end $$;
revoke execute on function public.generate_recurring_tasks(uuid) from public, anon;
grant execute on function public.generate_recurring_tasks(uuid) to authenticated;

-- 先の回のタスクを今すぐ作成して ID を返す（院長・管理者のみ）。既にあればその ID
create or replace function public.materialize_occurrence(p_template uuid, p_date date)
returns uuid language plpgsql security definer set search_path = public as $$
declare t public.task_templates; v_id uuid;
begin
  select * into t from public.task_templates where id = p_template;
  if t.id is null or not public.is_manager(t.store_id) then raise exception '権限がありません'; end if;
  perform pg_advisory_xact_lock(hashtext('gen:' || t.store_id::text));
  select x.id into v_id
    from public.tasks x join public.task_templates y on y.id = x.template_id
    where y.series_id = t.series_id and x.occurrence_date = p_date
    order by x.deleted_at nulls first limit 1;
  if v_id is not null then
    if exists (select 1 from public.tasks where id = v_id and deleted_at is not null) then
      raise exception 'この回は削除されています';
    end if;
    return v_id;
  end if;
  if not t.active or not public.template_occurs_on(t, p_date) then raise exception 'この日は繰り返しの対象日ではありません'; end if;
  return public.insert_occurrence(t, p_date);
end $$;
revoke execute on function public.materialize_occurrence(uuid, date) from public, anon;
grant execute on function public.materialize_occurrence(uuid, date) to authenticated;
