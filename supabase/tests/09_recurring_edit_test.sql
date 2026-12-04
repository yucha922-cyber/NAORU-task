-- 0009 の検証（0001〜0008 と各テストの後に実行）
set role authenticated;
set request.jwt.sub = '00000000-0000-0000-0000-00000000000a'; -- 管理者A
select id as s1 from stores where name = '渋谷院' \gset
insert into task_templates(store_id,title,frequency,day_of_month,start_date,created_by)
  values (:'s1','福利厚生申請','monthly',extract(day from current_date)::int,current_date,'00000000-0000-0000-0000-00000000000a') returning id as tp \gset
select (series_id = id) as series_is_self from task_templates where id = :'tp';
\echo '--- materialize next month occurrence now (expect same id twice)'
select public.materialize_occurrence(:'tp', (current_date + interval '1 month')::date) as m1 \gset
select (public.materialize_occurrence(:'tp', (current_date + interval '1 month')::date) = :'m1') as same_id;
select title, due_date = (current_date + interval '1 month')::date as right_day from tasks where id = :'m1';
\echo '--- expect error: not an occurrence day'
select public.materialize_occurrence(:'tp', current_date + 1);
\echo '--- split: new template from 2 months later, same series'
insert into task_templates(store_id,title,frequency,day_of_month,start_date,series_id,created_by)
  values (:'s1','福利厚生申請（新）','monthly',extract(day from current_date)::int,(current_date + interval '2 month')::date,:'tp','00000000-0000-0000-0000-00000000000a') returning id as tp2 \gset
update task_templates set end_date = (current_date + interval '2 month')::date - 1 where id = :'tp';
\echo '--- new template must not duplicate the already-made day of the series'
update task_templates set start_date = (current_date + interval '1 month')::date where id = :'tp2';
select public.materialize_occurrence(:'tp2', (current_date + interval '1 month')::date) = :'m1' as reused_series_task;
\echo '--- series_id cannot be changed (silently kept)'
update task_templates set series_id = :'tp2' where id = :'tp2';
select (series_id = :'tp') as series_kept from task_templates where id = :'tp2';
\echo '--- deleted occurrence is not recreated'
update tasks set deleted_at = now() where id = :'m1';
select public.materialize_occurrence(:'tp', (current_date + interval '1 month')::date);
\echo '--- generator still works'
select public.generate_recurring_tasks(:'s1') >= 0 as gen_ok;
select count(*) as today_count from tasks where template_id in (:'tp', :'tp2') and occurrence_date = current_date;
\echo '--- staff B cannot materialize'
set request.jwt.sub = '00000000-0000-0000-0000-00000000000b';
select public.materialize_occurrence(:'tp2', (current_date + interval '3 month')::date);
\echo '--- expect error: link to a series of another store'
set request.jwt.sub = '00000000-0000-0000-0000-00000000000c'; -- FC店の管理者C
select id as s2 from stores where name = 'FC店' \gset
insert into task_templates(store_id,title,frequency,start_date,series_id) values (:'s2','x','daily',current_date,:'tp');
reset role;
