alter publication supabase_realtime drop table public.items, public.checkins;

drop function public.set_progress(uuid, uuid, int, int, int, smallint, numeric);
drop function public.log_increment(uuid, uuid);
drop function public.check_in(public.hobby_kind, date);
drop function public.finish_item(uuid);

drop table public.logs;
drop table public.checkins;
drop table public.items;
drop table public.catalog_entries;

drop type public.hobby_kind;

delete from public.widget_push_tokens where widget_kind = 'hobby';
alter table public.widget_push_tokens drop constraint widget_push_tokens_widget_kind_check;
alter table public.widget_push_tokens add constraint widget_push_tokens_widget_kind_check check (widget_kind in ('notes'));
