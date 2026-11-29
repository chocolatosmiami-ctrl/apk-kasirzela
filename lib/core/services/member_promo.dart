/// A server-verified offer; elapsed time is monotonic and cannot be extended by
/// changing the phone clock. The member is reverified before payment.
class MemberPromoOffer {
  final double percent;
  final Duration validFor;
  final Stopwatch _age = Stopwatch()..start();
  MemberPromoOffer._(this.percent, this.validFor);
  factory MemberPromoOffer.fromServer(dynamic value) {
    if (value is! Map) return MemberPromoOffer._(0, Duration.zero);
    final percent = (value['percent'] as num?)?.toDouble() ?? 0;
    final now = DateTime.tryParse(value['server_now']?.toString() ?? '');
    final end = DateTime.tryParse(value['valid_until']?.toString() ?? '');
    if (!percent.isFinite ||
        percent <= 0 ||
        percent > 100 ||
        now == null ||
        end == null ||
        !end.isAfter(now)) {
      return MemberPromoOffer._(0, Duration.zero);
    }
    // Require a fresh verification within 5 minutes even for long campaigns.
    final left = end.difference(now);
    return MemberPromoOffer._(percent,
        left < const Duration(minutes: 5) ? left : const Duration(minutes: 5));
  }
  double get activePercent => _age.elapsed < validFor ? percent : 0;
}

/// Use the greater total discount; never add a member offer on top of other
/// discounts. Called before tax and flat service charges.
double memberPromoTopUp(
    double subtotal, double existingDiscount, double percent) {
  if (!subtotal.isFinite ||
      !existingDiscount.isFinite ||
      !percent.isFinite ||
      subtotal <= 0 ||
      percent <= 0 ||
      percent > 100) return 0;
  final candidate = (subtotal * percent / 100).roundToDouble();
  return (candidate - existingDiscount).clamp(0.0, subtotal).toDouble();
}
