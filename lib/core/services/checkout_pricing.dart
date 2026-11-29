import 'member_promo.dart';

/// Nearest multiple, with an exact halfway value rounded down.
double roundCheckoutAmount(double amount, int step) {
  if (step <= 0) return amount;
  final lower = (amount / step).floor() * step.toDouble();
  return amount - lower <= step / 2 ? lower : lower + step;
}

/// One immutable price calculation for the ledger and all receipt formats.
class CheckoutPricing {
  final double subtotal, discount, tax, service, total, memberPercent;
  final bool usesMemberPromo;
  final bool usesCoupon;
  const CheckoutPricing._(this.subtotal, this.discount, this.tax, this.service,
      this.total, this.memberPercent, this.usesMemberPromo, this.usesCoupon);
  factory CheckoutPricing.calculate(
      {required double subtotal,
      required double existingDiscount,
      required double memberPercent,
      required double taxPercent,
      required double service,
      int rounding = 0,
      double couponDiscount = 0}) {
    if (!couponDiscount.isFinite ||
        couponDiscount < 0 ||
        couponDiscount > 0 && memberPercent > 0)
      throw StateError(
          'Diskon kode promo tidak valid atau digabung dengan Promo Member.');
    final topUp = memberPromoTopUp(subtotal, existingDiscount, memberPercent);
    final discount = (existingDiscount + topUp + couponDiscount)
        .clamp(0.0, subtotal)
        .toDouble();
    final tax = (subtotal - discount) * taxPercent / 100;
    var total = subtotal - discount + tax + service;
    total = roundCheckoutAmount(total, rounding);
    return CheckoutPricing._(subtotal, discount, tax, service, total,
        memberPercent, topUp > 0, couponDiscount > 0);
  }
}

/// Validated terms from the authenticated owner/branch-scoped promo lookup.
double couponDiscountFor(Map<String, dynamic> row, double base, String day) {
  if (row['is_active'] != true) throw StateError('Kode promo tidak aktif.');
  final start = row['berlaku_dari']?.toString(),
      end = row['berlaku_sampai']?.toString();
  if (start != null && day.compareTo(start.substring(0, 10)) < 0 ||
      end != null && day.compareTo(end.substring(0, 10)) > 0)
    throw StateError('Kode promo di luar masa berlaku.');
  final minimum = (row['min_transaksi'] as num?)?.toDouble() ?? 0;
  if (!base.isFinite || base < minimum)
    throw StateError('Minimum transaksi kode promo belum terpenuhi.');
  final quota = (row['kuota'] as num?)?.toDouble(),
      used = (row['terpakai'] as num?)?.toDouble() ?? 0;
  if (quota != null && used >= quota)
    throw StateError('Kuota kode promo habis.');
  final value = (row['nilai'] as num?)?.toDouble() ?? 0,
      cap = (row['max_diskon'] as num?)?.toDouble() ?? 0;
  if (!value.isFinite || value <= 0 || !cap.isFinite || cap < 0)
    throw StateError('Nilai kode promo tidak valid.');
  if (row['tipe'] != 'persen' && row['tipe'] != 'nominal')
    throw StateError('Tipe kode promo tidak valid.');
  if (row['tipe'] == 'persen' && value > 100)
    throw StateError('Persentase kode promo tidak valid.');
  var amount =
      row['tipe'] == 'persen' ? (base * value / 100).roundToDouble() : value;
  if (cap > 0) amount = amount.clamp(0, cap).toDouble();
  return amount.clamp(0.0, base).toDouble();
}
