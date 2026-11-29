begin;
create or replace function videira_private.registration_phone_key(value text)
returns text language sql immutable strict set search_path='' as $$
 select nullif(case when length(digits) in (12,13) and left(digits,2)='55' then substr(digits,3) else digits end,'') from (select regexp_replace(value,'[^0-9]','','g') digits) t;
$$;
revoke all on function videira_private.registration_phone_key(text) from public,anon;
grant execute on function videira_private.registration_phone_key(text) to authenticated;
create or replace function videira_private.assert_registration_identity(p_org uuid,p_phone text,p_birth date,p_person uuid default null,p_profile uuid default null)
returns void language plpgsql volatile security definer set search_path='' as $$
declare phone_key text:=videira_private.registration_phone_key(p_phone);
begin
 if phone_key is null or p_birth is null then return;end if;
 perform pg_advisory_xact_lock(hashtextextended(p_org::text||':'||phone_key||':'||p_birth::text,0));
 if exists(select 1 from videira.people p where p.organization_id=p_org and p.active and p.id is distinct from p_person and p.birth_date=p_birth and videira_private.registration_phone_key(p.phone)=phone_key)
 or exists(select 1 from videira.profiles p join videira_private.profile_details d on d.user_id=p.id where p.organization_id=p_org and p.active and p.registration_deleted_at is null and p.id is distinct from p_profile and d.birth_date=p_birth and videira_private.registration_phone_key(d.phone)=phone_key) then
 raise exception 'Dados já cadastrados: telefone e data de nascimento pertencem a outro cadastro. Confira o registro existente.';
 end if;
end $$;
revoke all on function videira_private.assert_registration_identity(uuid,text,date,uuid,uuid) from public,anon,authenticated;
create or replace function videira_private.check_registration_identity()
returns trigger language plpgsql volatile security definer set search_path='' as $$
declare person videira.people; account videira.profiles; details videira_private.profile_details; linked_person uuid; linked_profile uuid;
begin
 if tg_table_name='people' then
  if tg_op='UPDATE' and new.active is not distinct from old.active and new.organization_id=old.organization_id and new.birth_date is not distinct from old.birth_date and videira_private.registration_phone_key(new.phone) is not distinct from videira_private.registration_phone_key(old.phone) then return null;end if;
  select * into person from videira.people where id=new.id and active;
  if not found then return null;end if;
  select profile_id into linked_profile from videira_private.member_leader_access where member_id=person.id;
  perform videira_private.assert_registration_identity(person.organization_id,person.phone,person.birth_date,person.id,linked_profile);
 else
  if tg_table_name='profile_details' then
   if tg_op='UPDATE' and new.birth_date is not distinct from old.birth_date and videira_private.registration_phone_key(new.phone) is not distinct from videira_private.registration_phone_key(old.phone) then return null;end if;
   select * into account from videira.profiles where id=new.user_id and active and registration_deleted_at is null;
  else
   if tg_op='UPDATE' and new.active is not distinct from old.active and new.registration_deleted_at is not distinct from old.registration_deleted_at and new.organization_id=old.organization_id then return null;end if;
   select * into account from videira.profiles where id=new.id and active and registration_deleted_at is null;
  end if;
  if account.id is null then return null;end if;
  select * into details from videira_private.profile_details where user_id=account.id;
  select member_id into linked_person from videira_private.member_leader_access where profile_id=account.id limit 1;
  perform videira_private.assert_registration_identity(account.organization_id,details.phone,details.birth_date,linked_person,account.id);
 end if;
 return null;
end $$;
revoke all on function videira_private.check_registration_identity() from public,anon,authenticated;
-- Deferred checks preserve atomic creation of a leader and its explicitly linked member.
create constraint trigger check_registration_identity after insert or update on videira.people deferrable initially deferred for each row execute function videira_private.check_registration_identity();
create constraint trigger check_registration_identity after insert or update on videira_private.profile_details deferrable initially deferred for each row execute function videira_private.check_registration_identity();
create constraint trigger check_registration_identity after insert or update on videira.profiles deferrable initially deferred for each row execute function videira_private.check_registration_identity();
create index registration_identity_people on videira.people(organization_id,birth_date,videira_private.registration_phone_key(phone)) where active;
create index registration_identity_profiles on videira_private.profile_details(birth_date,videira_private.registration_phone_key(phone));
CREATE OR REPLACE FUNCTION public.videira_account_provision(p_actor uuid, p_auth_user uuid, p_data jsonb, p_check_only boolean DEFAULT false)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare actor videira.profiles; target_role videira.leadership_role; target_church uuid; target_network uuid; target_username text; target_name text; birthday date; member videira.people;
begin
 select * into actor from videira.profiles where id=p_actor and active and registration_deleted_at is null and role in ('master','supervisor','pastor','predio','obreiro','discipulador') for share;
 if actor.id is null then raise exception 'Somente o Master pode cadastrar acessos' using errcode='42501';end if;
 if coalesce(p_data->>'role','') not in ('master','supervisor','lider','discipulador','pastor','obreiro','predio','supervisora_kids') then raise exception 'Função não permitida' using errcode='42501';end if;
 perform videira_private.assert_account_creation(p_actor,p_data);
