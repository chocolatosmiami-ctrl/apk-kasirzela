import '../lib/features/qr_ordering/takeaway_actions.dart';
void main(){
 void check(bool v,String m){if(!v)throw StateError(m);}
 Set<String> actions(String state,String print,{bool paid=true})=>takeawayActions({'state':state,'print_state':print,'paid_at':paid?1:null});
 check(actions('payment_review','none').contains('resume'),'review has recovery');
 check(!actions('payment_review','none').contains('print'),'held payment cannot print');
 check(actions('paid','pending').containsAll(['print','process','ready']),'paid has independent buttons');
 check(actions('preparing','pending').containsAll(['print','ready']),'processing can print');
 check(actions('ready','pending').containsAll(['print','collect']),'pending print cannot hide completion');
 check(actions('ready','uncertain').containsAll(['copy','collect']),'uncertain has manual copy and complete');
 check(actions('collected','confirmed').contains('copy'),'completed may print labeled copy');
 for(final state in ['awaiting_cash','awaiting_proof','pending_cashier','ai_review']){check(!actions(state,'pending',paid:false).contains('print'),'unpaid no print');}
 final direct={'flow':'order_first','state':'submitted','print_state':'pending','paid_at':null,'queue_number':{'number':1}};
 check(takeawayActions(direct).containsAll(['print','process','ready']),'new direct order prints before payment');
 check(!takeawayActions(direct).contains('confirm')&&!takeawayActions(direct).contains('cash'),'direct order needs no payment confirmation');
 check(takeawayActions({...direct,'state':'ready','print_state':'sent'}).containsAll(['copy','collect']),'sent direct ticket has copy and completion');
 check(!takeawayActions({...direct,'state':'cancelled'}).contains('print'),'cancelled direct order cannot print');
 print('PASS legacy and order-first action matrix');
}
