import '../lib/core/services/checkout_pricing.dart';
void main(){
 final pairs=<List<num>>[[30100,30000],[30500,30000],[30600,31000],[30900,31000],[30000,30000],[30001,30000],[30501,31000],[250,0],[251,0]];
 for(final p in pairs){final out=roundCheckoutAmount(p[0].toDouble(),1000);if(out!=p[1])throw StateError('$p => $out');}
 if(roundCheckoutAmount(27250,500)!=27000||roundCheckoutAmount(27251,500)!=27500||roundCheckoutAmount(27050,100)!=27000||roundCheckoutAmount(27051,100)!=27100)throw StateError('other steps');
 if(roundCheckoutAmount(30500,0)!=30500)throw StateError('disabled');
 print('PASS half-down:100..500 down;600..900 up;steps100/500/1000;disabled');
}
