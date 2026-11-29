BEGIN;
SET LOCAL lock_timeout='4s';
CREATE TABLE IF NOT EXISTS zela_takeaway.stock_consumptions(
 order_id uuid PRIMARY KEY REFERENCES zela_takeaway.orders(id),branch_id uuid NOT NULL REFERENCES public.branches(id),
 stock_date date NOT NULL,requirements jsonb NOT NULL,applied_at timestamptz NOT NULL DEFAULT now());
ALTER TABLE zela_takeaway.stock_consumptions ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON zela_takeaway.stock_consumptions FROM PUBLIC,anon,authenticated,zela_takeaway_api;
CREATE OR REPLACE FUNCTION zela_takeaway.consume_submitted_stock() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE day date:=(NEW.created_at AT TIME ZONE 'Asia/Jakarta')::date; need record; stock public.menu_stock; previous public.menu_stock; requirements jsonb:='[]'; enforced boolean;
BEGIN
 IF NEW.data->>'flow' IS DISTINCT FROM 'order_first' THEN RETURN NEW;END IF;
 IF NEW.state<>'submitted' OR NEW.paid_at IS NOT NULL OR NEW.branch_id IS DISTINCT FROM (NEW.data->>'branch_id')::uuid
 OR NOT EXISTS(SELECT 1 FROM public.branches WHERE id=NEW.branch_id AND owner_id=NEW.owner_id) THEN RAISE EXCEPTION 'Pesanan takeaway tidak valid';END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended('zela-food-sync:'||NEW.branch_id::text,0));
 IF EXISTS(SELECT 1 FROM zela_takeaway.stock_consumptions WHERE order_id=NEW.id) THEN RETURN NEW;END IF;
 SELECT EXISTS(SELECT 1 FROM public.menu_stock_components WHERE branch_id=NEW.branch_id) OR EXISTS(SELECT 1 FROM zela_qr.stock(NEW.branch_id)) INTO enforced;
 IF enforced THEN
  PERFORM zela_qr.assert_capacity(NEW.branch_id,NEW.data->'items');
  SELECT coalesce(jsonb_agg(jsonb_build_object('name',n.name,'qty',n.quantity) ORDER BY n.name),'[]'::jsonb) INTO requirements FROM zela_qr.needs(NEW.branch_id,NEW.data->'items') n;
  FOR need IN SELECT x->>'name' AS name,(x->>'qty')::numeric AS qty FROM jsonb_array_elements(requirements) x ORDER BY x->>'name' LOOP
   IF need.qty IS NULL OR need.qty<=0 OR need.qty='NaN'::numeric THEN RAISE EXCEPTION 'Jumlah bahan baku tidak valid';END IF;
   SELECT * INTO stock FROM public.menu_stock WHERE branch_id=NEW.branch_id AND menu_name_key=need.name AND stock_date=day FOR UPDATE;
   IF NOT FOUND AND EXISTS(SELECT 1 FROM public.stock_skip_items WHERE branch_id=NEW.branch_id AND lower(btrim(bahan_name))=need.name) THEN
    SELECT * INTO previous FROM public.menu_stock WHERE branch_id=NEW.branch_id AND menu_name_key=need.name AND stock_date<day ORDER BY stock_date DESC LIMIT 1 FOR UPDATE;
    IF FOUND THEN
     INSERT INTO public.menu_stock(branch_id,menu_item_id,menu_name,menu_name_key,stock_date,stock_awal,stock_terjual,min_alert,created_by)
      VALUES(NEW.branch_id,0,previous.menu_name,need.name,day,greatest(previous.stock_sisa,0),0,previous.min_alert,'takeaway-stock-carry');
     SELECT * INTO stock FROM public.menu_stock WHERE branch_id=NEW.branch_id AND menu_name_key=need.name AND stock_date=day FOR UPDATE;
    END IF;
   END IF;
   IF stock.id IS NULL OR stock.stock_sisa<need.qty THEN RAISE EXCEPTION 'Stok bahan % belum tersedia atau tidak cukup',need.name;END IF;
   UPDATE public.menu_stock SET stock_terjual=stock_terjual+need.qty,updated_at=now() WHERE id=stock.id;
  END LOOP;
 END IF;
 INSERT INTO zela_takeaway.stock_consumptions(order_id,branch_id,stock_date,requirements) VALUES(NEW.id,NEW.branch_id,day,requirements);
 RETURN NEW;
END $$;
REVOKE ALL ON FUNCTION zela_takeaway.consume_submitted_stock() FROM PUBLIC,anon,authenticated,zela_takeaway_api;
DROP TRIGGER IF EXISTS takeaway_consume_submitted_stock ON zela_takeaway.orders;
CREATE TRIGGER takeaway_consume_submitted_stock AFTER INSERT ON zela_takeaway.orders FOR EACH ROW EXECUTE FUNCTION zela_takeaway.consume_submitted_stock();
COMMIT;
