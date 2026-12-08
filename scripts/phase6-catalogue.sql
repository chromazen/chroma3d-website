-- Owner-approved testing catalogue update. Run only after a verified backup.
-- Does not delete Adiyogi's records/files or change existing prices/approvals.
begin;
do $$
declare category uuid; item record; product uuid; label text;
begin
 select id into strict category from public.categories where name='Sculpture';
 if exists(select 1 from public.products where slug in ('lakshmi-narasimha','venkateshwara')) then
  raise exception 'A new product already exists; review instead of overwriting';
 end if;
 if not exists(select 1 from public.products where slug='adiyogi') then
  raise exception 'Expected Adiyogi record missing';
 end if;
 insert into private.commercial_audit(area,record_id,before_data,after_data,reason)
 select 'catalogue',id::text,jsonb_build_object('status',status),jsonb_build_object('status','draft'),
 'Owner-approved Phase 6: remove Adiyogi from the store; preserve purchase history and private files'
 from public.products where slug='adiyogi';
 update public.products set status='draft',published_at=null where slug='adiyogi';
 update public.products set display_order=3 where slug='ram-darbar';
 for item in select * from (values
  ('lakshmi-narasimha','Lakshmi Narasimha',4,'Lakshmi Narasimha sculpture. Inspect the interactive model and its front and three-quarter renders.'),
  ('venkateshwara','Venkateshwara',5,'Lord Venkateshwara sculpture. Inspect the interactive model and its front and three-quarter renders.')
 ) as entries(slug,name,position,description) loop
  label:=item.name||' · 3D preview (v1)#bfb8ac';
  insert into public.products(slug,name,description,category_id,sample,display_order)
  values(item.slug,item.name,item.description,category,false,item.position) returning id into product;
  insert into public.variants(product_id,format,sku,price_minor,available,attributes)
  select product,format,'CHROMA-'||upper(item.slug)||'-'||upper(format),0,false,jsonb_build_object('preview_media',label)
  from (values('print'),('stl')) as editions(format);
  insert into public.product_media(product_id,kind,path,alt,display_order,is_primary) values
   (product,'preview','/'||item.slug||'.glb',label,-1,false),
   (product,'photo','/'||item.slug||'-front.webp',item.name||' · Front render (v1)#bfb8ac',-1,true),
   (product,'photo','/'||item.slug||'-three-quarter.webp',item.name||' · Three-quarter render (v1)#bfb8ac',-1,false);
  update public.products set status='published',published_at=now() where id=product;
  insert into private.commercial_audit(area,record_id,after_data,reason)
  values('catalogue',product::text,jsonb_build_object('slug',item.slug,'status','published','prices_pending',true),
   'Owner-approved Phase 6 listing; validated original unchanged; generated display copies only; both editions unavailable pending pricing and private STL delivery');
 end loop;
end $$;
commit;
