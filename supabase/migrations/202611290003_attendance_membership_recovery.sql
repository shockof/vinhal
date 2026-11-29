begin;
-- Baptism and encounter are independent records, not membership promotion triggers.
drop trigger enforce_church_membership on videira.people;
create or replace function videira_private.enforce_church_membership()
returns trigger language plpgsql set search_path='' as $$ begin return new;end $$;
-- Retain the old signature safely for older callers; a boolean cannot prove worship attendance.
create or replace function videira_private.membership_label(category videira.person_category,encounter boolean)
returns text language sql immutable set search_path='' as $$
 select case when category='Membro' then 'Membro da célula' else 'Visitante' end;
$$;
create or replace function videira_private.membership_label(category videira.person_category,person uuid)
returns text language sql stable security definer set search_path='' as $$
 select case when category<>'Membro' then 'Visitante'
 when exists(select 1 from videira.people p where p.id=person and p.baptized='Sim' and p.encounter_with_god) and (select count(*) from videira_private.worship_attendance w join videira_private.worship_calls c on c.id=w.call_id where w.person_id=person and w.present)>=4 then 'Membro da igreja'
 else 'Membro da célula' end;
$$;
revoke all on function videira_private.membership_label(videira.person_category,uuid) from public,anon;
grant execute on function videira_private.membership_label(videira.person_category,uuid) to authenticated;
CREATE OR REPLACE FUNCTION public.videira_portal(p_action text, p_data jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare me videira.profiles; target uuid; destination uuid; photo_bytes bytea;
begin
 select * into me from videira.profiles where id=auth.uid() and active;
 if me.id is null then raise exception 'Acesso indisponível' using errcode='42501'; end if;
 if p_action='birthdays' then
 return videira_private.monthly_birthdays();
 elsif p_action='load' then
 return jsonb_build_object('profile',to_jsonb(me),
 'cell_trainees',videira_private.cell_trainees(),
 'churches',coalesce((select jsonb_agg(t) from (select * from videira.churches order by name)t),'[]'),
 'networks',coalesce((select jsonb_agg(t) from (select * from videira.networks order by name)t),'[]'),
 'cells',coalesce((select jsonb_agg(t) from (select * from videira.cells where active order by name)t),'[]'),
 'people',coalesce((select jsonb_agg(t) from (
 select p.*,videira_private.membership_label(p.category,p.id) as membership_status,p.id in (select videira_private.regular_leadership_members()) as leadership_member
 from videira.people p where p.active order by p.full_name
 )t),'[]'),
 'cell_leadership',public.videira_cell_leadership(),
 'profiles',coalesce((select jsonb_agg(t) from (select id,username,card_name,display_name,role,church_id,network_id,active from videira.profiles where registration_deleted_at is null order by display_name)t),'[]'),
 'meetings',coalesce((select jsonb_agg(t) from (select * from videira.meetings where deleted_at is null order by meeting_date)t),'[]'),
 'archived_meetings',coalesce((select jsonb_agg(t) from (select id,cell_id,meeting_date,deleted_at from videira.meetings where deleted_at is not null and videira_private.can_manage_calls(cell_id) order by meeting_date desc)t),'[]'),
 'attendance',coalesce((select jsonb_agg(t) from videira.attendance t),'[]'));
 elsif p_action='church' then
 if me.role not in ('master','supervisor') then raise insufficient_privilege; end if;
 if nullif(trim(p_data->>'municipality'),'') is null then raise exception 'Informe o município'; end if;
 if p_data->>'id' is null then
 insert into videira.churches(organization_id,name,municipality) values(me.organization_id,trim(p_data->>'name'),trim(p_data->>'municipality')) returning id into target;
 else
 update videira.churches set name=trim(p_data->>'name'),municipality=trim(p_data->>'municipality') where id=(p_data->>'id')::uuid returning id into target;
 end if;
 elsif p_action='network' then
 if me.role not in ('master','supervisor','predio') then raise insufficient_privilege; end if;
 if p_data->>'id' is null then
 insert into videira.networks(organization_id,church_id,name,kind) values(me.organization_id,(p_data->>'church_id')::uuid,trim(p_data->>'name'),coalesce(p_data->>'kind','regular')) returning id into target;
 else
 update videira.networks set name=trim(p_data->>'name'),kind=p_data->>'kind' where id=(p_data->>'id')::uuid returning id into target;
 end if;
 elsif p_action='cell' then
 if me.role not in ('master','supervisor','predio') then
 if (me.role not in ('pastor','obreiro','supervisora_kids') or p_data->>'id' is not null) and not videira_private.can_edit_pastoral_cell(nullif(p_data->>'id','')::uuid) then
 raise insufficient_privilege;
 end if;
 end if;
 if p_data->>'id' is null then
 insert into videira.cells(organization_id,church_id,network_id,name,meeting_schedule,private_address,latitude,longitude,leader_id,discipler_id,address_details,is_paused,is_institutional)
 values(me.organization_id,(p_data->>'church_id')::uuid,(p_data->>'network_id')::uuid,trim(p_data->>'name'),p_data->>'meeting_schedule',p_data->>'private_address',nullif(p_data->>'latitude','')::float8,nullif(p_data->>'longitude','')::float8,nullif(p_data->>'leader_id','')::uuid,nullif(p_data->>'discipler_id','')::uuid,coalesce(p_data->'address_details','{}'::jsonb),coalesce((p_data->>'is_paused')::boolean,false),coalesce((p_data->>'is_institutional')::boolean,false)) returning id into target;
 else
 update videira.cells set name=trim(p_data->>'name'),meeting_schedule=p_data->>'meeting_schedule',private_address=p_data->>'private_address',latitude=nullif(p_data->>'latitude','')::float8,longitude=nullif(p_data->>'longitude','')::float8,leader_id=nullif(p_data->>'leader_id','')::uuid,discipler_id=nullif(p_data->>'discipler_id','')::uuid,address_details=coalesce(p_data->'address_details',address_details),
 is_paused=coalesce((p_data->>'is_paused')::boolean,is_paused),is_institutional=case when p_data ? 'is_institutional' then (p_data->>'is_institutional')::boolean else is_institutional end
 where id=(p_data->>'id')::uuid returning id into target;
 end if;
 elsif p_action='person_photo' then
 if not exists(select 1 from videira.people where id=(p_data->>'id')::uuid and active) then
 raise insufficient_privilege;
 end if;
 return jsonb_build_object('photo_base64',(
 select replace(encode(jpeg,'base64'),chr(10),'')
 from videira_private.person_photos where person_id=(p_data->>'id')::uuid
 ));
 elsif p_action='person' then
 destination:=nullif(p_data->>'cell_id','')::uuid;
 if p_data->>'id' is null then
 insert into videira.people(organization_id,cell_id,full_name,phone,category,baptized,marital_status,birth_date,is_tither)
 values(me.organization_id,(p_data->>'cell_id')::uuid,trim(p_data->>'full_name'),p_data->>'phone',(p_data->>'category')::videira.person_category,p_data->>'baptized',p_data->>'marital_status',videira_private.parse_birth_date(p_data->>'birth_date'),nullif(p_data->>'is_tither','')::boolean) returning id into target;
 else
 if destination is not null and not exists(
 select 1 from videira.cells where id=destination and active and organization_id=me.organization_id
 ) then raise exception 'Selecione uma célula ativa no seu escopo.' using errcode='42501'; end if;
 update videira.people set cell_id=coalesce(destination,cell_id),full_name=trim(p_data->>'full_name'),phone=p_data->>'phone',category=(p_data->>'category')::videira.person_category,baptized=p_data->>'baptized',marital_status=p_data->>'marital_status', is_tither=case when p_data ? 'is_tither' then nullif(p_data->>'is_tither','')::boolean else is_tither end,
 birth_date=case when p_data ? 'birth_date' then videira_private.parse_birth_date(p_data->>'birth_date') else birth_date end
 where id=(p_data->>'id')::uuid and active
 and (not (p_data ? 'original_cell_id') or cell_id=(p_data->>'original_cell_id')::uuid)
 returning id into target;
 end if;
 if target is not null and p_data ? 'photo_base64' then
 if length(coalesce(p_data->>'photo_base64','')) not between 8 and 700000
 or (p_data->>'photo_base64') !~ '^[A-Za-z0-9+/]+={0,2}$' then
 raise exception 'Escolha uma foto JPEG válida.';
 end if;
 photo_bytes:=decode(p_data->>'photo_base64','base64');
 if substring(photo_bytes from 1 for 3)<>decode('ffd8ff','hex') then
 raise exception 'Escolha uma foto JPEG válida.';
 end if;
 insert into videira_private.person_photos(person_id,jpeg) values(target,photo_bytes)
 on conflict(person_id) do update set jpeg=excluded.jpeg;
 end if;
 elsif p_action='cell_trainee' then
 return videira_private.set_cell_trainee((p_data->>'cell_id')::uuid,nullif(p_data->>'person_id','')::uuid);
 elsif p_action='meeting_archive' then
 return public.videira_call_archive((p_data->>'id')::uuid,coalesce((p_data->>'restore')::boolean,false));
 elsif p_action='meeting' then
 return videira.record_meeting((p_data->>'cell_id')::uuid,(p_data->>'date')::date,p_data->'attendance');
 else raise exception 'Operação inválida';
 end if;
 if target is null then raise exception 'Registro indisponível' using errcode='42501'; end if;
 return jsonb_build_object('id',target);
end $function$
;
CREATE OR REPLACE FUNCTION public.videira_discipleship(p_month date, p_person uuid DEFAULT NULL::uuid, p_course text DEFAULT NULL::text, p_marked boolean DEFAULT NULL::boolean)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare me videira.profiles; person videira.people;
begin
 select * into me from videira.profiles where id=auth.uid() and active;
 if not found or me.role not in ('master','discipulador','pastor','predio','obreiro','supervisor','supervisora_kids') then raise exception 'Acesso negado' using errcode='42501'; end if;
 if p_month is null or extract(day from p_month)<>1 then raise exception 'Mês inválido'; end if;
 if p_person is not null then
 if me.role not in ('master','discipulador','pastor','predio','obreiro','supervisor','supervisora_kids') or p_marked is null or p_course is null or p_course not in ('maturidade','ctl','apocalipse','seminario') then raise exception 'Alteração não permitida' using errcode='42501'; end if;
 select p.* into person from videira.people p join videira.cells c on c.id=p.cell_id where p.id=p_person and p.active and p.organization_id=me.organization_id and true and videira_private.can_discipleship_cell(c.id) for update of p;
 if not found then raise exception 'Cadastro fora do seu discipulado' using errcode='42501'; end if;
 if p_marked then
 insert into videira_private.person_courses(person_id,course,marked_by) values(p_person,p_course,me.id) on conflict do nothing;
 
 else
 delete from videira_private.person_courses where person_id=p_person and course=p_course;
 end if;
 return jsonb_build_object('ok',true);
 end if;
 return (
 with scoped_people as materialized (
 select p.id,p.full_name,p.phone,p.category,p.encounter_with_god,p.baptized,p.is_tither,c.id as cell_id,c.name as cell_name,coalesce(nullif(btrim(l.card_name),''),l.username,l.display_name) as leader
 from videira.people p join videira.cells c on c.id=p.cell_id
 left join videira.profiles l on l.id=c.leader_id and l.organization_id=c.organization_id
 where p.active and p.organization_id=me.organization_id and true and videira_private.can_discipleship_cell(c.id)
 )
 select coalesce(jsonb_agg(jsonb_build_object('id',p.id,'nome',p.full_name,'telefone',p.phone,'encounter_with_god',p.encounter_with_god,'baptized',p.baptized,'is_tither',p.is_tither,'celula',p.cell_name,'celulaId',p.cell_id,'lider',p.leader,
 'situacao',videira_private.membership_label(p.category,p.id),
 'presencas',a.month_present,'faltas',a.month_absent,'cursos',k.courses) order by p.cell_name,p.cell_id,p.full_name,p.id),'[]'::jsonb)
 from scoped_people p
 cross join lateral (
 select count(*) filter(where a.present) as total_present,
 count(*) filter(where a.present and m.meeting_date>=p_month and m.meeting_date<p_month+interval '1 month') as month_present,
 count(*) filter(where not a.present and m.meeting_date>=p_month and m.meeting_date<p_month+interval '1 month') as month_absent
 from videira.attendance a join videira.meetings m on m.id=a.meeting_id where a.person_id=p.id and m.deleted_at is null
 ) a
 cross join lateral (select coalesce(array_agg(pc.course order by pc.course),'{}'::text[]) as courses from videira_private.person_courses pc where pc.person_id=p.id) k
 );
end $function$
;
CREATE OR REPLACE FUNCTION public.videira_youth_report_scope()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare me videira.profiles;
begin
 select * into me from videira.profiles where id=auth.uid() and active and registration_deleted_at is null;
 if not found then raise insufficient_privilege;end if;
 if not exists(select 1 from videira_private.youth_report_administrators a where a.user_id=me.id) then return null;end if;
 return (
 with scoped_cells as materialized (
 select c.* from videira.cells c where c.active and videira_private.can_report_cell(c.id)
 ), scoped_people as materialized (
 select p.*,videira_private.membership_label(p.category,p.id) as membership_status
 from videira.people p join scoped_cells c on c.id=p.cell_id and c.organization_id=p.organization_id where p.active
 ), scoped_meetings as materialized (
 select m.* from videira.meetings m join scoped_cells c on c.id=m.cell_id and c.organization_id=m.organization_id where m.deleted_at is null
 )
 select jsonb_build_object(
 'report_youth_all_churches',true,
 'churches',(select coalesce(jsonb_agg(to_jsonb(c) order by c.name,c.id),'[]'::jsonb) from videira.churches c where c.organization_id=me.organization_id),
 'networks',(select coalesce(jsonb_agg(to_jsonb(n) order by n.name,n.id),'[]'::jsonb) from videira.networks n where n.organization_id=me.organization_id and n.kind<>'kids' and lower(regexp_replace(btrim(n.name),'^rede[[:space:]]+','','i'))='jovens'),
 'cells',(select coalesce(jsonb_agg(to_jsonb(c) order by c.name,c.id),'[]'::jsonb) from scoped_cells c),
 'people',(select coalesce(jsonb_agg(to_jsonb(p) order by p.full_name,p.id),'[]'::jsonb) from scoped_people p),
 'meetings',(select coalesce(jsonb_agg(to_jsonb(m) order by m.meeting_date,m.id),'[]'::jsonb) from scoped_meetings m),
 'attendance',(select coalesce(jsonb_agg(to_jsonb(a)),'[]'::jsonb) from videira.attendance a join scoped_meetings m on m.id=a.meeting_id join scoped_people p on p.id=a.person_id),
 'cell_leadership',(select coalesce(jsonb_agg(jsonb_build_object('id',p.id,'display_name',p.display_name,'username',p.username,'card_name',p.card_name) order by p.display_name,p.id),'[]'::jsonb) from videira.profiles p where p.organization_id=me.organization_id and exists(select 1 from scoped_cells c where p.id in (c.leader_id,c.discipler_id))),
 'cell_trainees',(select coalesce(jsonb_object_agg(t.cell_id,t.person_id),'{}'::jsonb) from videira_private.cell_trainee t join scoped_cells c on c.id=t.cell_id),
 'profiles','[]'::jsonb
 )
 );
end $function$
;
CREATE OR REPLACE FUNCTION public.videira_discipleship_person_field(p_person uuid, p_field text, p_value text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$ declare me videira.profiles; target uuid; begin
 select * into me from videira.profiles where id=auth.uid() and active;
 if not found or me.role not in ('master','discipulador','pastor','predio','obreiro','supervisor','supervisora_kids') then raise insufficient_privilege; end if;
 if p_field='is_tither' and not videira_private.can_edit_tithe(me.id) then raise insufficient_privilege;end if; if p_field is null or p_value is null or p_field not in ('encounter_with_god','baptized','is_tither') or p_value not in ('Sim','Não','Não informado') then raise exception 'Seleção inválida'; end if;
 update videira.people p set encounter_with_god=case when p_field='encounter_with_god' then p_value='Sim' else p.encounter_with_god end,
 
 baptized=case when p_field='baptized' then p_value else p.baptized end,
 is_tither=case when p_field='is_tither' then case p_value when 'Sim' then true when 'Não' then false end else p.is_tither end
 from videira.cells c where p.id=p_person and p.active and p.organization_id=me.organization_id and p.cell_id=c.id and true and videira_private.can_discipleship_cell(c.id) returning p.id into target;
 if target is null then raise insufficient_privilege; end if; return jsonb_build_object('ok',true,'membership_status',(select videira_private.membership_label(p.category,p.id) from videira.people p where p.id=target)); end $function$
;

-- Recover only the exact audited baptism migration batch, never all baptized members.
create table videira_private.membership_baptism_recovery_20261129 (
 person_id uuid primary key references videira.people(id), previous_category videira.person_category not null,
 restored_category videira.person_category not null, recovered_at timestamptz not null default now()
);
revoke all on videira_private.membership_baptism_recovery_20261129 from public,anon,authenticated;
do $$ declare affected integer;begin
 insert into videira_private.membership_baptism_recovery_20261129(person_id,previous_category,restored_category)
 select p.id,p.category,'Visitante'::videira.person_category from videira.people p
 where p.category='Membro' and p.baptized='Sim' and exists(select 1 from videira.audit_log a
 where a.entity='people' and a.entity_id=p.id::text and a.action='update' and a.actor_id is null and a.occurred_at='2026-11-29T14:11:33.603257Z')
 and not exists(select 1 from videira.audit_log a where a.entity='people' and a.entity_id=p.id::text and a.occurred_at>'2026-11-29T14:11:33.603257Z')
 and not exists(select 1 from videira.attendance a join videira.meetings m on m.id=a.meeting_id where a.person_id=p.id and a.present and m.deleted_at is null);
 get diagnostics affected=row_count;
 if affected<>21 then raise exception 'O lote mudou: revise os cadastros antes de restaurar (% encontrados)',affected;end if;
 update videira.people p set category=r.restored_category from videira_private.membership_baptism_recovery_20261129 r where p.id=r.person_id;
end $$;
notify pgrst,'reload schema';
commit;
select count(*) as visitantes_restaurados from videira_private.membership_baptism_recovery_20261129;
