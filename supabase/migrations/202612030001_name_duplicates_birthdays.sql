begin;
CREATE OR REPLACE FUNCTION public.videira_master_change_report(p_action text DEFAULT 'history'::text, p_data jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare me videira.profiles;result jsonb;rows_json jsonb;total integer;page integer:=greatest(0,least(100000,coalesce((p_data->>'page')::integer,0)));started timestamptz;begin
 select * into me from videira.profiles where id=auth.uid() and active and registration_deleted_at is null and role='master';
 if me.id is null then raise insufficient_privilege;end if;
 select started_at into started from videira_private.change_report_settings;
 if p_action='duplicates' then
 with records as (
 select p.organization_id,'person'::text kind,p.id,p.full_name name,p.phone,p.birth_date,c.church_id,ch.name church,n.name network,c.name cell,null::text username,l.profile_id linked_profile,null::text role,p.category::text category
 from videira.people p join videira.cells c on c.id=p.cell_id join videira.churches ch on ch.id=c.church_id join videira.networks n on n.id=c.network_id left join videira_private.member_leader_access l on l.member_id=p.id
 where p.organization_id=me.organization_id and p.active and p.registration_deleted_at is null
 union all
 select p.organization_id,'profile',p.id,p.display_name,d.phone,d.birth_date,p.church_id,ch.name,n.name,null,p.username,null::uuid,p.role::text,null::text
 from videira.profiles p left join videira_private.profile_details d on d.user_id=p.id left join videira.churches ch on ch.id=p.church_id left join videira.networks n on n.id=p.network_id
 where p.organization_id=me.organization_id and p.active and p.registration_deleted_at is null
 ),normalized as (
 select *,videira_private.registration_phone_key(phone) phone_key,videira_private.registration_name_key(name) name_key,
 kind||':'||id::text record_key,
 case when kind='profile' then 'profile:'||id::text when linked_profile is not null then 'profile:'||linked_profile::text else 'person:'||id::text end identity_key
 from records
 ),candidates as (
 select 'name' basis,name_key,null::text phone_key,null::date birth_date,
 array_agg(record_key order by record_key) record_keys,count(distinct identity_key) identities
 from normalized where name_key is not null group by name_key having count(distinct identity_key)>1
 union all
 select 'contact',null::text,phone_key,birth_date,array_agg(record_key order by record_key),count(distinct identity_key)
 from normalized where phone_key is not null and birth_date is not null group by phone_key,birth_date having count(distinct identity_key)>1
 ),merged as (
 select record_keys,max(identities) identities,max(name_key) name_key,max(phone_key) phone_key,max(birth_date) birth_date,jsonb_agg(basis order by basis) match_types
 from candidates group by record_keys
 ),grouped as (
 select m.name_key,m.phone_key,m.birth_date,m.identities,m.match_types,
 (select jsonb_agg(to_jsonb(r)-'organization_id'-'phone_key'-'name_key'-'record_key'-'identity_key' order by r.name,r.kind,r.id) from normalized r where r.record_key=any(m.record_keys)) records
 from merged m
 )
 select coalesce(jsonb_agg(to_jsonb(g) order by coalesce(name_key,phone_key),birth_date),'[]') into rows_json from grouped g;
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
end $function$
;
CREATE OR REPLACE FUNCTION videira_private.monthly_birthdays()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare me videira.profiles;
 current_month integer:=extract(month from now() at time zone 'America/Maceio');
begin
 select * into me from videira.profiles where id=auth.uid() and active;
 if me.id is null then raise insufficient_privilege; end if;

 return jsonb_build_object('month',current_month,'entries',coalesce((
 select jsonb_agg(to_jsonb(entry) order by entry.day,entry.name)
 from (
 select p.full_name as name,p.category::text as kind,c.name as group_name,
 extract(day from p.birth_date)::integer as day,
 case when exists(select 1 from videira_private.person_photos f where f.person_id=p.id) then p.id end as member_photo_id,
 null::text as avatar_path
 from videira.people p
 join videira.cells c on c.id=p.cell_id
 where p.organization_id=me.organization_id and p.active and c.active
 and p.category='Membro'
 and extract(month from p.birth_date)=current_month
 and videira_private.can_cell(c.id)
 union all
 select p.display_name,p.role::text,coalesce(linked.names,ch.name),
 extract(day from d.birth_date)::integer,null::uuid,d.photo_path
 from videira.profiles p
 join videira_private.profile_details d on d.user_id=p.id
 left join videira.churches ch on ch.id=p.church_id
 left join lateral (
 select string_agg(distinct c.name, ', ' order by c.name) as names
 from videira.cells c
 where c.organization_id=me.organization_id and c.active
 and p.id in (c.leader_id,c.discipler_id) and videira_private.can_cell(c.id)
 ) linked on true
 where p.organization_id=me.organization_id and p.active
 and extract(month from d.birth_date)=current_month
 -- A verified leader/member link represents one person, not two birthdays.
 and not exists (
  select 1 from videira_private.member_leader_access l
  join videira.people m on m.id=l.member_id
  join videira.cells mc on mc.id=m.cell_id
  where l.profile_id=p.id and m.organization_id=me.organization_id
   and m.active and m.registration_deleted_at is null and m.category='Membro' and mc.active
   and extract(month from m.birth_date)=current_month and videira_private.can_cell(mc.id)
 )
 and (
 p.id=me.id
 or me.role in ('master','supervisor')
 or (me.role in ('predio','obreiro') and p.church_id=me.church_id and (me.role='predio' or videira_private.worker_network_scope(me.network_id,p.network_id)))
 or ((me.role='pastor' and p.network_id=me.network_id) or videira_private.kids_supervision(me.organization_id,p.network_id))
 or exists (
 select 1 from videira.cells c
 where c.organization_id=me.organization_id and c.active
 and p.id in (c.leader_id,c.discipler_id)
 and videira_private.can_cell(c.id)
 )
 )
 ) entry
 ),'[]'::jsonb));
end $function$
;
notify pgrst,'reload schema';
commit;
select 'Relatório por nome e contato e aniversários sem repetição vinculada ativados.' as resultado;