target_role:=(p_data->>'role')::videira.leadership_role;
 target_username:=lower(trim(p_data->>'username'));target_name:=trim(p_data->>'display_name');
 if target_username is null or target_username !~ '^[a-z0-9][a-z0-9._-]{2,49}$' then raise exception 'Usuário: use de 3 a 50 letras minúsculas, números, ponto, hífen ou sublinhado';end if;
 if target_name is null or length(target_name) not between 1 and 180 then raise exception 'Informe um nome com até 180 caracteres';end if;
 target_church:=nullif(p_data->>'church_id','')::uuid;target_network:=nullif(p_data->>'network_id','')::uuid;
 if target_role='predio' then target_network:=null;end if;
 if target_role in ('master','supervisor') then
 -- Organization-wide roles ignore client-supplied church/network scopes.
 target_church:=null;target_network:=null;
 else
 if not exists(select 1 from videira.churches where id=target_church and organization_id=actor.organization_id) then raise exception 'Selecione uma igreja da sua organização';end if;
 if target_role in ('lider','discipulador','pastor') and target_network is null then raise exception 'Selecione a rede desta função';end if;
 if target_network is not null and not exists(select 1 from videira.networks where id=target_network and church_id=target_church and organization_id=actor.organization_id) then raise exception 'A rede precisa pertencer à igreja selecionada';end if;
 end if;
 if exists(select 1 from videira.profiles where username=target_username) then raise exception 'Nome de usuário já cadastrado' using errcode='23505';end if;
 birthday:=videira_private.parse_birth_date(p_data->>'birth_date');
 
 if p_data->>'member_id' is not null then
 
 select * into member from videira.people
 where id=(p_data->>'member_id')::uuid and organization_id=actor.organization_id
 and active and category='Membro' for update;
 if member.id is null then raise exception 'Selecione um membro ativo da sua organização'; end if;
 if exists(select 1 from videira_private.member_leader_access where member_id=member.id) then
 raise exception 'Este membro já tem um acesso de líder vinculado';
 end if;
 target_name:=member.full_name;
 birthday:=member.birth_date;
 end if;
 perform videira_private.assert_registration_identity(actor.organization_id,case when member.id is not null then member.phone else p_data->>'phone' end,birthday,member.id,null);
 if target_role='supervisora_kids' and not exists(select 1 from videira.networks where id=target_network and kind='kids') then raise exception 'Selecione uma Rede Kids para a Pastora Supervisora'; end if; if p_check_only then return jsonb_build_object('ok',true,'member_id',member.id);end if;
 if p_auth_user is null or not exists(select 1 from auth.users where id=p_auth_user) then raise exception 'Conta de autenticação indisponível';end if;
 -- Supply the verified actor for the existing audit trigger, transaction-locally.
 perform set_config('request.jwt.claim.sub',p_actor::text,true);
 insert into videira.profiles(id,organization_id,username,display_name,role,church_id,network_id)
 values(p_auth_user,actor.organization_id,target_username,target_name,target_role,target_church,target_network);
 
 if member.id is not null then
 insert into videira_private.member_leader_access(member_id,profile_id) values(member.id,p_auth_user);
 end if;
 if birthday is not null or member.phone is not null or nullif(btrim(p_data->>'phone'),'') is not null then
 insert into videira_private.profile_details(user_id,birth_date,contact_email,phone)
 select id,birthday,case when email like '%@accounts.videira.invalid' then '' else coalesce(email,'') end,coalesce(member.phone,p_data->>'phone','')
 from auth.users where id=p_auth_user
 on conflict(user_id) do update set birth_date=excluded.birth_date;
 end if;
 
 if actor.role<>'master' then
 insert into videira_private.profile_details(user_id,phone,contact_email)
 select id,coalesce(p_data->>'phone',''),case when email like '%@accounts.videira.invalid' then '' else coalesce(email,'') end from auth.users where id=p_auth_user
 on conflict(user_id) do update set phone=excluded.phone;
 update videira.profiles set card_name=nullif(btrim(p_data->>'card_name'),'') where id=p_auth_user;
 if nullif(p_data->>'leadership_photo','') is not null then insert into videira_private.leadership_photos(user_id,photo) values(p_auth_user,p_data->>'leadership_photo'); end if;
 end if;
 
 insert into videira_private.account_creation_records(profile_id,created_by,cell_id)
 values(p_auth_user,p_actor,case when actor.role='discipulador' then nullif(p_data->>'creation_cell_id','')::uuid else null end);
 return jsonb_build_object('id',p_auth_user,'username',target_username,'role',target_role);


end $function$
;
notify pgrst,'reload schema';
commit;
select 'Conferência de telefone e nascimento ativada para membros e liderança.' as resultado;
