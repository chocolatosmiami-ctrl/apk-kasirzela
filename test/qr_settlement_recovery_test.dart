import 'order_outbox_test.dart' as fixture;
import '../lib/core/services/order_outbox.dart';
Future<void> main() async {
 void check(bool v,String m){if(!v)throw StateError(m);}
 const id='10000000-0000-4000-8000-000000000001';
 const number='QR-10000000000040008000000000000001';
 const qr=OutboxReceipt(2,'cashier-a',{'qr_visit_id':id,'qr_bill_token':id,'order_number':number});
 final store=fixture.MemoryStore()..rows.addAll([const OutboxReceipt(1,'cashier-a',{'order_number':'old-failed'}),qr]);
 var qrCalls=0;
 final outbox=OrderOutbox(store,(p)async{if(p['order_number']=='old-failed')throw StateError('unrelated error');qrCalls++;return {'success':true,'stock_applied':true,'qr_billed':true};});
 check((await outbox.flush('cashier-a')).failed==1,'old failure reproduced');
 check((await outbox.flushReceipt('cashier-a',number)).sent==1,'target QR bypasses unrelated failed receipt');
 check(store.rows.length==1&&qrCalls==1,'only QR acknowledged');
 final lost=fixture.MemoryStore()..rows.add(qr);final committed=<String>{};var attempts=0;
 final retry=OrderOutbox(lost,(p)async{committed.add(p['order_number'] as String);if(++attempts==1)throw StateError('response lost after commit');return {'success':true,'stock_applied':true,'qr_billed':true};});
 check((await retry.flushReceipt('cashier-a',number)).failed==1&&lost.rows.length==1,'lost response keeps durable payload');
 check((await retry.flushReceipt('cashier-b',number)).sent==0,'foreign account cannot send receipt');
 check((await retry.flushReceipt('cashier-a',number)).sent==1&&committed.length==1,'retry same key no second sale');
 final concurrent=fixture.MemoryStore()..rows.add(qr);var sends=0;
 final once=OrderOutbox(concurrent,(p)async{sends++;await Future<void>.delayed(const Duration(milliseconds:5));return {'success':true,'stock_applied':true,'qr_billed':true};});
 await Future.wait([once.flushReceipt('cashier-a',number),once.flushReceipt('cashier-a',number)]);
 check(sends==1&&concurrent.rows.isEmpty,'concurrent recovery sends once');
 final unclosed=fixture.MemoryStore()..rows.add(qr);final noAck=OrderOutbox(unclosed,(_)async=>{'success':true,'stock_applied':true});
 check((await noAck.flushReceipt('cashier-a',number)).failed==1&&unclosed.rows.length==1,'QR cannot finish without qr_billed server acknowledgement');
 print('PASS QR targeted sync, blocked-head bypass, immutable lost-response retry, account isolation, concurrent once, qr_billed required');
}
