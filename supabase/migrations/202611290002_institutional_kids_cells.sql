begin;
alter table videira.cells add column is_institutional boolean not null default false;
alter table videira.cells add constraint institutional_not_paused check(not is_institutional or not is_paused);
alter table videira.meetings add column institutional_attendance integer check(institutional_attendance>=0);
create or replace function videira_private.validate_institutional_cell()
returns trigger language plpgsql security definer set search_path='' as $$
begin
 if new.is_institutional and not exists(select 1 from videira.networks where id=new.network_id and organization_id=new.organization_id and kind='kids') then raise exception 'O modelo Institucional está disponível somente na Rede Kids';end if;
 if tg_op='UPDATE' and new.is_institutional is distinct from old.is_institutional and
 (exists(select 1 from videira.people where cell_id=old.id) or exists(select 1 from videira.meetings where cell_id=old.id)) then
 raise exception 'Esta célula já tem membros ou chamadas. Cadastre uma nova célula para usar outro modelo e preservar o histórico';end if;
 return new;
end $$;
revoke all on function videira_private.validate_institutional_cell() from public,anon,authenticated;
create trigger validate_institutional_cell before insert or update on videira.cells for each row execute function videira_private.validate_institutional_cell();
create or replace function videira_private.prevent_institutional_members()
returns trigger language plpgsql security definer set search_path='' as $$
declare institutional boolean;
begin
 select is_institutional into institutional from videira.cells where id=new.cell_id for share;
 if institutional then raise exception 'Células institucionais registram apenas a quantidade de crianças presentes, sem cadastro individual';end if;
 return new;
end $$;
revoke all on function videira_private.prevent_institutional_members() from public,anon,authenticated;
create trigger prevent_institutional_members before insert or update of cell_id,active on videira.people for each row execute function videira_private.prevent_institutional_members();
create or replace function videira_private.validate_institutional_meeting()
returns trigger language plpgsql security definer set search_path='' as $$
declare institutional boolean;
begin
 select is_institutional into institutional from videira.cells where id=new.cell_id;
 if institutional is distinct from (new.institutional_attendance is not null) then raise exception 'Use o modelo de chamada correspondente à célula';end if;
 if tg_op='UPDATE' and new.institutional_attendance is distinct from old.institutional_attendance then raise exception 'Para corrigir uma chamada, exclua o registro e refaça a chamada';end if;
 return new;
end $$;
revoke all on function videira_private.validate_institutional_meeting() from public,anon,authenticated;
create trigger validate_institutional_meeting before insert or update on videira.meetings for each row execute function videira_private.validate_institutional_meeting();
CREATE OR REPLACE FUNCTION videira.record_meeting(p_cell_id uuid, p_date date, p_attendance jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare c videira.cells; meeting_uuid uuid; payload_size integer; expected_size integer; converted integer;
begin
 if auth.uid() is null or not videira_private.can_cell(p_cell_id) then raise exception 'Acesso negado' using errcode='42501'; end if;
 if exists(select 1 from videira.profiles where id=auth.uid() and role in ('master','supervisor','predio')) and not exists(select 1 from videira.cells where id=p_cell_id and leader_id=auth.uid()) then raise exception 'Para registrar a chamada, vincule esta conta como líder da célula' using errcode='42501';end if;
 select * into c from videira.cells where id=p_cell_id and active for update;
 if not found then raise exception 'Célula indisponível'; end if;
 if c.leader_id is distinct from auth.uid() then raise exception 'Somente o líder vinculado à célula pode registrar a chamada' using errcode='42501';end if;
 if p_date is null or p_date>(now() at time zone 'America/Maceio')::date then raise exception 'Data do encontro inválida'; end if;
 if exists(select 1 from videira.meetings where cell_id=p_cell_id and deleted_at is null and meeting_date>=p_date) then raise exception 'Registre os encontros em ordem, sem repetir a data'; end if;
 if c.is_institutional then
  if p_attendance is null or jsonb_typeof(p_attendance)<>'object'
   or jsonb_typeof(p_attendance->'headcount') is distinct from 'number'
   or (p_attendance->>'headcount') !~ '^(0|[1-9][0-9]{0,9})$' then raise exception 'Informe um número inteiro de crianças presentes, igual ou maior que zero';end if;
  if (p_attendance->>'headcount')::numeric>2147483647 then raise exception 'Quantidade de crianças inválida';end if;
  insert into videira.meetings(organization_id,cell_id,meeting_date,recorded_by,institutional_attendance)
  values(c.organization_id,c.id,p_date,auth.uid(),(p_attendance->>'headcount')::integer) returning id into meeting_uuid;
  return jsonb_build_object('meeting_id',meeting_uuid,'converted',0,'present',(p_attendance->>'headcount')::integer,'institutional',true);
 end if;
 if p_attendance is null or jsonb_typeof(p_attendance)<>'array' then raise exception 'Lista de presença inválida'; end if;
 payload_size=jsonb_array_length(p_attendance);
 if payload_size=0 or payload_size>5000 then raise exception 'Informe os participantes do encontro'; end if;
 if exists(select 1 from jsonb_array_elements(p_attendance) x where jsonb_typeof(x)<>'object' or jsonb_typeof(x->'person_id') is distinct from 'string' or jsonb_typeof(x->'present') is distinct from 'boolean') then raise exception 'Cada participante deve ter identificador e presença válida'; end if;
 if payload_size<>(select count(distinct x.person_id) from jsonb_to_recordset(p_attendance) as x(person_id uuid,present boolean)) then raise exception 'Participante repetido'; end if;
 perform 1 from videira.people where cell_id=p_cell_id and active for update;
 select count(*) into expected_size from videira.people where cell_id=p_cell_id and active;
 if expected_size<>payload_size or exists(select 1 from jsonb_to_recordset(p_attendance) as x(person_id uuid,present boolean) left join videira.people p on p.id=x.person_id and p.cell_id=p_cell_id and p.active where p.id is null) then raise exception 'A lista de pessoas mudou. Atualize a tela e tente novamente'; end if;
 insert into videira.meetings(organization_id,cell_id,meeting_date,recorded_by)
 values(c.organization_id,c.id,p_date,auth.uid()) returning id into meeting_uuid;
 insert into videira.attendance(meeting_id,cell_id,person_id,present)
 select meeting_uuid,c.id,x.person_id,x.present from jsonb_to_recordset(p_attendance) as x(person_id uuid,present boolean);
 converted := 0;
 return jsonb_build_object('meeting_id',meeting_uuid,'converted',converted,'present',(select count(*) from jsonb_to_recordset(p_attendance) as x(person_id uuid,present boolean) where x.present));
end $function$
;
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
 select p.*,videira_private.membership_label(p.category,p.baptized='Sim') as membership_status,p.id in (select videira_private.regular_leadership_members()) as leadership_member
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
do $migration$
declare definition text;
begin
 definition:=pg_get_functiondef('public.videira_discipleship_scope()'::regprocedure);
 if strpos(definition,'c.is_paused')=0 then raise exception 'Revise a metadata de células';end if;
 execute replace(definition,'c.is_paused','c.is_paused,c.is_institutional');
end $migration$;
notify pgrst,'reload schema';
commit;
