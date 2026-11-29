begin;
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
 elsif tg_table_name='cell_trainee' then
  target:=(snapshot->>'cell_id')::uuid;entity:='cells';
  select c.organization_id,c.church_id,c.name into org,church,target_name from videira.cells c where c.id=target;
 elsif tg_table_name in ('profile_details','leadership_photos') then
  target:=(snapshot->>'user_id')::uuid;entity:='profiles';
  select p.organization_id,p.church_id,p.display_name into org,church,target_name from videira.profiles p where p.id=target;
 else
  target:=coalesce(snapshot->>'person_id',snapshot->>'member_id')::uuid;entity:='people';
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
 when 'member_leader_access' then array['profile_id']
 when 'cell_trainee' then array['person_id']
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
 case when tg_table_name in ('member_leader_access','cell_trainee') then case when tg_op='DELETE' then 'unlink' else 'link' end
 when tg_table_name='person_courses' then case when tg_op='DELETE' then 'course_unmark' else 'course_mark' end
 when tg_op='DELETE' then 'delete' when tg_op='INSERT' then case when tg_table_name in ('profile_details','person_photos','leadership_photos') then 'update' else 'insert' end
 when nullif(raw_old->>'registration_deleted_at','') is null and nullif(raw_new->>'registration_deleted_at','') is not null then 'archive'
 when nullif(raw_old->>'registration_deleted_at','') is not null and nullif(raw_new->>'registration_deleted_at','') is null then 'restore' else 'update' end,
 changed,before_value,after_value);
 return null;
end $$;
create trigger capture_registration_change after insert or update or delete on videira_private.member_leader_access for each row execute function videira_private.capture_registration_change();
create trigger capture_registration_change after insert or update or delete on videira_private.cell_trainee for each row execute function videira_private.capture_registration_change();
commit;
