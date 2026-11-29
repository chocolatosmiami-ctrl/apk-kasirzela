import 'dart:async';
import '../lib/features/qr_ordering/takeaway_print_policy.dart';
import '../lib/features/cashier/data/services/serial_print_queue.dart';
void check(bool ok, String message) { if (!ok) throw StateError(message); }
Future<void> main() async {
  for (final payment in ['cash', 'static_qris']) {
    final order = <String, dynamic>{'flow':'order_first','state':'submitted',
      'queue_number':{'number':1},'paid_at':null,'payment_mode':payment,
      'print_state':'pending','customer_print_state':'pending'};
    check(takeawayPrintKinds(order, customer:true, kitchen:true).join(',')=='kitchen,customer',
        'Unpaid $payment must print both tickets immediately');
    check(takeawayPrintKinds(order, customer:true, kitchen:false).join(',')=='customer', 'Customer toggle');
    check(takeawayPrintKinds(order, customer:false, kitchen:true).join(',')=='kitchen', 'Kitchen toggle');
    check(takeawayPrintKinds(order, customer:false, kitchen:false).isEmpty, 'Disabled toggles');
    order['print_state']='sent';
    check(takeawayPrintKinds(order, customer:true, kitchen:true).join(',')=='customer', 'Do not repeat kitchen');
    order['customer_print_state']='uncertain';
    check(takeawayPrintKinds(order, customer:true, kitchen:true).isEmpty, 'Uncertain output needs explicit copy');
    order['state']='cancelled';order['print_state']='pending';
    check(takeawayPrintKinds(order, customer:true, kitchen:true).isEmpty, 'Cancelled tickets must not print');
  }
  final queue = SerialPrintQueue();
  final events = <String>[];final gate = Completer<void>();
  final kitchen=queue.run(() async {events.add('kitchen-start');await gate.future;events.add('kitchen-end');});
  final customer=queue.run(() async {events.add('customer');});
  await Future<void>.delayed(Duration.zero);
  check(events.join(',')=='kitchen-start','Concurrent print interrupted Bluetooth connection');
  gate.complete();await Future.wait([kitchen,customer]);
  check(events.join(',')=='kitchen-start,kitchen-end,customer','Printer destinations interleaved');
  try {await queue.run(() async => throw StateError('Printer failure'));} catch (_) {}
  check(await queue.run(() async => 42)==42,'Failed print blocked next destination');
  print('PASS: unpaid Cash/QRIS, independent toggles, no automatic duplicates, serialized Bluetooth, failure recovery');
}
