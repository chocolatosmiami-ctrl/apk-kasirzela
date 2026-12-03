import 'package:flutter_test/flutter_test.dart';
import '../lib/core/services/member_redemption.dart';

void main() {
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
