import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../config/supabase_config.dart';
import '../database/database_helper.dart';
import '../../features/orders/data/models/order_models.dart';

/// Online-only payment. Persist the exact request before sending it so a lost
/// response can be retried without creating another sale or spending twice.
class MemberRedemption {
  static bool _busy = false;
  static String key(String account, String branch) =>
      'member-payment:$account:$branch';
  static Future<bool> hasPending(String account, String branch) async =>
      (await SharedPreferences.getInstance()).containsKey(key(account, branch));

  static Future<OrderModel> pay(Map<String, dynamic> proposed) async {
    if (_busy) throw StateError('Pembayaran masih diproses.');
    _busy = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      final account = proposed['account_id'] as String;
      final branch = proposed['branch_id'] as String;
      final storageKey = key(account, branch);
      final pending = prefs.getString(storageKey);
      final payload = pending == null
          ? proposed
          : Map<String, dynamic>.from(jsonDecode(pending) as Map);
      if (pending != null && proposed['order_number'] != null &&
          proposed['order_number'] != payload['order_number']) {
        throw StateError('Ada pembayaran poin tertunda. Gunakan Pulihkan pembayaran sebelum membuat transaksi baru.');
      }
      if (SupabaseConfig.client.auth.currentUser?.id != account ||
          payload['account_id'] != account ||
          payload['branch_id'] != branch) {
        throw StateError('Login kembali dengan akun pembuat transaksi.');
      }
      if (pending == null &&
          !await prefs.setString(storageKey, jsonEncode(payload))) {
        throw StateError('Permintaan pembayaran belum tersimpan.');
      }
      dynamic result;
      try {
        result = await SupabaseConfig.client.rpc('zela_member_sync_food_order',
            params: {
              'p_payload': payload
            }).timeout(const Duration(seconds: 20));
      } on PostgrestException catch (e) {
        // Only definitive database rejections can release a stored intent.
        // Transport/gateway errors may arrive after the transaction committed.
        if (['22023', '42501', '23514', '23505'].contains(e.code)) {
          await prefs.remove(storageKey);
        }
        rethrow;
      }
      if (result is! Map ||
          result['success'] != true ||
          result['stock_applied'] != true ||
          result['member_linked'] != true) {
        throw StateError(
            'Status pembayaran belum terkonfirmasi. Coba pulihkan pembayaran ini; jangan buat transaksi pengganti.');
      }
      final db = DatabaseHelper.instance;
      final rawItems = (payload['items'] as List).cast<Map>();
      final order = <String, dynamic>{
        'order_number': payload['order_number'],
        'cashier_id': account,
        'branch_id': branch,
        'order_type': payload['order_type'],
        'status': 'paid',
        'subtotal': payload['subtotal'],
        'discount_type': 'nominal',
        'discount_value': payload['discount'],
        'discount_amount': payload['discount'],
        'tax_percent': 0,
        'tax_amount': payload['tax'],
        'service_charge_amount': payload['service_charge_amount'],
        'total': payload['total'],
        'payment_method': payload['payment_method'],
        'paid_amount': payload['paid_amount'],
        'change_amount': payload['change_amount'],
        'note': payload['notes'],
        'created_at': payload['created_at'],
        'updated_at': payload['created_at'],
        'synced': 1,
      };
      int localId = 0;
      await db.runTransaction((txn) async {
        final existing = await txn.query('orders',
            where: 'order_number = ? AND branch_id = ?',
            whereArgs: [payload['order_number'], branch]);
        if (existing.isNotEmpty) {
          localId = existing.single['id'] as int;
          return;
        }
        localId = await txn.insert('orders', order);
        for (final item in rawItems) {
          await txn.insert('order_items', {
            'order_id': localId,
            'menu_item_id': item['local_menu_id'] ?? 0,
            'name': item['item_name'],
            'qty': (item['quantity'] as num).toInt(),
            'qty_real': item['quantity'],
            'unit': item['unit'],
            'price': item['price'],
            'subtotal': item['subtotal'],
            'note': item['note'],
          });
          if (item['has_stock'] == true && item['local_menu_id'] != null) {
            await txn.rawUpdate('UPDATE menu_items SET stock = MAX(0, stock - ?) WHERE id = ? AND (branch_id = ? OR branch_id IS NULL)', [item['quantity'], item['local_menu_id'], branch]);
          }
        }
      });
      // Keep intent if local mirroring fails; the next attempt uses the same key.
      await prefs.remove(storageKey);
      return OrderModel.fromMap({
        ...order,
        'id': localId,
        'member_name': payload['member_name'],
        'member_number': payload['member_number']
      },
          items: rawItems
              .map((i) => OrderItemModel.fromMap({
                    'order_id': localId,
                    'menu_item_id': i['local_menu_id'] ?? 0,
                    'name': i['item_name'],
                    'qty': i['quantity'],
                    'qty_real': i['quantity'],
                    'unit': i['unit'],
                    'price': i['price'],
                    'subtotal': i['subtotal'],
                    'note': i['note'],
                  }))
              .toList());
    } finally {
      _busy = false;
    }
  }
}

int redeemablePoints(num balance, num total, num value, int minimum, num cap) {
  if (balance < minimum || total <= 0 || value <= 0 || cap <= 0 || cap > 100)
    return 0;
  final available = balance.floor();
  final limit = (total * cap / 100 / value).floor();
  final result = available < limit ? available : limit;
  return result >= minimum ? result : 0;
}
