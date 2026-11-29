Set<String> takeawayActions(Map<String, dynamic> order) {
  final state = order['state'], print = order['print_state'];
  final direct = order['flow'] == 'order_first';
  final actions = <String>{};
  if (order['proof_id'] != null) actions.add('proof');
  if (state == 'awaiting_cash') actions.add('cash');
  if (state == 'pending_cashier') actions.add('confirm');
  if (state == 'payment_review' && order['paid_at'] != null)
    actions.add('resume');
  if (state == 'paid' || direct && state == 'submitted') actions.add('process');
  if (state == 'paid' || state == 'preparing' || direct && state == 'submitted')
    actions.add('ready');
  if (state == 'ready') actions.add('collect');
  final settled = direct
      ? order['queue_number'] != null &&
          ['submitted', 'preparing', 'ready', 'collected'].contains(state)
      : order['paid_at'] != null &&
          ['paid', 'preparing', 'ready', 'collected'].contains(state);
  if (settled && print == 'pending') actions.add('print');
  if (settled && ['confirmed', 'uncertain', 'sent'].contains(print))
    actions.add('copy');
  return actions;
}
