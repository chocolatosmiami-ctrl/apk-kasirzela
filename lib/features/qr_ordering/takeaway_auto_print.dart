import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../core/config/supabase_config.dart';
import '../../core/utils/app_constants.dart';
import '../cashier/data/services/printer_service.dart';
import 'qr_order_service.dart';
import 'takeaway_print_policy.dart';

class TakeawayAutoPrint {
  TakeawayAutoPrint._();
  static final instance = TakeawayAutoPrint._();
  final api = QrOrderService(path: '/api/takeaway/staff');
  final error = ValueNotifier<String?>(null);
  bool _busy = false;
  DateTime? _retryAfter;
  bool _connectionError = false;

  Future<bool> _sameScope(String? account, String? branch) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    return account != null &&
        SupabaseConfig.client.auth.currentUser?.id == account &&
        prefs.getString(AppConstants.keyBranchId) == branch;
  }

  Future<void> poll() async {
    if (_busy || (_retryAfter != null && DateTime.now().isBefore(_retryAfter!)))
      return;
    _busy = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.reload();
      final account = SupabaseConfig.client.auth.currentUser?.id;
      final branch = prefs.getString(AppConstants.keyBranchId);
      if (account == null || branch == null || branch.isEmpty) return;
      final fallback = prefs.getBool('takeaway_auto_print_$branch') ?? false;
      final customer = prefs.getBool('auto_print_customer') ?? fallback;
      final kitchen = prefs.getBool('auto_print_kitchen') ?? fallback;
      if (!customer && !kitchen) return;
      final data = await api.call('list', {'device_id': await api.deviceId()});
      if (data['this_device_assigned'] != true ||
          !await _sameScope(account, branch)) return;
      if (_connectionError) {
        error.value = null;
        _connectionError = false;
      }
      _retryAfter = null;
      final orders = (data['orders'] as List).reversed;
      final handled = <String>{};
      final failures = <String>[];
      for (final raw in orders) {
        final order = Map<String, dynamic>.from(raw as Map);
        final kinds =
            takeawayPrintKinds(order, customer: customer, kitchen: kitchen)
                .where((kind) => !handled.contains(kind));
        for (final kind in kinds) {
          if (!await _sameScope(account, branch)) return;
          handled.add(kind);
          try {
            await _print(order, kind: kind);
          } catch (e) {
            failures
                .add('Cetak ${kind == 'customer' ? 'pelanggan' : 'dapur'}: $e');
          }
        }
        if (handled.length == (customer ? 1 : 0) + (kitchen ? 1 : 0)) break;
      }
      if (handled.isNotEmpty)
        error.value = failures.isEmpty ? null : failures.join('\n');
    } catch (e) {
      _connectionError = true;
      _retryAfter = DateTime.now().add(const Duration(seconds: 30));
      error.value = e is TimeoutException
          ? 'Koneksi pesanan takeaway melewati batas waktu. Akan dicoba lagi otomatis; periksa koneksi internet.'
          : 'Pesanan takeaway belum tersinkron: ${e is StateError ? e.message : e}';
    } finally {
      _busy = false;
    }
  }

  Future<void> manual(Map<String, dynamic> order,
      {required String kind, bool copy = false}) async {
    if (_busy)
      throw StateError('Printer sedang memproses pesanan. Coba lagi sebentar.');
    _busy = true;
    try {
      await _print(order, kind: kind, copy: copy);
      error.value = null;
    } finally {
      _busy = false;
    }
  }

  Future<void> _print(Map<String, dynamic> order,
      {required String kind, bool copy = false}) async {
    final printer = PrinterService.instance;
    final target = kind == 'customer'
        ? await printer.getSavedPrinter()
        : await printer.getSavedKitchenPrinter() ??
            await printer.getSavedPrinter();
    if (target == null)
      throw StateError('Pilih printer $kind di Pengaturan Printer.');
    final attempt = qrAttemptId(), device = await api.deviceId();
    final ticket = await api.call(copy ? 'copy_print' : 'claim_print', {
      'order_id': order['id'],
      'device_id': device,
      'attempt_id': attempt,
      'print_kind': kind,
    });
    var sent = false;
    try {
      sent = await printer.printTakeawayTicket(ticket) == PrintResult.success;
      if (!sent)
        throw StateError(
            'Printer belum mencetak. Periksa Bluetooth dan kertas, lalu gunakan salinan.');
    } finally {
      await api.call('finish_print', {
        'order_id': order['id'],
        'device_id': device,
        'attempt_id': attempt,
        'print_kind': kind,
        'paper_confirmed': false,
        'transport_sent': sent,
      });
    }
  }
}
