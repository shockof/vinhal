begin;
create table videira_private.change_report_settings(id boolean primary key default true check(id),started_at timestamptz not null default now());
insert into videira_private.change_report_settings default values;
create table videira_private.registration_changes (
 id bigint generated always as identity primary key,organization_id uuid not null,occurred_at timestamptz not null default clock_timestamp(),
 actor_id uuid,actor_name text not null,actor_role text,entity text not null,entity_id uuid not null,target_name text not null,church_id uuid,
 action text not null,fields text[] not null,before_data jsonb not null,after_data jsonb not null
);
alter table videira_private.registration_changes enable row level security;
revoke all on videira_private.registration_changes,videira_private.change_report_settings from public,anon,authenticated;
create index registration_changes_org_date on videira_private.registration_changes(organization_id,occurred_at desc,id desc);
create or replace function videira_private.capture_registration_change()
returns trigger language plpgsql security definer set search_path='' as $$
declare raw_old jsonb:='{}';raw_new jsonb:='{}';snapshot jsonb;before_value jsonb:='{}';after_value jsonb:='{}';allowed text[];changed text[];key text;org uuid;church uuid;target uuid;target_name text;actor videira.profiles;entity text;photo boolean:=false;
begin
 if tg_op<>'INSERT' then raw_old:=to_jsonb(old);end if;
 if tg_op<>'DELETE' then raw_new:=to_jsonb(new);end if;
 if raw_old=raw_new then return null;end if;
 snapshot:=case when tg_op='DELETE' then raw_old else raw_new end;
 entity:=tg_table_name;
 if tg_table_name in ('people','profiles','cells','churches','networks') then
  target:=(snapshot->>'id')::uuid;org:=(snapshot->>'organization_id')::uuid;church:=nullif(snapshot->>'church_id','')::uuid;
  target_name:=coalesce(snapshot->>'full_name',snapshot->>'display_name',snapshot->>'name','Cadastro');
  if tg_table_name='people' then select c.church_id into church from videira.cells c where c.id=(snapshot->>'cell_id')::uuid;end if;
  if tg_table_name='churches' then church:=target;end if;
 elsif tg_table_name in ('profile_details','leadership_photos') then
  target:=(snapshot->>'user_id')::uuid;entity:='profiles';
  select p.organization_id,p.church_id,p.display_name into org,church,target_name from videira.profiles p where p.id=target;
 else
  target:=(snapshot->>'person_id')::uuid;entity:='people';
  select p.organization_id,c.church_id,p.full_name into org,church,target_name from videira.people p join videira.cells c on c.id=p.cell_id where p.id=target;
 end if;
 if org is null then return null;end if;
 allowed:=case tg_table_name
 when 'people' then array['full_name','phone','birth_date','category','cell_id','active','baptized','encounter_with_god','marital_status','is_tither','registration_deleted_at']
 when 'profiles' then array['display_name','username','card_name','role','church_id','network_id','active','registration_deleted_at']
 when 'cells' then array['name','church_id','network_id','leader_id','discipler_id','meeting_schedule','private_address','latitude','longitude','address_details','active','is_paused','is_institutional']
 when 'churches' then array['name','municipality','active']
 when 'networks' then array['name','church_id','kind','active']
 when 'profile_details' then array['phone','birth_date','contact_email']
 when 'person_courses' then array['course'] else array[]::text[] end;
 foreach key in array allowed loop
  if raw_old ? key then before_value:=before_value||jsonb_build_object(key,raw_old->key);end if;
  if raw_new ? key then after_value:=after_value||jsonb_build_object(key,raw_new->key);end if;
 end loop;
 if tg_table_name in ('person_photos','leadership_photos') or (tg_table_name='profile_details' and raw_old->'photo_path' is distinct from raw_new->'photo_path') then
  before_value:=before_value||jsonb_build_object('foto',case when tg_op='INSERT' then null else 'Foto anterior' end);
  after_value:=after_value||jsonb_build_object('foto',case when tg_op='DELETE' then null else 'Nova foto' end);
 end if;
 select array_agg(k order by k) into changed from (select jsonb_object_keys(before_value||after_value) k) t where before_value->k is distinct from after_value->k;
 if coalesce(cardinality(changed),0)=0 then return null;end if;
 select * into actor from videira.profiles where id=auth.uid();
 insert into videira_private.registration_changes(organization_id,actor_id,actor_name,actor_role,entity,entity_id,target_name,church_id,action,fields,before_data,after_data)
 values(org,auth.uid(),coalesce(actor.display_name,'Sistema / administração'),actor.role::text,entity,target,coalesce(target_name,'Cadastro'),church,
 case when tg_table_name='person_courses' then case when tg_op='DELETE' then 'course_unmark' else 'course_mark' end
 when tg_op='DELETE' then 'delete' when tg_op='INSERT' then case when tg_table_name in ('profile_details','person_photos','leadership_photos') then 'update' else 'insert' end
 when nullif(raw_old->>'registration_deleted_at','') is null and nullif(raw_new->>'registration_deleted_at','') is not null then 'archive'
 when nullif(raw_old->>'registration_deleted_at','') is not null and nullif(raw_new->>'registration_deleted_at','') is null then 'restore' else 'update' end,
 changed,before_value,after_value);
 return null;
end $$;
revoke all on function videira_private.capture_registration_change() from public,anon,authenticated;
do $$ declare item text;begin
 foreach item in array array['videira.people','videira.profiles','videira.cells','videira.churches','videira.networks','videira_private.profile_details','videira_private.person_courses','videira_private.person_photos','videira_private.leadership_photos'] loop
 execute format('create trigger capture_registration_change after insert or update or delete on %s for each row execute function videira_private.capture_registration_change()',item);
 end loop;
