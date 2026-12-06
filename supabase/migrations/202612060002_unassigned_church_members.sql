begin;
do $$declare d text:=pg_get_functiondef('videira_private.membership_label(videira.person_category,uuid)'::regprocedure);needle text:='select case when category<>''Membro'' then ''Visitante''';begin
if strpos(d,needle)=0 then raise exception 'Regra de classificação mudou: revisar antes de aplicar';end if;
d:=replace(d,needle,'select case when exists(select 1 from videira.people p join videira.cells c on c.id=p.cell_id where p.id=person and c.address_details @> ''{"unassigned":true}'') then ''Membro da igreja'' when category<>''Membro'' then ''Visitante''');execute d;end $$;
create or replace function videira_private.unassigned_member_category() returns trigger language plpgsql set search_path='' as $$begin
if exists(select 1 from videira.cells c where c.id=new.cell_id and c.address_details @> '{"unassigned":true}') then new.category:='Membro';end if;return new;end $$;
revoke all on function videira_private.unassigned_member_category() from public,anon,authenticated;
create trigger unassigned_member_category before insert or update on videira.people for each row execute function videira_private.unassigned_member_category();
update videira.people p set category='Membro' from videira.cells c where c.id=p.cell_id and c.address_details @> '{"unassigned":true}' and p.category<>'Membro';
do $$begin if exists(select 1 from videira.people p join videira.cells c on c.id=p.cell_id where c.address_details @> '{"unassigned":true}' and videira_private.membership_label(p.category,p.id)<>'Membro da igreja') then raise exception 'Classificação não confirmada';end if;end $$;
commit;
select 'Sem Célula: classificação Membro da igreja ativada.' as resultado;
