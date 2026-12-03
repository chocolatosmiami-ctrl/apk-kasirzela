import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../lib/core/services/member_redemption.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('pending payment cannot be replaced by a new checkout', () async {
    final key = MemberRedemption.key('account-test', 'branch-test');
    SharedPreferences.setMockInitialValues({
      key: '{"account_id":"account-test","branch_id":"branch-test","order_number":"old-payment"}',
    });
    await expectLater(MemberRedemption.pay({
      'account_id': 'account-test', 'branch_id': 'branch-test', 'order_number': 'new-payment',
    }), throwsA(isA<StateError>()));
    expect(await MemberRedemption.hasPending('account-test', 'branch-test'), true);
    expect((await SharedPreferences.getInstance()).getString(key), contains('old-payment'));
  });
  test('redemption respects minimum, balance, whole points and bill cap', () {
    expect(redeemablePoints(19, 100000, 100, 20, 20), 0);
    expect(redeemablePoints(100, 9999, 100, 20, 20), 0);
    expect(redeemablePoints(20, 10000, 100, 20, 20), 20);
    expect(redeemablePoints(100, 12345, 100, 20, 20), 24);
    expect(redeemablePoints(23, 100000, 100, 20, 20), 23);
    expect(redeemablePoints(100, 100000, 0, 20, 20), 0);
    expect(redeemablePoints(100, 100000, 100, 20, 101), 0);
  });
}