end $$;
create or replace function public.videira_master_change_report(p_action text default 'history',p_data jsonb default '{}')
returns jsonb language plpgsql security definer set search_path='' as $$
declare me videira.profiles;result jsonb;rows_json jsonb;total integer;page integer:=greatest(0,least(100000,coalesce((p_data->>'page')::integer,0)));started timestamptz;begin
 select * into me from videira.profiles where id=auth.uid() and active and registration_deleted_at is null and role='master';
 if me.id is null then raise insufficient_privilege;end if;
 select started_at into started from videira_private.change_report_settings;
 if p_action='duplicates' then
 with records as (
 select p.organization_id,'person'::text kind,p.id,p.full_name name,p.phone,p.birth_date,c.church_id,ch.name church,n.name network,c.name cell,null::text username,l.profile_id linked_profile
 from videira.people p join videira.cells c on c.id=p.cell_id join videira.churches ch on ch.id=c.church_id join videira.networks n on n.id=c.network_id left join videira_private.member_leader_access l on l.member_id=p.id
 where p.organization_id=me.organization_id and p.active and p.registration_deleted_at is null
 union all
 select p.organization_id,'profile',p.id,p.display_name,d.phone,d.birth_date,p.church_id,ch.name,n.name,null,p.username,null::uuid
 from videira.profiles p join videira_private.profile_details d on d.user_id=p.id left join videira.churches ch on ch.id=p.church_id left join videira.networks n on n.id=p.network_id
 where p.organization_id=me.organization_id and p.active and p.registration_deleted_at is null
 ),normalized as (select *,videira_private.registration_phone_key(phone) phone_key from records where birth_date is not null),
 grouped as (select phone_key,birth_date,jsonb_agg(to_jsonb(r)-'organization_id'-'phone_key' order by name,kind,id) records,
 count(*)-(select count(*) from normalized m where m.kind='person' and m.phone_key=r.phone_key and m.birth_date=r.birth_date and exists(select 1 from normalized a where a.kind='profile' and a.id=m.linked_profile and a.phone_key=m.phone_key and a.birth_date=m.birth_date)) identities
 from normalized r where phone_key is not null group by phone_key,birth_date)
 select coalesce(jsonb_agg(to_jsonb(g) order by birth_date,phone_key),'[]') into rows_json from grouped g where identities>1;
 return jsonb_build_object('groups',rows_json,'generated_at',now());
 elsif p_action<>'history' then raise exception 'Operação inválida';end if;
 with history as (
 select 'new:'||l.id id,l.occurred_at,l.actor_id,l.actor_name,l.actor_role,l.entity,l.entity_id,l.target_name,l.church_id,l.action,l.fields,l.before_data,l.after_data,false legacy from videira_private.registration_changes l where l.organization_id=me.organization_id
 union all
 select 'old:'||a.id,a.occurred_at,a.actor_id,coalesce(actor.display_name,'Sistema / administração'),actor.role::text,a.entity,
 case when a.entity_id ~* '^[0-9a-f-]{36}$' then a.entity_id::uuid end,
 coalesce(p.full_name,pr.display_name,c.name,ch.name,n.name,a.entity_id),coalesce(c.church_id,p_cell.church_id,pr.church_id,ch.id,n.church_id),a.action,array[]::text[],'{}','{}',true
 from videira.audit_log a left join videira.profiles actor on actor.id=a.actor_id
 left join videira.people p on a.entity='people' and p.id::text=a.entity_id left join videira.cells p_cell on p_cell.id=p.cell_id
 left join videira.profiles pr on a.entity='profiles' and pr.id::text=a.entity_id
 left join videira.cells c on a.entity='cells' and c.id::text=a.entity_id
 left join videira.churches ch on a.entity='churches' and ch.id::text=a.entity_id
 left join videira.networks n on a.entity='networks' and n.id::text=a.entity_id
 where a.organization_id=me.organization_id and a.occurred_at<started and a.entity in ('people','profiles','cells','churches','networks')
 ),filtered as (select * from history h where
 (nullif(p_data->>'from','') is null or h.occurred_at>=(p_data->>'from')::date::timestamp at time zone 'America/Maceio') and
 (nullif(p_data->>'to','') is null or h.occurred_at<((p_data->>'to')::date+1)::timestamp at time zone 'America/Maceio') and
 (nullif(p_data->>'actor','') is null or h.actor_id=(p_data->>'actor')::uuid) and
 (nullif(p_data->>'entity','') is null or h.entity=p_data->>'entity') and
 (nullif(p_data->>'action','') is null or h.action=p_data->>'action') and
 (nullif(p_data->>'church','') is null or h.church_id=(p_data->>'church')::uuid) and
 (nullif(btrim(p_data->>'search'),'') is null or position(lower(btrim(p_data->>'search')) in lower(h.target_name||' '||h.actor_name))>0)
 ) select jsonb_build_object('total',(select count(*) from filtered),'rows',coalesce((select jsonb_agg(t) from (select * from filtered order by occurred_at desc,id desc limit 50 offset page*50)t),'[]')) into result;
 return result||jsonb_build_object('started_at',started,'page',page,'actors',coalesce((select jsonb_agg(t) from (select id,display_name,username from videira.profiles where organization_id=me.organization_id order by display_name)t),'[]'));
end $$;
revoke all on function public.videira_master_change_report(text,jsonb) from public,anon;
grant execute on function public.videira_master_change_report(text,jsonb) to authenticated;
notify pgrst,'reload schema';
commit;
select 'Relatório de alterações e duplicados ativado exclusivamente para Master.' as resultado;
