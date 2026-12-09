-- Official calculator observed 9 December 2026. No booking or shipment occurred.
-- Only service evidence is recorded: the zone and PIN are not activated.
begin;
select pg_advisory_xact_lock(hashtextextended('chroma-postage-evidence-20261209',0));
do $$ declare actor uuid; zone uuid; baseline jsonb; data jsonb;
 ref constant text:='official-postage-quotes-20261209';
 source constant text:='https://www.indiapost.gov.in/calculate-postage';
begin
 select a.user_id into strict actor from private.admin_members a join auth.users u on u.id=a.user_id where lower(u.email)='chromazen.zen@gmail.com' and u.email_confirmed_at is not null;
 if not exists(select 1 from private.commerce_settings where singleton and not live_enabled and email_test_mode)
  or not exists(select 1 from private.business_profile where trade_name='Chroma3D') then raise exception 'Dedicated Chroma3D Test configuration required';end if;
 if exists(select 1 from private.commercial_audit where area='courier_evidence' and record_id=ref) then return;end if;
 select id into strict zone from private.shipping_zones where name='Chennai / local' and parcel_bands is not null and not approved;
 if exists(select 1 from private.shipping_pins where pin='600033') then raise exception 'Review the existing PIN record rather than overwrite it';end if;
 baseline:=public.commercial_readiness()-'publishing'-'owner_evidence';
 data:=jsonb_build_object('source',source,'observed_on','2026-12-09','origin_pin','600033','destination_pin','600033',
  'origin_office','West Mambalam S.O','destination_office','West Mambalam S.O','office_id','29660210',
  'service','Speed Post Parcel','offered',true,'actual_test_mass_g',1000,
  'quotes',jsonb_build_array(
   jsonb_build_object('dimensions_cm',jsonb_build_array(20,20,20),'displayed_chargeable_g',1600,'base_minor',8700,'displayed_cgst_minor',800,'displayed_sgst_minor',800,'displayed_total_minor',10300),
   jsonb_build_object('dimensions_cm',jsonb_build_array(21,19,23),'displayed_chargeable_g',1835,'displayed_total_minor',10300)),
  'volumetric_divisor_supported',5000,'rounding_verified',false,
  'limitations','Illustrative inputs, not a measured SKU package or shipment. Fractional result 1835.4 g is displayed as 1835 g; display rounding alone does not establish tariff-boundary rounding. Delivery-time text is not a guarantee. No wider PIN coverage is inferred.');
 perform public.commercial_configure('planning_defaults',jsonb_build_object('launch_evidence',
  (select planning_defaults->'launch_evidence' from private.commerce_settings where singleton)||jsonb_build_object('official_local_postage_quote',data,'volumetric_divisor_verified',true,'verified_service_pins',jsonb_build_array('600033'))),actor,'Record official local service/divisor evidence; activation and rounding remain withheld');
 perform public.commercial_configure('pin',jsonb_build_object('pins',jsonb_build_array(jsonb_build_object('pin','600033','zone_id',zone,'state_code','33','serviceable',true,'approved',false,
  'evidence','Official India Post calculator, 9 December 2026, West Mambalam S.O 600033 to the same office/PIN: Speed Post Parcel offered. Illustrative 1000 g / 20x20x20 cm displayed 1600 g and INR103 (base87/CGST8/SGST8). A 21x19x23 cm example displayed1835g/INR103. This verifies only that origin/destination/service offer; rounding, actual SKU packing and production activation remain separate.'))),actor,'Record one verified local service offer; do not activate shipping');
 if baseline is distinct from public.commercial_readiness()-'publishing'-'owner_evidence' then raise exception 'Postage evidence changed a release gate';end if;
 insert into private.commercial_audit(actor_id,area,record_id,after_data,reason)
 values(actor,'courier_evidence',ref,data,'Official browser quote, not a generic PIN directory; no booking, zone approval or purchasing activation');
end $$;
commit;
