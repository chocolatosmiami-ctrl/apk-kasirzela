BEGIN;
CREATE SCHEMA IF NOT EXISTS zela_push AUTHORIZATION postgres;
REVOKE ALL ON SCHEMA zela_push FROM PUBLIC,anon,authenticated;
CREATE TABLE IF NOT EXISTS zela_push.devices(
 installation_id uuid PRIMARY KEY,actor_id uuid NOT NULL,branch_id uuid NOT NULL REFERENCES public.branches(id),
 token text NOT NULL UNIQUE CHECK(length(token) BETWEEN 20 AND 4096),enabled boolean NOT NULL DEFAULT true,
 updated_at timestamptz NOT NULL DEFAULT now(),expires_at timestamptz NOT NULL DEFAULT now()+interval '3 days');
CREATE TABLE IF NOT EXISTS zela_push.deliveries(
 id uuid PRIMARY KEY DEFAULT extensions.gen_random_uuid(),device_id uuid NOT NULL REFERENCES zela_push.devices(installation_id),
 actor_id uuid NOT NULL,branch_id uuid NOT NULL,source_id uuid NOT NULL,kind text NOT NULL CHECK(kind IN('table','takeaway')),stage text NOT NULL,
 state text NOT NULL DEFAULT 'pending' CHECK(state IN('pending','sent','skipped','failed')),
 created_at timestamptz NOT NULL DEFAULT now(),available_at timestamptz NOT NULL DEFAULT now(),lease_until timestamptz,
 attempts integer NOT NULL DEFAULT 0,error_code text,UNIQUE(device_id,source_id,stage));
CREATE INDEX IF NOT EXISTS push_pending ON zela_push.deliveries(available_at) WHERE state='pending';
ALTER TABLE zela_push.devices ENABLE ROW LEVEL SECURITY;
ALTER TABLE zela_push.deliveries ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON ALL TABLES IN SCHEMA zela_push FROM PUBLIC,anon,authenticated;

CREATE OR REPLACE FUNCTION public.app_order_push_device(p_installation_id uuid,p_branch_id uuid,p_token text,p_enabled boolean)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE actor uuid:=auth.uid();
BEGIN
 IF actor IS NULL OR p_installation_id IS NULL THEN RAISE EXCEPTION 'Login diperlukan' USING ERRCODE='42501';END IF;
 IF p_enabled IS NOT TRUE THEN
  UPDATE zela_push.devices SET enabled=false,updated_at=now() WHERE installation_id=p_installation_id AND actor_id=actor;
  RETURN jsonb_build_object('enabled',false);
 END IF;
 PERFORM zela_qr.assert_actor(actor,p_branch_id);
 IF length(coalesce(p_token,'')) NOT BETWEEN 20 AND 4096 THEN RAISE EXCEPTION 'Token notifikasi tidak valid' USING ERRCODE='22023';END IF;
 -- A new token can only replace this installation. Reassignment also invalidates queued messages via actor/branch matching.
 DELETE FROM zela_push.deliveries WHERE device_id IN(SELECT installation_id FROM zela_push.devices WHERE token=p_token AND installation_id<>p_installation_id);
 DELETE FROM zela_push.devices WHERE token=p_token AND installation_id<>p_installation_id;
 INSERT INTO zela_push.devices(installation_id,actor_id,branch_id,token) VALUES(p_installation_id,actor,p_branch_id,p_token)
 ON CONFLICT(installation_id) DO UPDATE SET actor_id=actor,branch_id=p_branch_id,token=p_token,enabled=true,updated_at=now(),expires_at=now()+interval '3 days';
 RETURN jsonb_build_object('enabled',true);
END $$;
REVOKE ALL ON FUNCTION public.app_order_push_device(uuid,uuid,text,boolean) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.app_order_push_device(uuid,uuid,text,boolean) TO authenticated;

