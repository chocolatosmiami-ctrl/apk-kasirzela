import '../lib/core/services/checkout_total.dart';
import '../lib/core/services/member_promo.dart';
Future<void> main() async {
 void check(bool v,String m){if(!v)throw StateError(m);}
 for(final pair in [[27000.0,30000.0],[30000.0,27000.0]]){
  var saved=false;CheckoutTotalChanged? change;
  try{requireUnchangedCheckoutTotal(pair[1],pair[0]);saved=true;}on CheckoutTotalChanged catch(e){change=e;}
  check(!saved&&change?.previous==pair[0]&&change?.current==pair[1],'changed price blocks before save');
  requireUnchangedCheckoutTotal(pair[1],pair[1]);
 }
 requireUnchangedCheckoutTotal(27000,27000.001);
 for(final bad in [double.nan,double.infinity,-1.0]){var failed=false;try{requireUnchangedCheckoutTotal(bad,27000);}catch(_){failed=true;}check(failed,'invalid price rejected');}
 final now=DateTime.now().toUtc();final offer=MemberPromoOffer.fromServer({'percent':10,'server_now':now.toIso8601String(),'valid_until':now.add(const Duration(milliseconds:30)).toIso8601String()});
 final before=30000-memberPromoTopUp(30000,0,offer.activePercent);
 await Future<void>.delayed(const Duration(milliseconds:50));
 final after=30000-memberPromoTopUp(30000,0,offer.activePercent);
 var held=false;try{requireUnchangedCheckoutTotal(after,before);}on CheckoutTotalChanged{held=true;}
 check(held,'offer expiry safely reprices instead of charging silently');
 print('PASS changed/expired promo stops before save; reviewed retry succeeds; invalid totals rejected');
}
