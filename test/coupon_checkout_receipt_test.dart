import '../lib/core/services/checkout_pricing.dart';
import '../lib/features/orders/data/models/order_models.dart';
void main(){
 void check(bool ok,String text){if(!ok)throw StateError(text);}
 final terms=<String,dynamic>{'is_active':true,'tipe':'persen','nilai':10,'berlaku_dari':'2026-11-18','berlaku_sampai':'2026-11-30'};
 final amount=couponDiscountFor(terms,3000,'2026-11-19');
 final p=CheckoutPricing.calculate(subtotal:3000,existingDiscount:0,memberPercent:0,taxPercent:0,service:0,couponDiscount:amount);
 check(p.discount==300&&p.total==2700&&p.usesCoupon,'screen/receipt ledger uses coupon');
 final o=OrderModel.fromMap({'subtotal':3000,'discount_amount':p.discount,'discount_type':'promo_code','total':p.total,'paid_amount':2700,'payment_method':'qris'});
 final saved=OrderModel.fromMap(o.toMap());
 check(saved.discountAmount==300&&saved.total==2700&&saved.discountReceiptLabel()=='Diskon kode promo','stored/reprinted coupon amount and label');
 final rounded=CheckoutPricing.calculate(subtotal:3000,existingDiscount:0,memberPercent:0,taxPercent:0,service:0,couponDiscount:amount,rounding:1000);
 check(rounded.discount==300&&rounded.total==3000,'rounding remains visible and does not erase discount row');
 for(final bad in [{...terms,'is_active':false},{...terms,'berlaku_sampai':'2026-11-18'},{...terms,'min_transaksi':5000},{...terms,'kuota':1,'terpakai':1},{...terms,'nilai':double.nan}]){var blocked=false;try{couponDiscountFor(bad,3000,'2026-11-19');}catch(_){blocked=true;}check(blocked,'invalid promo blocked');}
 check(couponDiscountFor({...terms,'max_diskon':200},3000,'2026-11-19')==200,'cap');
 print('PASS coupon3000-300=2700 screen/save/reprint; rounding3000; expiry/inactive/minimum/quota/cap');
}