CREATE OR REPLACE FUNCTION zela_push.enqueue() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE branch uuid;kind text;stage text;
BEGIN
 IF TG_TABLE_SCHEMA='zela_qr' THEN
  IF NEW.state<>'pending' THEN RETURN NEW;END IF;
  SELECT branch_id INTO branch FROM zela_qr.visits WHERE id=NEW.visit_id AND state='open';
  kind:='table';stage:='new';
 ELSE
  branch:=NEW.branch_id;kind:='takeaway';stage:='new';
  IF TG_OP='UPDATE' THEN
   IF NEW.state=OLD.state THEN RETURN NEW;END IF;
   IF NEW.state IN('pending_cashier','payment_review') THEN stage:='proof';
   ELSIF NEW.state='paid' THEN stage:='paid';ELSE RETURN NEW;END IF;
  END IF;
 END IF;
 IF branch IS NULL THEN RETURN NEW;END IF;
 INSERT INTO zela_push.deliveries(device_id,actor_id,branch_id,source_id,kind,stage)
 SELECT installation_id,actor_id,branch_id,NEW.id,kind,stage FROM zela_push.devices
 WHERE branch_id=branch AND enabled AND expires_at>now() ON CONFLICT DO NOTHING;
 RETURN NEW;
END $$;
DROP TRIGGER IF EXISTS order_push_new ON zela_qr.batches;
CREATE TRIGGER order_push_new AFTER INSERT ON zela_qr.batches FOR EACH ROW EXECUTE FUNCTION zela_push.enqueue();
DROP TRIGGER IF EXISTS order_push_new ON zela_takeaway.orders;
CREATE TRIGGER order_push_new AFTER INSERT OR UPDATE OF state ON zela_takeaway.orders FOR EACH ROW EXECUTE FUNCTION zela_push.enqueue();

CREATE OR REPLACE FUNCTION zela_push.can_receive(actor uuid,branch uuid) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $$
 SELECT EXISTS(SELECT 1 FROM public.users u JOIN public.branches b ON b.id=branch JOIN public.owners o ON o.id=b.owner_id
 WHERE u.auth_id=actor AND u.is_active IS TRUE AND u.is_approved IS TRUE AND b.is_active IS TRUE AND b.mode='food' AND o.is_active IS TRUE
 AND u.role IN('kasir','owner','admin','manajer','superadmin') AND (u.role='superadmin' OR (u.owner_id=b.owner_id AND (u.role IN('owner','admin') OR u.branch_id=b.id))));
$$;
CREATE OR REPLACE FUNCTION zela_push.claim() RETURNS SETOF jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
BEGIN
 UPDATE zela_push.deliveries q SET state='skipped' WHERE q.state='pending' AND
 (q.created_at<now()-interval '15 minutes' OR NOT EXISTS(SELECT 1 FROM zela_push.devices d WHERE d.installation_id=q.device_id
 AND d.enabled AND d.actor_id=q.actor_id AND d.branch_id=q.branch_id AND d.expires_at>now() AND zela_push.can_receive(d.actor_id,d.branch_id)));
 RETURN QUERY WITH candidates AS(SELECT q.id FROM zela_push.deliveries q WHERE q.state='pending' AND q.available_at<=now()
 AND coalesce(q.lease_until,'-infinity')<now() ORDER BY q.created_at FOR UPDATE SKIP LOCKED LIMIT 6), leased AS(
 UPDATE zela_push.deliveries q SET lease_until=now()+interval '90 seconds',attempts=q.attempts+1 FROM candidates c WHERE q.id=c.id RETURNING q.*)
 SELECT jsonb_build_object('id',q.id,'source_id',q.source_id,'kind',q.kind,'stage',q.stage,'branch_id',q.branch_id,'account_id',q.actor_id,'token',d.token,'attempt',q.attempts)
 FROM leased q JOIN zela_push.devices d ON d.installation_id=q.device_id;
END $$;
CREATE OR REPLACE FUNCTION zela_push.finish(delivery uuid,attempt integer,outcome text,code text) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
BEGIN
 IF outcome NOT IN('sent','invalid','retry') THEN RAISE EXCEPTION 'Invalid result';END IF;
 IF outcome='invalid' THEN UPDATE zela_push.devices SET enabled=false WHERE installation_id IN(SELECT device_id FROM zela_push.deliveries WHERE id=delivery AND attempts=attempt AND state='pending');END IF;
 UPDATE zela_push.deliveries SET state=CASE WHEN outcome='sent' THEN 'sent' WHEN outcome='invalid' OR attempts>=5 THEN 'failed' ELSE 'pending' END,
 lease_until=NULL,available_at=now()+make_interval(secs=>least(300,10*attempts*attempts)),error_code=left(code,80)
 WHERE id=delivery AND attempts=attempt AND state='pending';
END $$;
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA zela_push FROM PUBLIC,anon,authenticated;
NOTIFY pgrst,'reload schema';
COMMIT;
