begin;
-- Administrative membership buckets retain existing per-network RLS and foreign keys.
create unique index if not exists one_unassigned_bucket_per_network on videira.cells(network_id) where address_details @> '{"unassigned":true}';
insert into videira.cells(organization_id,church_id,network_id,name,is_paused,address_details)
select n.organization_id,n.church_id,n.id,'Sem Célula',true,'{"unassigned":true}'::jsonb from videira.networks n
where not exists(select 1 from videira.cells c where c.network_id=n.id and c.address_details @> '{"unassigned":true}');
create or replace function videira_private.create_unassigned_bucket() returns trigger language plpgsql security definer set search_path='' as $$begin
insert into videira.cells(organization_id,church_id,network_id,name,is_paused,address_details) values(new.organization_id,new.church_id,new.id,'Sem Célula',true,'{"unassigned":true}');return new;end $$;
revoke all on function videira_private.create_unassigned_bucket() from public,anon,authenticated;
create trigger create_unassigned_bucket after insert on videira.networks for each row execute function videira_private.create_unassigned_bucket();
create or replace function videira_private.protect_unassigned_bucket() returns trigger language plpgsql set search_path='' as $$begin
if old.address_details @> '{"unassigned":true}' then raise exception 'Sem Célula é um vínculo administrativo e não pode ser alterado como célula.';end if;if tg_op='DELETE' then return old;end if;return new;end $$;
create trigger protect_unassigned_bucket before update or delete on videira.cells for each row execute function videira_private.protect_unassigned_bucket();
create or replace function videira_private.no_unassigned_meeting() returns trigger language plpgsql set search_path='' as $$begin
if exists(select 1 from videira.cells where id=new.cell_id and address_details @> '{"unassigned":true}') then raise exception 'Sem Célula não possui chamada de célula.';end if;return new;end $$;
create trigger no_unassigned_meeting before insert or update on videira.meetings for each row execute function videira_private.no_unassigned_meeting();
CREATE OR REPLACE FUNCTION public.videira_public_cells()
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
 select jsonb_build_object(
 'cells',coalesce((select jsonb_agg(t order by t.name) from (
 select c.id,c.name,c.church_id,c.network_id,c.meeting_schedule,c.is_paused,
 coalesce(nullif(concat_ws(', ',nullif(c.address_details->>'street',''),nullif(c.address_details->>'house_number',''),nullif(c.address_details->>'neighborhood',''),nullif(c.address_details->>'city',''),nullif(c.address_details->>'state',''),nullif(c.address_details->>'postal_code','')),''),c.private_address,'') as address,
 c.latitude,c.longitude,p.id as leader_id,coalesce(p.card_name,p.display_name) as leader_name
 from videira.cells c join videira.site_directory_settings s on s.organization_id=c.organization_id and s.slug='vinhal'
 left join videira.profiles p on p.id=c.leader_id and p.organization_id=c.organization_id and p.active
 where not coalesce((c.address_details->>'unassigned')::boolean,false) and c.active)t),'[]'::jsonb),
 'churches',coalesce((select jsonb_agg(t order by t.name) from (select ch.id,ch.name,ch.municipality from videira.churches ch join videira.site_directory_settings s on s.organization_id=ch.organization_id where s.slug='vinhal')t),'[]'::jsonb),
 'networks',coalesce((select jsonb_agg(t order by t.name) from (select n.id,n.church_id,n.name,n.kind from videira.networks n join videira.site_directory_settings s on s.organization_id=n.organization_id where s.slug='vinhal')t),'[]'::jsonb)
 );
$function$
;
commit;
select 'Sem Célula ativado por igreja e rede, fora do mapa.' as resultado;
