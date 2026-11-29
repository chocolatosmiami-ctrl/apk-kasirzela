BEGIN;
CREATE OR REPLACE FUNCTION public.app_qr_manual_close(p_branch_id uuid,p_visit_id uuid,p_operation_id uuid,p_expected jsonb,p_reason text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE v zela_qr.visits; t public.restaurant_tables; snapshot jsonb; result jsonb; prior zela_qr.staff_changes; actor uuid:=auth.uid(); request jsonb;
BEGIN
 IF actor IS NULL THEN RAISE EXCEPTION 'Login diperlukan' USING ERRCODE='42501'; END IF;
 PERFORM zela_qr.assert_actor(actor,p_branch_id);
 IF NOT EXISTS(SELECT 1 FROM public.users WHERE auth_id=actor AND role IN('owner','admin','superadmin','manajer') AND is_active IS TRUE AND is_approved IS TRUE) THEN RAISE EXCEPTION 'Hanya owner/admin/manajer yang dapat menutup manual' USING ERRCODE='42501';END IF;
 IF p_operation_id IS NULL OR length(btrim(coalesce(p_reason,''))) NOT BETWEEN 5 AND 240 THEN RAISE EXCEPTION 'Isi alasan 5–240 karakter';END IF;
 SELECT * INTO v FROM zela_qr.visits WHERE id=p_visit_id AND branch_id=p_branch_id FOR UPDATE;
 IF v.id IS NULL THEN RAISE EXCEPTION 'Sesi tidak ditemukan di cabang aktif' USING ERRCODE='42501';END IF;
 request:=jsonb_build_object('expected',p_expected,'reason',p_reason);
 SELECT * INTO prior FROM zela_qr.staff_changes WHERE operation_id=p_operation_id;
 IF FOUND THEN
  IF prior.actor_id<>actor OR prior.visit_id<>v.id OR prior.action<>'manual_close' OR prior.request IS DISTINCT FROM request THEN RAISE EXCEPTION 'Identitas tindakan sudah dipakai';END IF;
  RETURN prior.result;
 END IF;
 IF v.state NOT IN('open','closing') OR v.settlement IS NOT NULL THEN RAISE EXCEPTION 'Sesi sudah selesai. Muat ulang.';END IF;
 SELECT * INTO t FROM public.restaurant_tables WHERE id=v.table_id FOR UPDATE;
 SELECT coalesce(jsonb_agg(jsonb_build_object('id',b.id,'state',b.state,'items',b.items) ORDER BY b.id),'[]'::jsonb) INTO snapshot FROM zela_qr.batches b WHERE b.visit_id=v.id;
 IF snapshot IS DISTINCT FROM p_expected THEN RAISE EXCEPTION 'Pesanan berubah atau ada kiriman baru. Muat ulang dan periksa kembali.';END IF;
 IF EXISTS(SELECT 1 FROM zela_qr.batches WHERE visit_id=v.id AND state='pending') THEN RAISE EXCEPTION 'Masih ada kiriman menunggu konfirmasi. Tangani terlebih dahulu.';END IF;
 IF EXISTS(SELECT 1 FROM zela_qr.print_jobs j JOIN zela_qr.batches b ON b.id=j.batch_id WHERE b.visit_id=v.id AND j.state='claimed' AND j.created_at>now()-interval '2 minutes') THEN RAISE EXCEPTION 'Tunggu proses cetak selesai.';END IF;
 IF EXISTS(SELECT 1 FROM zela_sync.food_receipts WHERE order_number=v.receipt_number) THEN RAISE EXCEPTION 'Pembayaran server sudah ada. Muat ulang.';END IF;
 IF EXISTS(SELECT 1 FROM public.table_carts WHERE branch_id=p_branch_id AND table_id=t.id) THEN RAISE EXCEPTION 'Masih ada keranjang kasir di meja ini. Selesaikan melalui APK dahulu.';END IF;
 UPDATE zela_qr.visits SET state='cancelled',closed_at=now(),settlement=jsonb_build_object('administrative_close',true,'payment_recorded_manually',true,'actor_id',actor,'reason',btrim(p_reason),'closed_at',now()) WHERE id=v.id;
 UPDATE public.restaurant_tables SET status='empty',customer_name=NULL,occupied_at=NULL WHERE id=t.id AND NOT EXISTS(SELECT 1 FROM zela_qr.visits WHERE table_id=t.id AND state IN('open','closing'));
 result:=jsonb_build_object('closed',true,'visit_id',v.id,'table',t.name);
 INSERT INTO zela_qr.staff_changes(operation_id,actor_id,branch_id,visit_id,action,request,before_data,after_data,result) VALUES(p_operation_id,actor,p_branch_id,v.id,'manual_close',request,jsonb_build_object('visit',to_jsonb(v),'table',to_jsonb(t),'batches',snapshot),jsonb_build_object('state','cancelled'),result);
 RETURN result;
END;
$$;
REVOKE ALL ON FUNCTION public.app_qr_manual_close(uuid,uuid,uuid,jsonb,text) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.app_qr_manual_close(uuid,uuid,uuid,jsonb,text) TO authenticated;
NOTIFY pgrst,'reload schema';
COMMIT;
