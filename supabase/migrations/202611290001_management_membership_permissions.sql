begin;
create or replace function videira_private.management_network(actor uuid,org uuid,church uuid,network uuid)
returns boolean language sql stable security definer set search_path='' as $$
 select exists(select 1 from videira.profiles p left join videira.networks assigned on assigned.id=p.network_id
 join videira.networks n on n.id=network and n.organization_id=org and n.church_id=church
 where p.id=actor and p.organization_id=org and p.active and p.registration_deleted_at is null and case
 when p.role in ('master','supervisor') then true
 when p.role='supervisora_kids' then n.kind='kids'
 when p.role='pastor' then case when exists(select 1 from videira_private.youth_registration_administrators a where a.user_id=p.id)
 then videira_private.youth_registration_network(p.id,n.id,n.church_id) else p.church_id=n.church_id and p.network_id=n.id end
 when p.role in ('obreiro','predio') then p.church_id=n.church_id and (assigned.kind is distinct from 'kids' or p.network_id=n.id)
 else false end);
$$;
revoke all on function videira_private.management_network(uuid,uuid,uuid,uuid) from public,anon,authenticated;
create or replace function videira_private.can_manage_member_cell(target uuid)
returns boolean language sql stable security definer set search_path='' as $$
 select exists(select 1 from videira.cells c where c.id=target and c.active and videira_private.management_network(auth.uid(),c.organization_id,c.church_id,c.network_id));
$$;
revoke all on function videira_private.can_manage_member_cell(uuid) from public,anon;
grant execute on function videira_private.can_manage_member_cell(uuid) to authenticated;
create policy managed_people_read on videira.people for select to authenticated using(videira_private.can_manage_member_cell(cell_id));
create policy managed_people_insert on videira.people for insert to authenticated with check(videira_private.can_manage_member_cell(cell_id));
create policy managed_people_update on videira.people for update to authenticated using(videira_private.can_manage_member_cell(cell_id)) with check(videira_private.can_manage_member_cell(cell_id));
create or replace function videira_private.can_discipleship_cell(target uuid)
returns boolean language sql stable security definer set search_path='' as $$
 select exists(select 1 from videira.cells c join videira.profiles p on p.organization_id=c.organization_id where c.id=target and c.active and p.id=auth.uid() and p.active and p.registration_deleted_at is null and
 (videira_private.management_network(p.id,c.organization_id,c.church_id,c.network_id) or (p.role='discipulador' and c.discipler_id=p.id)));
$$;
revoke all on function videira_private.can_discipleship_cell(uuid) from public,anon,authenticated;
create or replace function videira_private.can_edit_cell_leader(actor uuid,target uuid)
returns boolean language sql stable security definer set search_path='' as $$
 select exists(select 1 from videira.profiles me join videira.profiles p on p.organization_id=me.organization_id left join videira.networks assigned on assigned.id=me.network_id
 where me.id=actor and me.active and me.registration_deleted_at is null and p.id=target and p.registration_deleted_at is null and case
 when me.role='supervisor' then p.role in ('lider','discipulador','pastor','obreiro','predio')
 when me.role in ('pastor','supervisora_kids') then p.role in ('lider','discipulador') and videira_private.management_network(me.id,p.organization_id,p.church_id,p.network_id)
 when me.role in ('obreiro','predio') then p.role='lider' and videira_private.management_network(me.id,p.organization_id,p.church_id,p.network_id)
 when me.role='discipulador' then p.role='lider' and case when assigned.kind='kids' then p.network_id=me.network_id and p.church_id=me.church_id else
 exists(select 1 from videira.cells c where c.active and c.organization_id=me.organization_id and c.discipler_id=me.id and c.leader_id=p.id)
 or exists(select 1 from videira_private.member_leader_access l join videira.people member on member.id=l.member_id join videira.cells c on c.id=member.cell_id where l.profile_id=p.id and member.active and c.active and c.discipler_id=me.id and c.organization_id=me.organization_id)
 or exists(select 1 from videira_private.account_creation_records r join videira.cells c on c.id=r.cell_id where r.profile_id=p.id and r.created_by=me.id and c.active and c.discipler_id=me.id and c.organization_id=me.organization_id and p.church_id=c.church_id and p.network_id=c.network_id) end
 else false end);
