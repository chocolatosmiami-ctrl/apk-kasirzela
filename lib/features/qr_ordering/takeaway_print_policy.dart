// Printing a submitted takeaway does not require payment or settlement.
List<String> takeawayPrintKinds(Map<String, dynamic> order,
    {required bool customer, required bool kitchen}) {
  final eligible = order['flow'] == 'order_first'
      ? order['queue_number'] != null &&
          ['submitted', 'preparing', 'ready', 'collected']
              .contains(order['state'])
      : order['paid_at'] != null;
  if (!eligible) return const [];
  return [
    if (kitchen && order['print_state'] == 'pending') 'kitchen',
    if (customer && order['customer_print_state'] == 'pending') 'customer',
  ];
}
