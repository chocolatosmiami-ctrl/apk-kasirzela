/// A price change is recoverable and must stop before any receipt is saved.
class CheckoutTotalChanged implements Exception {
  final double previous, current;
  const CheckoutTotalChanged(this.previous, this.current);
  @override
  String toString() =>
      'Total pembayaran berubah dari $previous menjadi $current. Periksa ulang sebelum membayar.';
}

void requireUnchangedCheckoutTotal(double current, double? expected) {
  if (!current.isFinite ||
      current < 0 ||
      expected != null && (!expected.isFinite || expected < 0))
    throw StateError('Total pembayaran tidak valid.');
  if (expected != null && (current - expected).abs() > .01)
    throw CheckoutTotalChanged(expected, current);
}