$$;
revoke all on function videira_private.can_edit_cell_leader(uuid,uuid) from public,anon,authenticated;

-- Pastors can edit cells in the same scoped management area; workers remain excluded.
create or replace function videira_private.can_edit_pastoral_cell_scope(org uuid,church uuid,network uuid)
returns boolean language sql stable security definer set search_path='' as $$
 select exists(select 1 from videira.profiles p where p.id=auth.uid() and p.active and p.registration_deleted_at is null and p.role in ('master','supervisor','pastor','predio','supervisora_kids') and videira_private.management_network(p.id,org,church,network));
$$;
revoke all on function videira_private.can_edit_pastoral_cell_scope(uuid,uuid,uuid) from public,anon;
grant execute on function videira_private.can_edit_pastoral_cell_scope(uuid,uuid,uuid) to authenticated;
create or replace function videira_private.can_edit_pastoral_cell(target uuid)
returns boolean language sql stable security definer set search_path='' as $$
 select exists(select 1 from videira.cells c where c.id=target and c.active and videira_private.can_edit_pastoral_cell_scope(c.organization_id,c.church_id,c.network_id));
$$;
revoke all on function videira_private.can_edit_pastoral_cell(uuid) from public,anon;
grant execute on function videira_private.can_edit_pastoral_cell(uuid) to authenticated;
create policy scoped_pastoral_cell_update on videira.cells for update to authenticated using(videira_private.can_edit_pastoral_cell(id)) with check(videira_private.can_edit_pastoral_cell_scope(organization_id,church_id,network_id));
do $migration$
declare definition text;
begin
 definition:=pg_get_functiondef('public.videira_portal(text,jsonb)'::regprocedure);
 if strpos(definition,'videira_private.can_edit_youth_cell(nullif')=0 then raise exception 'Revise a autorização pastoral das células';end if;
 execute replace(definition,'videira_private.can_edit_youth_cell(nullif','videira_private.can_edit_pastoral_cell(nullif');
 definition:=pg_get_functiondef('videira_private.can_create_account(uuid,text,uuid,uuid,uuid)'::regprocedure);
 if strpos(definition,'return church=me.church_id;')=0 then raise exception 'Revise o escopo dos obreiros';end if;
 execute replace(definition,'return church=me.church_id;','return videira_private.management_network(me.id,me.organization_id,church,network);');
end $migration$;
create table if not exists videira_private.tithe_administrators(user_id uuid primary key references videira.profiles(id) on delete cascade);
alter table videira_private.tithe_administrators enable row level security;
revoke all on videira_private.tithe_administrators from public,anon,authenticated;
insert into videira_private.tithe_administrators select id from videira.profiles where username='prvitormendes' and active and registration_deleted_at is null on conflict do nothing;
create or replace function videira_private.can_edit_tithe(actor uuid)
returns boolean language sql stable security definer set search_path='' as $$
 select exists(select 1 from videira.profiles p where p.id=actor and p.active and p.registration_deleted_at is null and (p.role in ('master','supervisor') or exists(select 1 from videira_private.tithe_administrators a where a.user_id=p.id)));
$$;
revoke all on function videira_private.can_edit_tithe(uuid) from public,anon,authenticated;
create or replace function videira_private.protect_tithe_field()
returns trigger language plpgsql security definer set search_path='' as $$
begin
 if (tg_op='INSERT' and new.is_tither is not null) or (tg_op='UPDATE' and new.is_tither is distinct from old.is_tither) then
  if not videira_private.can_edit_tithe(auth.uid()) then raise exception 'Somente Master, Pastor Supervisor e Pr Vitor podem alterar Dizimista' using errcode='42501';end if;
 end if;
 return new;
end $$;
revoke all on function videira_private.protect_tithe_field() from public,anon,authenticated;
create trigger protect_tithe_field before insert or update on videira.people for each row execute function videira_private.protect_tithe_field();
-- Keep the boolean signature for existing callers, but every installed caller now passes baptism.
create or replace function videira_private.membership_label(category videira.person_category,encounter boolean)
returns text language sql immutable set search_path='' as $$
 select case when encounter then 'Membro da igreja' when category='Membro' then 'Membro da célula' else 'Visitante' end;
