import '../lib/core/services/checkout_pricing.dart';
import '../lib/features/orders/data/models/order_models.dart';
void main(){
 void check(bool ok,String m){if(!ok)throw StateError(m);}
 final p=CheckoutPricing.calculate(subtotal:212000,existingDiscount:0,memberPercent:10,taxPercent:0,service:0);
 check(p.discount==21200&&p.total==190800&&p.usesMemberPromo,'member 10% persisted amounts');
 final order=OrderModel.fromMap({'order_number':'TEST','subtotal':p.subtotal,'discount_amount':p.discount,'discount_type':'member_percent','discount_value':p.memberPercent,'total':p.total});
 check(order.discountReceiptLabel()=='Promo Member (10%)','receipt label');
 final reprint=OrderModel.fromMap(order.toMap());
 check(reprint.discountReceiptLabel()==order.discountReceiptLabel()&&reprint.total==190800,'save/reload same label and total');
 final better=CheckoutPricing.calculate(subtotal:212000,existingDiscount:42400,memberPercent:10,taxPercent:0,service:0);
 check(better.discount==42400&&!better.usesMemberPromo,'largest discount without stacking');
 final inactive=CheckoutPricing.calculate(subtotal:212000,existingDiscount:0,memberPercent:0,taxPercent:0,service:0);
 check(inactive.discount==0&&inactive.total==212000,'inactive offer never invented');
 check(OrderModel.fromMap({'discount_amount':1000,'member_number':'123456'}).discountReceiptLabel()=='Diskon','legacy member identity alone cannot imply promo');
 print('PASS 212000/10%=21200 discount and190800 total; receipt persistence; max discount; no invented historical promo');
}
