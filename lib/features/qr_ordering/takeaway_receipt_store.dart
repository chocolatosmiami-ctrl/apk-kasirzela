import 'package:shared_preferences/shared_preferences.dart';
import '../../core/config/supabase_config.dart';
import '../../core/database/database_helper.dart';
import '../../core/utils/app_constants.dart';

// Cache server-acknowledged sales for the existing local report/shift queries.
// This never submits another sale, deducts stock, or creates an outbox entry.
Future<void> storeTakeawayReceipt(Map<String, dynamic> receipt) async {
  final prefs = await SharedPreferences.getInstance();
  final account = SupabaseConfig.client.auth.currentUser?.id;
  final branch = prefs.getString(AppConstants.keyBranchId);
  if (account == null ||
      receipt['account_id'] != account ||
      receipt['branch_id'] != branch) return;
  final number = receipt['order_number']?.toString() ?? '';
  if (!number.startsWith('TA-') ||
      receipt['id'] == null ||
      !['cash', 'qris'].contains(receipt['payment_method'])) {
    throw StateError(
        'Data transaksi takeaway belum lengkap. Muat ulang pesanan.');
  }
  final created = DateTime.parse(receipt['created_at'].toString())
      .toLocal()
      .toIso8601String();
  final db = await DatabaseHelper.instance.database;
  await db.transaction((tx) async {
    final existing = await tx.query('orders',
        where: 'order_number = ?', whereArgs: [number], limit: 1);
    if (existing.isNotEmpty) {
      final row = existing.first;
      if (row['synced'] != 1 ||
          row['branch_id'] != branch ||
          row['payment_method'] != receipt['payment_method'] ||
          (row['total'] as num).toDouble() !=
              (receipt['total'] as num).toDouble()) {
        throw StateError(
            'Transaksi takeaway berbeda dengan catatan lokal. Hubungi admin.');
      }
      return;
    }
    final id = await tx.insert('orders', {
      'order_number': number,
      'order_type': 'takeaway',
      'status': 'paid',
      'subtotal': receipt['subtotal'],
      'discount_amount': receipt['discount'],
      'tax_amount': receipt['tax'],
      'service_charge_amount': receipt['service_charge_amount'],
      'total': receipt['total'],
      'payment_method': receipt['payment_method'],
      'paid_amount': receipt['paid_amount'],
      'change_amount': receipt['change_amount'],
      'cashier_id': account,
      'cashier_name': receipt['cashier_name'],
      'branch_id': branch,
      'synced': 1,
      'daily_seq': receipt['daily_seq'],
      'note': receipt['notes'],
      'created_at': created,
      'updated_at': created,
    });
    for (final raw in receipt['items'] as List) {
      final item = Map<String, dynamic>.from(raw as Map);
      final quantity = (item['quantity'] as num).toDouble();
      await tx.insert('order_items', {
        'order_id': id,
        'menu_item_id': 0,
        'name': item['item_name'],
        'price': item['price'],
        'qty': quantity,
        'qty_real': quantity,
        'subtotal': quantity * (item['price'] as num).toDouble(),
        'note': item['note'],
      });
    }
    await prefs.reload();
    if (SupabaseConfig.client.auth.currentUser?.id != account ||
        prefs.getString(AppConstants.keyBranchId) != branch) {
      throw StateError('Akun atau cabang berubah. Muat ulang pesanan.');
    }
  });
}