$$;
create or replace function videira_private.enforce_church_membership()
returns trigger language plpgsql set search_path='' as $$
begin if new.baptized='Sim' then new.category:='Membro';end if;return new;end $$;
drop trigger enforce_church_membership on videira.people;
create trigger enforce_church_membership before insert or update of category,baptized on videira.people for each row execute function videira_private.enforce_church_membership();
do $migration$
declare f record; definition text; changed text;
begin
 for f in select p.oid from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname in ('public','videira_private') and p.prokind='f' loop
  definition:=pg_get_functiondef(f.oid);
  changed:=regexp_replace(definition,'membership_label\(p\.category,[[:space:]]*p\.encounter_with_god\)','membership_label(p.category,p.baptized=''Sim'')','g');
  if changed<>definition then execute changed;end if;
 end loop;
 definition:=pg_get_functiondef('public.videira_discipleship_person_field(uuid,text,text)'::regprocedure);
 if strpos(definition,'p_field=''encounter_with_god'' and p_value=''Sim''')=0 then raise exception 'Revise a promoção no acompanhamento';end if;
 definition:=replace(definition,'p_field=''encounter_with_god'' and p_value=''Sim''','p_field=''baptized'' and p_value=''Sim''');
 definition:=replace(definition,'if p_field is null or p_value is null','if p_field=''is_tither'' and not videira_private.can_edit_tithe(me.id) then raise insufficient_privilege;end if; if p_field is null or p_value is null');
 execute definition;
end $migration$;
-- Existing baptism records are honored, without erasing encounter or attendance history.
update videira.people set category='Membro' where baptized='Sim' and category='Visitante';
CREATE OR REPLACE FUNCTION public.videira_discipleship_scope()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare me videira.profiles;
begin
 select * into me from videira.profiles where id=auth.uid() and active;
 if not found or me.role not in ('master','discipulador','pastor','predio','obreiro','supervisor','supervisora_kids') then
 raise insufficient_privilege;
 end if;
 return (
 with scoped_cells as materialized (
 select c.id,c.name,c.organization_id,c.church_id,c.network_id,c.discipler_id,c.leader_id,c.is_paused
 from videira.cells c where videira_private.can_discipleship_cell(c.id)
 )
 select jsonb_build_object(
 'editable',true,'tither_editable',videira_private.can_edit_tithe(me.id),
 'cells',(select coalesce(jsonb_agg(to_jsonb(c) order by c.name,c.id),'[]'::jsonb) from scoped_cells c),
 'networks',(select coalesce(jsonb_agg(to_jsonb(n) order by n.name,n.id),'[]'::jsonb) from videira.networks n
 where n.organization_id=me.organization_id and (
     videira_private.management_network(me.id,n.organization_id,n.church_id,n.id)
     or exists(select 1 from scoped_cells c where c.network_id=n.id)
 )),
 'cell_leadership',(select coalesce(jsonb_agg(jsonb_build_object('id',p.id,'display_name',p.display_name,'username',p.username,'card_name',p.card_name) order by p.display_name,p.id),'[]'::jsonb)
 from videira.profiles p where p.organization_id=me.organization_id and exists(select 1 from scoped_cells c where p.id in (c.leader_id,c.discipler_id))),
 'meetings',(select coalesce(jsonb_agg(jsonb_build_object('meeting_date',d.meeting_date) order by d.meeting_date),'[]'::jsonb)
 from (select distinct m.meeting_date from videira.meetings m join scoped_cells c on c.id=m.cell_id where m.deleted_at is null) d)
 )
 );
end $function$
;
create or replace function public.videira_leader_edit_scope()
returns jsonb language sql stable security definer set search_path='' as $$
 select jsonb_build_object('editable_cell_ids',(select coalesce(jsonb_agg(c.id),'[]') from videira.cells c where videira_private.can_edit_pastoral_cell(c.id)),'tither_editable',videira_private.can_edit_tithe(auth.uid()),'editable_leader_ids',coalesce(jsonb_agg(p.id),'[]'),
 'profiles',coalesce(jsonb_agg(jsonb_build_object('id',p.id,'username',p.username,'card_name',p.card_name,'display_name',p.display_name,'role',p.role,'church_id',p.church_id,'network_id',p.network_id,'active',p.active)),'[]'))
 from videira.profiles p where videira_private.can_edit_cell_leader(auth.uid(),p.id);
$$;
notify pgrst,'reload schema';
commit;
