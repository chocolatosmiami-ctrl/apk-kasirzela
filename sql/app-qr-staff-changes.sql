BEGIN;
SET LOCAL lock_timeout='3s';
CREATE TABLE zela_qr.staff_changes(
 operation_id uuid PRIMARY KEY, actor_id uuid NOT NULL, branch_id uuid NOT NULL REFERENCES public.branches(id),
 visit_id uuid NOT NULL REFERENCES zela_qr.visits(id), action text NOT NULL, request jsonb NOT NULL,
 before_data jsonb NOT NULL, after_data jsonb NOT NULL, result jsonb NOT NULL, created_at timestamptz NOT NULL DEFAULT now());
CREATE INDEX qr_staff_changes_visit ON zela_qr.staff_changes(visit_id,action);
ALTER TABLE zela_qr.staff_changes ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON zela_qr.staff_changes FROM PUBLIC,anon,authenticated;
CREATE TABLE IF NOT EXISTS zela_qr.staff_changes(
 operation_id uuid PRIMARY KEY, actor_id uuid NOT NULL, branch_id uuid NOT NULL,
 visit_id uuid NOT NULL, action text NOT NULL, request jsonb NOT NULL,
 before_data jsonb NOT NULL, after_data jsonb NOT NULL, result jsonb NOT NULL,
 created_at timestamptz NOT NULL DEFAULT now()
);
ALTER TABLE zela_qr.staff_changes ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON zela_qr.staff_changes FROM PUBLIC,anon,authenticated;
CREATE OR REPLACE FUNCTION public.app_qr_staff_change(p_branch_id uuid,p_visit_id uuid,p_action text,p_operation_id uuid,p_data jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE v zela_qr.visits; b zela_qr.batches; old_table public.restaurant_tables; dest public.restaurant_tables;
 previous zela_qr.staff_changes; source_id bigint; request jsonb; response jsonb;
 x jsonb; menu record; lines jsonb:='[]'; qty integer:=0; revision zela_qr.batches; seq integer;
BEGIN
 IF auth.uid() IS NULL OR p_operation_id IS NULL THEN RAISE EXCEPTION 'Login dan identitas perubahan diperlukan' USING ERRCODE='42501';END IF;
 PERFORM zela_qr.assert_actor(auth.uid(),p_branch_id);
 SELECT * INTO v FROM zela_qr.visits WHERE id=p_visit_id AND branch_id=p_branch_id FOR UPDATE;
 IF v.id IS NULL THEN RAISE EXCEPTION 'Kunjungan tidak ditemukan di cabang aktif' USING ERRCODE='42501';END IF;
 request:=jsonb_build_object('visit_id',p_visit_id,'action',p_action,'data',p_data);
 SELECT * INTO previous FROM zela_qr.staff_changes WHERE operation_id=p_operation_id;
 IF FOUND THEN
  IF previous.actor_id<>auth.uid() OR previous.request<>request THEN RAISE EXCEPTION 'Identitas perubahan sudah dipakai' USING ERRCODE='22023';END IF;
  RETURN previous.result;
 END IF;
 IF v.state<>'open' THEN RAISE EXCEPTION 'Tagihan sudah diproses. Pindah/edit hanya saat pesanan masih terbuka.' USING ERRCODE='P0001';END IF;
 IF p_action='catalog' THEN RETURN jsonb_build_object('menu',zela_qr.catalog(p_branch_id,true));END IF;
 IF p_action='move' THEN
  source_id:=v.table_id;
  IF source_id IS DISTINCT FROM (p_data->>'source_table_id')::bigint THEN RAISE EXCEPTION 'Meja asal sudah berubah. Muat ulang terlebih dahulu.' USING ERRCODE='P0001';END IF;
  PERFORM 1 FROM public.restaurant_tables WHERE branch_id=p_branch_id AND id IN(source_id,(p_data->>'target_table_id')::bigint) ORDER BY id FOR UPDATE;
  SELECT * INTO old_table FROM public.restaurant_tables WHERE id=source_id AND branch_id=p_branch_id;
  SELECT * INTO dest FROM public.restaurant_tables WHERE id=(p_data->>'target_table_id')::bigint AND branch_id=p_branch_id AND is_active IS TRUE;
  IF dest.id IS NULL OR dest.id=source_id THEN RAISE EXCEPTION 'Pilih meja tujuan lain pada cabang yang sama' USING ERRCODE='22023';END IF;
  IF dest.status<>'empty' OR EXISTS(SELECT 1 FROM zela_qr.visits WHERE table_id=dest.id AND state IN('open','closing'))
   OR EXISTS(SELECT 1 FROM public.table_carts WHERE branch_id=p_branch_id AND table_id IN(source_id,dest.id)) THEN
   RAISE EXCEPTION 'Meja asal/tujuan memiliki pesanan kasir atau meja tujuan masih terpakai' USING ERRCODE='P0001';END IF;
  IF EXISTS(SELECT 1 FROM zela_qr.print_jobs j JOIN zela_qr.batches q ON q.id=j.batch_id WHERE q.visit_id=v.id AND j.state='claimed' AND j.created_at>now()-interval '2 minutes') THEN RAISE EXCEPTION 'Tunggu proses cetak selesai sebelum pindah meja' USING ERRCODE='P0001';END IF;
  INSERT INTO zela_qr.links(table_id) VALUES(dest.id) ON CONFLICT(table_id) DO NOTHING;
  UPDATE zela_qr.visits SET table_id=dest.id WHERE id=v.id;
  UPDATE public.restaurant_tables SET status='empty',customer_name=NULL,occupied_at=NULL WHERE id=source_id;
  UPDATE public.restaurant_tables SET status='occupied',customer_name=old_table.customer_name,occupied_at=coalesce(old_table.occupied_at,now()) WHERE id=dest.id;
  response:=jsonb_build_object('moved',true,'visit_id',v.id,'from',old_table.name,'to',dest.name);
  INSERT INTO zela_qr.staff_changes VALUES(p_operation_id,auth.uid(),p_branch_id,v.id,p_action,request,jsonb_build_object('table_id',source_id),jsonb_build_object('table_id',dest.id),response,now());
 ELSIF p_action='edit' THEN
  SELECT * INTO b FROM zela_qr.batches WHERE id=(p_data->>'batch_id')::uuid AND visit_id=v.id FOR UPDATE;
  IF b.id IS NULL OR b.state NOT IN('pending','accepted') THEN RAISE EXCEPTION 'Kiriman tidak dapat diedit' USING ERRCODE='P0001';END IF;
  IF b.items IS DISTINCT FROM p_data->'expected_items' THEN RAISE EXCEPTION 'Pesanan telah berubah. Muat ulang sebelum mengedit.' USING ERRCODE='P0001';END IF;
  IF EXISTS(SELECT 1 FROM zela_qr.print_jobs WHERE batch_id=b.id AND state='claimed' AND created_at>now()-interval '2 minutes') THEN RAISE EXCEPTION 'Tunggu proses cetak selesai sebelum mengedit' USING ERRCODE='P0001';END IF;
  IF jsonb_typeof(p_data->'items') IS DISTINCT FROM 'array' OR jsonb_array_length(p_data->'items') NOT BETWEEN 1 AND 20 THEN RAISE EXCEPTION 'Pilih 1–20 menu' USING ERRCODE='22023';END IF;
  FOR x IN SELECT value FROM jsonb_array_elements(p_data->'items') LOOP
   IF jsonb_typeof(x->'quantity') IS DISTINCT FROM 'number' OR (x->>'quantity')!~'^[0-9]{1,2}$' OR (x->>'quantity')::int NOT BETWEEN 1 AND 50 OR length(coalesce(x->>'note',''))>240 OR coalesce(x->>'note','')~'[[:cntrl:]]' THEN RAISE EXCEPTION 'Jumlah/catatan tidak valid' USING ERRCODE='22023';END IF;
   SELECT id,name,price INTO menu FROM public.menu_items WHERE id=(x->>'menu_id')::bigint AND branch_id=p_branch_id AND is_available IS TRUE AND coalesce(is_ingredient,false)=false;
   IF NOT FOUND THEN RAISE EXCEPTION 'Menu tidak tersedia pada cabang aktif' USING ERRCODE='22023';END IF;
   IF EXISTS(SELECT 1 FROM jsonb_array_elements(lines) a WHERE a->>'menu_id'=menu.id::text) THEN RAISE EXCEPTION 'Menu duplikat' USING ERRCODE='22023';END IF;
   qty:=qty+(x->>'quantity')::int;
   lines:=lines||jsonb_build_array(jsonb_build_object('menu_id',menu.id,'item_name',menu.name,'price',menu.price,'quantity',(x->>'quantity')::int,'note',btrim(coalesce(x->>'note',''))));
  END LOOP;
  IF qty>50 THEN RAISE EXCEPTION 'Maksimal 50 porsi' USING ERRCODE='22023';END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended('zela-food-sync:'||p_branch_id::text,0));
  UPDATE zela_qr.batches SET state=CASE WHEN b.state='accepted' THEN 'cancelled' ELSE 'rejected' END,reason='Diganti revisi kasir; jangan proses tiket lama.' WHERE id=b.id;
  PERFORM zela_qr.assert_capacity(p_branch_id,lines);
  IF b.state='accepted' THEN SELECT coalesce(max(kitchen_sequence),0)+1 INTO seq FROM zela_qr.batches WHERE visit_id=v.id;END IF;
  INSERT INTO zela_qr.batches(visit_id,guest_id,request_id,request_body,state,items,reason,kitchen_sequence,accepted_at)
   VALUES(v.id,b.guest_id,p_operation_id,p_data->'items',b.state,lines,'Revisi pesanan oleh kasir',seq,CASE WHEN b.state='accepted' THEN now() ELSE NULL END) RETURNING * INTO revision;
  response:=jsonb_build_object('edited',true,'batch_id',revision.id,'state',revision.state,'cancel_batch_id',CASE WHEN b.state='accepted' THEN b.id ELSE NULL END);
  INSERT INTO zela_qr.staff_changes VALUES(p_operation_id,auth.uid(),p_branch_id,v.id,p_action,request,to_jsonb(b),to_jsonb(revision),response,now());
 ELSE RAISE EXCEPTION 'Aksi tidak valid' USING ERRCODE='22023';END IF;
 RETURN response;
END;
$$;
REVOKE ALL ON FUNCTION public.app_qr_staff_change(uuid,uuid,text,uuid,jsonb) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.app_qr_staff_change(uuid,uuid,text,uuid,jsonb) TO authenticated;
NOTIFY pgrst,'reload schema';
COMMIT;
