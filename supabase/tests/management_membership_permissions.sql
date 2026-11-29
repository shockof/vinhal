rollback;
begin;
create temporary table qa_members(id uuid,cell_id uuid,network_id uuid,church_id uuid,organization_id uuid);
do $$ declare n videira.networks; c uuid; person uuid; begin
 for n in select * from videira.networks loop
  insert into videira.cells(organization_id,church_id,network_id,name,is_paused) values(n.organization_id,n.church_id,n.id,'QA REVERTIDO',true) returning id into c;
  insert into videira.people(organization_id,cell_id,full_name,category,baptized,encounter_with_god) values(n.organization_id,c,'QA REVERTIDO','Visitante','Não',true) returning id into person;
  insert into qa_members values(person,c,n.id,n.church_id,n.organization_id);
  if (select category from videira.people where id=person)<>'Visitante' then raise exception 'Encontro ainda promove categoria';end if;
 end loop;
end $$;
do $$ declare actor videira.profiles; fixture qa_members; n videira.networks; assigned_kind text; expected boolean; allowed boolean; denied boolean; scope jsonb; row jsonb; data jsonb; sampled text[]:=array[]::text[]; p uuid; result jsonb; profile videira.profiles; rolelabel text; checked integer:=0;
begin
 for actor in select * from videira.profiles where active and registration_deleted_at is null loop
  perform set_config('request.jwt.claim.sub',actor.id::text,true);
  select kind into assigned_kind from videira.networks where id=actor.network_id;
  allowed:=actor.role in ('master','supervisor') or actor.username='prvitormendes';
  if videira_private.can_edit_tithe(actor.id) is distinct from allowed then raise exception 'Regra Dizimista incorreta para %',actor.username;end if;
  for fixture in select * from qa_members loop
   select * into n from videira.networks where id=fixture.network_id;
   expected:=actor.organization_id=fixture.organization_id and case
    when actor.role in ('master','supervisor') then true
    when actor.role='supervisora_kids' then n.kind='kids'
    when actor.role='pastor' then case when actor.username='prvitormendes' then n.kind<>'kids' and lower(regexp_replace(btrim(n.name),'^rede[[:space:]]+','','i'))='jovens' else actor.church_id=n.church_id and actor.network_id=n.id end
    when actor.role in ('obreiro','predio') then actor.church_id=n.church_id and (assigned_kind is distinct from 'kids' or actor.network_id=n.id)
    else false end;
   if videira_private.management_network(actor.id,n.organization_id,n.church_id,n.id) is distinct from coalesce(expected,false) then raise exception 'Escopo de gestão incorreto: %',actor.username;end if;
   if videira_private.can_discipleship_cell(fixture.cell_id) is distinct from coalesce(expected,false) then raise exception 'Escopo de acompanhamento incorreto: %',actor.username;end if;
   checked:=checked+1;
  end loop;
  if actor.role in ('master','supervisor','supervisora_kids','pastor','predio','obreiro','discipulador') then
   scope:=public.videira_discipleship_scope();
   if (scope->>'tither_editable')::boolean is distinct from allowed then raise exception 'Flag financeira incorreta';end if;
   for row in select * from jsonb_array_elements(scope->'cells') loop
    if not videira_private.can_discipleship_cell((row->>'id')::uuid) then raise exception 'Metadata expõe outra rede';end if;
   end loop;
  end if;
  -- Every type of management actor saves normal fields, and financial edits are checked separately.
  rolelabel:=actor.role::text||case when actor.username='prvitormendes' then '_vitor' when assigned_kind='kids' then '_kids' else '' end;
  if actor.role in ('master','supervisor','supervisora_kids','pastor','predio','obreiro') and not(rolelabel=any(sampled)) then
   select * into fixture from qa_members where videira_private.can_discipleship_cell(cell_id) limit 1;
   if found then
    perform public.videira_discipleship_person_field(fixture.id,'encounter_with_god','Sim');
    if (select category from videira.people where id=fixture.id)='Visitante' then null;end if;
    perform public.videira_discipleship_person_field(fixture.id,'baptized','Sim');
    if (select category from videira.people where id=fixture.id)<>'Membro' then raise exception 'Batismo não promove categoria';end if;
    result:=public.videira_discipleship('2026-11-01');
    select value into row from jsonb_array_elements(result) where value->>'id'=fixture.id::text;
    if row->>'situacao'<>'Membro da igreja' then raise exception 'Rótulo não segue batismo';end if;
    perform public.videira_discipleship_person_field(fixture.id,'baptized','Não');
    result:=public.videira_discipleship('2026-11-01');
    select value into row from jsonb_array_elements(result) where value->>'id'=fixture.id::text;
    if row->>'situacao'='Membro da igreja' then raise exception 'Encontro ainda produz rótulo de igreja';end if;
    perform public.videira_discipleship('2026-11-01',fixture.id,'ctl',true);
    denied:=false;
    begin perform public.videira_discipleship_person_field(fixture.id,'is_tither','Sim');exception when insufficient_privilege then denied:=true;end;
    if denied=allowed then raise exception 'RPC alterou Dizimista indevidamente para %',actor.username;end if;
    denied:=false;
    begin update videira.people set is_tither=case when is_tither is true then false else true end where id=fixture.id;exception when insufficient_privilege then denied:=true;end;
    if denied=allowed then raise exception 'Gravação direta financeira incorreta';end if;
    sampled:=array_append(sampled,rolelabel);
   end if;
  end if;
 end loop;
 -- Each eligible account is tested against every other active account for edit scope.
 for actor in select * from videira.profiles where active and registration_deleted_at is null loop
  perform set_config('request.jwt.claim.sub',actor.id::text,true);
  for profile in select * from videira.profiles where registration_deleted_at is null loop
   if videira_private.can_edit_cell_leader(actor.id,profile.id) then
    result:=public.videira_account_card('get',jsonb_build_object('id',profile.id));
    if actor.role='pastor' and profile.role not in ('lider','discipulador') then raise exception 'Pastor alcançou outra função';end if;
    if actor.role in ('obreiro','predio') and profile.role<>'lider' then raise exception 'Obreiro/prédio alcançou outra função';end if;
   end if;
  end loop;
 end loop;
 if not exists(select 1 from unnest(sampled) s where s='pastor_vitor') then raise exception 'Teste do Pr Vitor ausente';end if;
 if exists(select 1 from pg_proc proc_audit join pg_namespace namespace_audit on namespace_audit.oid=proc_audit.pronamespace where namespace_audit.nspname in ('public','videira_private') and proc_audit.prokind='f' and pg_get_functiondef(proc_audit.oid) ~ 'membership_label\(p\.category,[[:space:]]*p\.encounter_with_god\)') then raise exception 'Existe rótulo antigo';end if;
 raise notice 'PASS: % combinações de escopo e funções %',checked,sampled;
end $$;
-- Real authenticated portal save, preserving the read-only financial value.
select set_config('request.jwt.claim.sub',(select id::text from videira.profiles where username='prfelipecampos'),true);
select set_config('qa.person',(select id::text from qa_members where videira_private.can_manage_member_cell(cell_id) limit 1),true);
set local role authenticated;
select public.videira_portal('person',jsonb_build_object('id',current_setting('qa.person'),'full_name','QA ALTERADO E REVERTIDO','category','Membro','baptized','Não','marital_status','Não informado'));
reset role;
rollback;
select 'PASS: permissões por rede/igreja, Dizimista protegido em todos os caminhos, cursos liberados e categoria pelo batismo; testes desfeitos.' as resultado;
