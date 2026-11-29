import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:qr/qr.dart';
import '../../core/theme/app_theme.dart';
import '../cashier/data/services/printer_service.dart';
import '../cashier/presentation/providers/cashier_provider.dart';
import '../cashier/presentation/screens/cashier_screen.dart';
import '../orders/data/models/order_models.dart';
import '../../core/services/offline_order_sync_service.dart';
import '../../core/services/receipt_sync_state.dart';
import 'qr_order_service.dart';
import '../auth/presentation/providers/auth_provider.dart';
import 'takeaway_screen.dart';

class QrOrdersScreen extends StatefulWidget {
  const QrOrdersScreen({super.key});
  @override
  State<QrOrdersScreen> createState() => _QrOrdersScreenState();
}

class _QrOrdersScreenState extends State<QrOrdersScreen>
    with WidgetsBindingObserver {
  final api = QrOrderService();
  Timer? timer;
  Map<String, dynamic>? data;
  String? error;
  bool working = false, loading = false, foreground = true;
  Set<String> pending = {};
  String? selectedTableId;
  final Map<String, DateTime> lastRecovery = {};
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    load();
    timer = Timer.periodic(const Duration(seconds: 8), (_) {
      if (foreground &&
          !working &&
          (ModalRoute.of(context)?.isCurrent ?? false)) load();
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    foreground = state == AppLifecycleState.resumed;
    if (foreground) load();
  }

  @override
  void dispose() {
    timer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  Future<void> load() async {
    if (loading || !mounted) return;
    loading = true;
    try {
      var result = await api.call('list');
      // Only retry an existing locally recorded payment; never create a payment.
      var recovered = false;
      for (final table in (result['tables'] as List)) {
        if (table['state'] != 'closing' || table['visit_id'] == null) continue;
        final visit = table['visit_id'].toString();
        final last = lastRecovery[visit];
        if (last != null && DateTime.now().difference(last).inSeconds < 60)
          continue;
        lastRecovery[visit] = DateTime.now();
        try {
          final status =
              await OfflineOrderSyncService.instance.syncQrVisit(visit);
          recovered = recovered || status['confirmed'] == true;
        } catch (_) {
          // Keep the session visible and retain the manual retry button.
        }
        if (!mounted) return;
      }
      if (recovered) result = await api.call('list');
      if (!mounted) return;
      final ids = (result['orders'] as List)
          .where((o) => o['state'] == 'pending')
          .map((o) => o['id'].toString())
          .toSet();
      if (ids.difference(pending).isNotEmpty)
        SystemSound.play(SystemSoundType.alert);
      setState(() {
        data = result;
        error = null;
        pending = ids;
      });
    } catch (e) {
      if (mounted)
        setState(() {
          data = null;
          pending = {};
          error = e.toString();
        });
    } finally {
      loading = false;
    }
  }

  Future<void> run(Future<void> Function() task) async {
    if (working) return;
    setState(() => working = true);
    try {
      await task();
    } catch (e) {
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content:
                Text(e is StateError ? e.message.toString() : e.toString())));
    } finally {
      if (mounted) setState(() => working = false);
      if (mounted) await load();
    }
  }

  Future<void> manualClose(Map table) async {
    final role = context.read<AuthProvider>().userRole;
    if (!['owner', 'admin', 'superadmin', 'manajer'].contains(role)) {
      throw StateError(
          'Hanya owner, admin, atau manajer yang dapat menutup manual.');
    }
    final fresh = await api.call('list');
    final stillActive = (fresh['tables'] as List).any(
        (t) => t['id'] == table['id'] && t['visit_id'] == table['visit_id']);
    if (!stillActive) throw StateError('Sesi meja berubah. Muat ulang dahulu.');
    final batches = (fresh['orders'] as List)
        .where((b) => b['visit_id'] == table['visit_id'])
        .map((b) => <String, dynamic>{
              'id': b['id'],
              'state': b['state'],
              'items': b['items']
            })
        .toList()
      ..sort((a, b) => a['id'].toString().compareTo(b['id'].toString()));
    if (batches.any((b) => b['state'] == 'pending')) {
      throw StateError(
          'Masih ada kiriman menunggu konfirmasi. Terima atau tolak dahulu.');
    }
    if (!mounted) return;
    var confirmed = false;
    final yes = await showDialog<bool>(
        context: context,
        builder: (ctx) => StatefulBuilder(
            builder: (ctx, update) => AlertDialog(
                  scrollable: true,
                  title: Text('Hapus sesi ${table['name']}?'),
                  content: Column(mainAxisSize: MainAxisSize.min, children: [
                    const Text(
                        'Sesi dan kirimannya akan keluar dari daftar aktif. Riwayat transaksi tetap disimpan. Gunakan hanya jika pembayaran sudah dicatat manual; tidak ada pembayaran atau pemotongan stok baru.'),
                    const SizedBox(height: 12),
                    CheckboxListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text(
                            'Pembayaran sudah dicatat manual dan sesi ini boleh ditutup.'),
                        value: confirmed,
                        onChanged: (value) =>
                            update(() => confirmed = value == true)),
                  ]),
                  actions: [
                    TextButton(
                        onPressed: () => Navigator.pop(ctx, false),
                        child: const Text('Batal')),
                    FilledButton(
                        onPressed:
                            confirmed ? () => Navigator.pop(ctx, true) : null,
                        child: const Text('Lanjutkan'))
                  ],
                )));
    if (yes != true || !mounted) return;
    final value = await reason('Alasan hapus / tutup manual (5–240 karakter)');
    if (value == null) return;
    if (value.trim().length < 5 || value.trim().length > 240) {
      throw StateError('Isi alasan sepanjang 5–240 karakter.');
    }
    final result = await api.manualClose(
        table['visit_id'].toString(), batches, value.trim());
    if (result['closed'] != true)
      throw StateError('Penutupan belum dikonfirmasi. Muat ulang.');
    if (mounted)
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Sesi ditutup. Riwayat transaksi tetap tersimpan.')));
  }

  Future<void> moveTable(Map table) async {
    if (table['state'] != 'open')
      throw StateError('Selesaikan proses tagihan terlebih dahulu.');
    final fresh = await api.call('list');
    final targets = (fresh['tables'] as List)
        .where((t) => t['id'] != table['id'] && t['visit_id'] == null)
        .toList();
    if (!mounted) return;
    if (targets.isEmpty) throw StateError('Belum ada meja tujuan kosong.');
    final target = await showDialog<Map>(
        context: context,
        builder: (ctx) => SimpleDialog(
              title: Text('Pindah dari ${table['name']}'),
              children: [
                for (final t in targets)
                  SimpleDialogOption(
                      onPressed: () => Navigator.pop(ctx, t),
                      child: Text(t['name'].toString()))
              ],
            ));
    if (target == null || !mounted) return;
    final yes = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
              title: Text('${table['name']} → ${target['name']}'),
              content: const Text(
                  'Semua kiriman dan tagihan kunjungan ikut pindah. Meja tujuan harus kosong. Beri tahu dapur bahwa nomor meja berubah.'),
              actions: [
                TextButton(
                    onPressed: () => Navigator.pop(ctx, false),
                    child: const Text('Batal')),
                FilledButton(
                    onPressed: () => Navigator.pop(ctx, true),
                    child: const Text('Pindahkan'))
              ],
            ));
    if (yes != true) return;
    final result = await api.change('move', table['visit_id'].toString(),
        {'source_table_id': table['id'], 'target_table_id': target['id']});
    if (mounted)
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(
              'Pesanan dipindahkan: ${result['from']} → ${result['to']}')));
  }

  Future<void> editBatch(Map batch) async {
    final table = (data?['tables'] as List)
        .firstWhere((t) => t['visit_id'] == batch['visit_id']);
    if (table['state'] != 'open')
      throw StateError('Tagihan sudah diproses; pesanan tidak dapat diedit.');
    final available =
        await api.change('catalog', batch['visit_id'].toString(), {});
    final menus = (available['menu'] as List).cast<Map>();
    final draft = (batch['items'] as List)
        .map((i) => Map<String, dynamic>.from(i as Map))
        .toList();
    if (!mounted) return;
    final result = await showModalBottomSheet<List<Map<String, dynamic>>>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (ctx) => StatefulBuilder(
          builder: (ctx, update) => Padding(
                padding: EdgeInsets.only(
                    bottom: MediaQuery.of(ctx).viewInsets.bottom),
                child: SizedBox(
                    height: (MediaQuery.of(ctx).size.height -
                            MediaQuery.of(ctx).viewInsets.bottom) *
                        .9,
                    child: Column(children: [
                      Padding(
                          padding: const EdgeInsets.all(16),
                          child: Text('Edit pesanan · ${table['name']}',
                              style: Theme.of(ctx).textTheme.titleLarge)),
                      const Padding(
                          padding: EdgeInsets.symmetric(horizontal: 16),
                          child: Text(
                              'Perubahan diperiksa ulang stoknya. Pesanan diterima akan diganti revisi; tiket lama dibatalkan untuk dapur.')),
                      Expanded(
                          child: ListView(
                              padding: const EdgeInsets.all(16),
                              children: [
                            for (final item in draft)
                              Card(
                                  child: Padding(
                                      padding: const EdgeInsets.all(12),
                                      child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Text(item['item_name'].toString(),
                                                style: const TextStyle(
                                                    fontWeight:
                                                        FontWeight.bold)),
                                            Row(children: [
                                              IconButton(
                                                  onPressed: () => update(() {
                                                        if ((item['quantity']
                                                                as num) >
                                                            1)
                                                          item['quantity'] =
                                                              (item['quantity']
                                                                          as num)
                                                                      .toInt() -
                                                                  1;
                                                      }),
                                                  icon:
                                                      const Icon(Icons.remove)),
                                              Text('${item['quantity']}'),
                                              IconButton(
                                                  onPressed: () => update(() {
                                                        if ((item['quantity']
                                                                as num) <
                                                            50)
                                                          item['quantity'] =
                                                              (item['quantity']
                                                                          as num)
                                                                      .toInt() +
                                                                  1;
                                                      }),
                                                  icon: const Icon(Icons.add)),
                                              const Spacer(),
                                              IconButton(
                                                  onPressed: draft.length > 1
                                                      ? () => update(() =>
                                                          draft.remove(item))
                                                      : null,
                                                  icon: const Icon(
                                                      Icons.delete_outline))
                                            ]),
                                            TextFormField(
                                                key: ValueKey(item['menu_id']),
                                                initialValue:
                                                    item['note']?.toString() ??
                                                        '',
                                                maxLength: 240,
                                                decoration:
                                                    const InputDecoration(
                                                        labelText:
                                                            'Catatan menu'),
                                                onChanged: (v) =>
                                                    item['note'] = v),
                                          ]))),
                            OutlinedButton.icon(
                                icon: const Icon(Icons.add),
                                label: const Text('Tambah menu'),
                                onPressed: () async {
                                  final picked = await showDialog<Map>(
                                      context: ctx,
                                      builder: (pick) => SimpleDialog(
                                              title: const Text('Pilih menu'),
                                              children: [
                                                for (final menu in menus)
                                                  SimpleDialogOption(
                                                      onPressed: () =>
                                                          Navigator.pop(
                                                              pick, menu),
                                                      child: Text(menu['name']
                                                          .toString()))
                                              ]));
                                  if (picked == null) return;
                                  update(() {
                                    final existing = draft.where(
                                        (i) => i['menu_id'] == picked['id']);
                                    if (existing.isNotEmpty) {
                                      if ((existing.first['quantity'] as num) <
                                          50)
                                        existing.first['quantity'] =
                                            (existing.first['quantity'] as num)
                                                    .toInt() +
                                                1;
                                    } else {
                                      draft.add({
                                        'menu_id': picked['id'],
                                        'item_name': picked['name'],
                                        'quantity': 1,
                                        'note': ''
                                      });
                                    }
                                  });
                                }),
                          ])),
                      Padding(
                          padding: const EdgeInsets.all(16),
                          child: Row(children: [
                            TextButton(
                                onPressed: () => Navigator.pop(ctx),
                                child: const Text('Batal')),
                            const Spacer(),
                            FilledButton(
                                onPressed: () => Navigator.pop(ctx, draft),
                                child: Text(batch['state'] == 'accepted'
                                    ? 'Simpan revisi & cetak'
                                    : 'Simpan perubahan'))
                          ])),
                    ])),
              )),
    );
    if (result == null) return;
    final saved = await api.change('edit', batch['visit_id'].toString(), {
      'batch_id': batch['id'],
      'expected_items': batch['items'],
      'items': result
          .map((i) => {
                'menu_id': i['menu_id'],
                'quantity': i['quantity'],
                'note': i['note'] ?? ''
              })
          .toList()
    });
    await load();
    if (saved['cancel_batch_id'] != null) {
      await printBatch({'id': saved['cancel_batch_id']});
      await printBatch({'id': saved['batch_id']});
    }
  }

  Future<String?> reason(String title) async {
    final controller = TextEditingController();
    final value = await showDialog<String>(
        context: context,
        builder: (ctx) => AlertDialog(
                scrollable: true,
                title: Text(title),
                content: TextField(
                    controller: controller,
                    maxLength: 200,
                    decoration: const InputDecoration(
                        labelText: 'Alasan untuk pelanggan')),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(ctx),
                      child: const Text('Kembali')),
                  FilledButton(
                      onPressed: () {
                        if (controller.text.trim().isNotEmpty)
                          Navigator.pop(ctx, controller.text.trim());
                      },
                      child: const Text('Konfirmasi'))
                ]));
    controller.dispose();
    return value;
  }

  Future<void> printBatch(Map b) async {
    final attempt = qrAttemptId(),
        ticket = await api
            .call('begin_print', {'batch_id': b['id'], 'attempt_id': attempt});
    final stamp = DateTime.now().toIso8601String();
    final order = OrderModel(
        orderNumber: b['id'].toString(),
        tableNumber: ticket['table']?.toString(),
        createdAt: ticket['created_at']?.toString() ?? stamp,
        updatedAt: stamp,
        items: (ticket['items'] as List)
            .map((i) => OrderItemModel(
                orderId: 0,
                menuItemId: 0,
                name: i['item_name'].toString(),
                price: (i['price'] as num).toDouble(),
                qty: (i['quantity'] as num).toDouble(),
                subtotal: (i['price'] as num).toDouble() *
                    (i['quantity'] as num).toDouble(),
                note: i['note']?.toString()))
            .toList());
    final seq = ticket['sequence'] ?? 1;
    final title = ticket['cancelled'] == true
        ? 'BATALKAN KIRIMAN #$seq'
        : (ticket['reason']?.toString().startsWith('Revisi') ?? false)
            ? 'REVISI PESANAN QR #$seq'
            : seq == 1
                ? 'PESANAN QR #$seq'
                : 'TAMBAHAN #$seq';
    final result = await PrinterService.instance.printKitchenReceipt(order,
        heading: title,
        customerName: ticket['customer']?.toString(),
        isCopy: ticket['copy'] == true,
        allowCustomerPrinter: true,
        restoreCustomerPrinter: false,
        cancellationReason:
            ticket['cancelled'] == true ? ticket['reason']?.toString() : null);
    bool confirmed = false;
    if (result == PrintResult.success && mounted) {
      confirmed = await showDialog<bool>(
            context: context,
            barrierDismissible: false,
            builder: (ctx) => AlertDialog(
              title: const Text('Apakah tiket sudah keluar?'),
              content: const Text(
                  'Periksa kertas printer. Status berhasil hanya disimpan setelah tiket benar-benar keluar.'),
              actions: [
                TextButton(
                    onPressed: () => Navigator.pop(ctx, false),
                    child: const Text('Belum keluar')),
                FilledButton(
                    onPressed: () => Navigator.pop(ctx, true),
                    child: const Text('Sudah tercetak')),
              ],
            ),
          ) ??
          false;
    }
    try {
      await api.call('finish_print',
          {'batch_id': b['id'], 'attempt_id': attempt, 'success': confirmed});
    } catch (_) {
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text(
                'Status cetak belum tersimpan. Periksa kertas sebelum cetak ulang.')));
    }
    if (result == PrintResult.success && !confirmed) {
      throw StateError(
          'Tiket belum dikonfirmasi keluar. Pesanan tetap diterima. Periksa printer lalu gunakan Cetak tiket / salinan.');
    }
    if (result != PrintResult.success)
      throw StateError(
          'Pesanan tetap tersimpan. Cetak belum berhasil (${result.name}); periksa printer lalu cetak ulang bila diperlukan.');
  }

  Future<void> showQr(Map table) async {
    final result = await api.call('enable', {'table_id': table['id']});
    if (!mounted) return;
    await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
                scrollable: true,
                title: Text('QR ${table['name']}'),
                content: Column(mainAxisSize: MainAxisSize.min, children: [
                  SizedBox(
                      width: 260,
                      height: 260,
                      child: CustomPaint(
                          painter: _QrPainter(result['url'].toString()))),
                  const SizedBox(height: 16),
                  const Text(
                      'Pelanggan memindai QR ini dan mengirim pesanan. Kunjungan dibuat otomatis; pembayaran menutup kunjungan.'),
                  const SizedBox(height: 12),
                  SelectableText(result['url'].toString())
                ]),
                actions: [
                  TextButton(
                      onPressed: () {
                        Clipboard.setData(
                            ClipboardData(text: result['url'].toString()));
                      },
                      child: const Text('Salin tautan')),
                  TextButton(
                      onPressed: () => Navigator.pop(ctx),
                      child: const Text('Tutup'))
                ]));
  }

  Future<void> bill(Map table) async {
    if (await recoverPayment(table, allowMissing: true)) return;
    final cashier = context.read<CashierProvider>();
    if (cashier.cartItems.isNotEmpty &&
        cashier.qrBill?['visit_id'] != table['visit_id'])
      throw StateError(
          'Selesaikan atau simpan keranjang kasir yang sedang terbuka terlebih dahulu.');
    await OfflineOrderSyncService.instance.flush();
    final value = await api.call('bill',
        {'visit_id': table['visit_id'], 'device_id': await api.deviceId()});
    if (!mounted) return;
    await Navigator.push(context,
        MaterialPageRoute(builder: (_) => CashierScreen(qrBill: value)));
  }

  Future<bool> recoverPayment(Map table, {bool allowMissing = false}) async {
    final result = await OfflineOrderSyncService.instance
        .syncQrVisit(table['visit_id'].toString());
    if (result['found'] != true && allowMissing) return false;
    if (result['found'] != true || result['confirmed'] != true) {
      if (!mounted) return true;
      await showDialog<void>(
          context: context,
          builder: (ctx) => AlertDialog(
                scrollable: true,
                title: const Text('Meja belum selesai disinkronkan'),
                content: Text(result['found'] != true
                    ? 'Struk QR tidak ditemukan pada HP/akun ini. Gunakan HP dan akun yang menerima pembayaran, lalu tekan Sinkronkan pembayaran. Struk kertas tidak diperlukan jika data masih tersimpan. Jangan bayar ulang.'
                    : 'Pembayaran tersimpan di HP, tetapi server belum mengonfirmasi. Jangan gabungkan pelanggan baru atau bayar ulang.\n\n${result['last_error'] ?? 'Periksa koneksi lalu coba lagi. Buka Riwayat dan salin detail sinkronisasi jika tetap gagal.'}'),
                actions: [
                  if (result['found'] == true)
                    TextButton(
                        onPressed: () async {
                          await Clipboard.setData(ClipboardData(
                              text: ReceiptSyncState(result).report));
                        },
                        child: const Text('Salin detail')),
                  TextButton(
                      onPressed: () => Navigator.pop(ctx),
                      child: const Text('Tutup'))
                ],
              ));
      return true;
    }
    final fresh = await api.call('list');
    if ((fresh['tables'] as List)
        .any((t) => t['visit_id'] == table['visit_id'])) {
      throw StateError(
          'Struk sudah dikirim tetapi kunjungan belum ditutup server. Salin detail sinkronisasi di Riwayat; jangan bayar ulang.');
    }
    if (mounted)
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content:
              Text('Pembayaran tersinkron. Kunjungan lama sudah selesai.')));
    return true;
  }

  Future<void> batchAction(Map batch, String action) async {
    final fresh = await api.call('list');
    final matches =
        (fresh['orders'] as List).where((o) => o['id'] == batch['id']).toList();
    if (matches.isEmpty)
      throw StateError('Pesanan sudah berubah. Muat ulang daftar.');
    final current = matches.first;
    final table = (fresh['tables'] as List)
        .firstWhere((t) => t['visit_id'] == current['visit_id']);
    if (table['state'] != 'open')
      throw StateError(
          'Meja sedang dalam proses pembayaran. Sinkronkan atau selesaikan pembayaran dahulu.');
    final expected = action == 'cancel' ? 'accepted' : 'pending';
    if (current['state'] != expected)
      throw StateError('Status pesanan sudah berubah. Muat ulang daftar.');
    if (action == 'accept') {
      await api.call('accept', {'batch_id': current['id']});
      await printBatch(current);
      return;
    }
    if (!mounted) return;
    final value = await reason(
        action == 'reject' ? 'Tolak pesanan' : 'Batalkan dan beri tahu dapur');
    if (value == null) return;
    await api.call(action, {'batch_id': current['id'], 'reason': value});
    if (action == 'cancel') await printBatch(current);
  }

  Widget statusBadge(String text, Color color) => Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
          color: color.withOpacity(.10),
          borderRadius: BorderRadius.circular(20)),
      child: Text(text,
          style: TextStyle(
              color: color, fontSize: 12, fontWeight: FontWeight.w600)));

  String tableStatus(Map table) => table['visit_id'] == null
      ? 'Kosong'
      : table['state'] == 'closing'
          ? 'Pembayaran'
          : 'Terisi';
  Color tableColor(Map table) => table['visit_id'] == null
      ? const Color(0xff62756e)
      : table['state'] == 'closing'
          ? const Color(0xff9a651b)
          : AppTheme.primary;

  Widget tableGrid(List tables, List orders) =>
      Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Container(
            width: double.infinity,
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
                color: AppTheme.primary,
                borderRadius: BorderRadius.circular(20)),
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Text('PESANAN DARI MEJA',
                  style: TextStyle(
                      color: Colors.white70,
                      fontSize: 11,
                      letterSpacing: 1.4,
                      fontWeight: FontWeight.w600)),
              const SizedBox(height: 8),
              const Text('Pilih meja',
                  style: TextStyle(
                      color: Colors.white,
                      fontSize: 26,
                      fontWeight: FontWeight.w800)),
              const SizedBox(height: 6),
              Text(
                  '${tables.where((t) => t['visit_id'] != null).length} meja terisi · ${pending.length} pesanan baru',
                  style: const TextStyle(color: Colors.white)),
              const SizedBox(height: 6),
              const Text('Ketuk kartu untuk melihat pesanan dan pembayaran.',
                  style: TextStyle(color: Colors.white70, fontSize: 12)),
            ])),
        const SizedBox(height: 20),
        if (tables.isEmpty && data != null)
          const Padding(
              padding: EdgeInsets.all(24),
              child: Text('Belum ada meja pada cabang ini.')),
        GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            itemCount: tables.length,
            gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                maxCrossAxisExtent: 230,
                mainAxisExtent: 214,
                crossAxisSpacing: 12,
                mainAxisSpacing: 12),
            itemBuilder: (ctx, index) {
              final table = tables[index];
              final active = orders
                  .where((o) =>
                      o['visit_id'] == table['visit_id'] &&
                      ['pending', 'accepted'].contains(o['state']))
                  .length;
              final waiting = orders
                  .where((o) =>
                      o['visit_id'] == table['visit_id'] &&
                      o['state'] == 'pending')
                  .length;
              final color = tableColor(table);
              return Material(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(18),
                  child: InkWell(
                      borderRadius: BorderRadius.circular(18),
                      onTap: working
                          ? null
                          : () => setState(
                              () => selectedTableId = table['id'].toString()),
                      child: Container(
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(
                              border: Border.all(color: color.withOpacity(.25)),
                              borderRadius: BorderRadius.circular(18)),
                          child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Container(
                                    padding: const EdgeInsets.all(12),
                                    decoration: BoxDecoration(
                                        color: color.withOpacity(.08),
                                        borderRadius:
                                            BorderRadius.circular(14)),
                                    child: Icon(Icons.table_restaurant_outlined,
                                        size: 34, color: color)),
                                const SizedBox(height: 10),
                                Text(table['name'].toString(),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                        fontSize: 18,
                                        fontWeight: FontWeight.w700)),
                                const SizedBox(height: 8),
                                statusBadge(tableStatus(table), color),
                                const SizedBox(height: 8),
                                Text(
                                    waiting > 0
                                        ? '$waiting pesanan baru'
                                        : active > 0
                                            ? '$active kiriman pesanan'
                                            : 'Ketuk untuk detail',
                                    maxLines: 1,
                                    style: TextStyle(
                                        fontSize: 12,
                                        color: waiting > 0
                                            ? AppTheme.primary
                                            : const Color(0xff62756e))),
                              ]))));
            }),
      ]);

  Widget batchCard(Map batch, {required bool editable}) {
    final state = batch['state'];
    final label = {
          'pending': 'Pesanan baru',
          'accepted': batch['print_success'] == true
              ? 'Diterima · sudah dicetak'
              : 'Diterima · periksa cetak',
          'rejected': 'Ditolak',
          'cancelled': 'Dibatalkan'
        }[state] ??
        state.toString();
    return Container(
        margin: const EdgeInsets.only(bottom: 12),
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: const Color(0xffdce6e0))),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text((batch['name'] ?? 'Pelanggan').toString(),
              style:
                  const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
          const SizedBox(height: 8),
          statusBadge(label,
              state == 'pending' ? const Color(0xff9a651b) : AppTheme.primary),
          if (batch['member_number'] != null)
            Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text('Member: ${batch['member_number']}',
                    style: const TextStyle(fontSize: 12))),
          const SizedBox(height: 12),
          for (final item in batch['items'] as List)
            Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SizedBox(
                          width: 36,
                          child: Text('${item['quantity']}×',
                              style: const TextStyle(
                                  fontWeight: FontWeight.w700))),
                      Expanded(
                          child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                            Text(item['item_name'].toString(),
                                style: const TextStyle(
                                    fontWeight: FontWeight.w600)),
                            if ((item['note'] ?? '').toString().isNotEmpty)
                              Text(item['note'].toString(),
                                  style: const TextStyle(
                                      color: Color(0xff62756e), fontSize: 13)),
                          ])),
                    ])),
          if (batch['reason'] != null)
            Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Text('Alasan: ${batch['reason']}',
                    style: const TextStyle(
                        color: Color(0xff62756e), fontSize: 12))),
          Wrap(spacing: 6, runSpacing: 6, children: [
            if (editable && ['pending', 'accepted'].contains(state))
              TextButton.icon(
                  onPressed: working ? null : () => run(() => editBatch(batch)),
                  icon: const Icon(Icons.edit_outlined),
                  label: const Text('Edit pesanan')),
            if (editable && state == 'pending') ...[
              FilledButton(
                  onPressed: working
                      ? null
                      : () => run(() => batchAction(batch, 'accept')),
                  child: const Text('Terima & cetak')),
              TextButton(
                  onPressed: working
                      ? null
                      : () => run(() => batchAction(batch, 'reject')),
                  child: const Text('Tolak')),
            ],
            if (['accepted', 'cancelled'].contains(state))
              OutlinedButton.icon(
                  onPressed:
                      working ? null : () => run(() => printBatch(batch)),
                  icon: const Icon(Icons.print_outlined, size: 18),
                  label: const Text('Cetak tiket / salinan')),
            if (editable && state == 'accepted')
              TextButton(
                  onPressed: working
                      ? null
                      : () => run(() => batchAction(batch, 'cancel')),
                  child: const Text('Batalkan & cetak')),
          ]),
        ]));
  }

  Widget tableDetail(Map table, List orders) {
    final batches =
        orders.where((o) => o['visit_id'] == table['visit_id']).toList();
    final active = batches
        .where((b) => ['pending', 'accepted'].contains(b['state']))
        .toList();
    final history = batches
        .where((b) => !['pending', 'accepted'].contains(b['state']))
        .toList();
    final canClose = ['owner', 'admin', 'superadmin', 'manajer']
        .contains(context.watch<AuthProvider>().userRole);
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Container(
          width: double.infinity,
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
              color: Colors.white, borderRadius: BorderRadius.circular(18)),
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Icon(Icons.table_restaurant_outlined,
                  size: 36, color: tableColor(table)),
              const SizedBox(width: 12),
              Expanded(
                  child: Text(table['name'].toString(),
                      style: const TextStyle(
                          fontSize: 26, fontWeight: FontWeight.w800))),
              statusBadge(tableStatus(table), tableColor(table))
            ]),
            const SizedBox(height: 16),
            Wrap(spacing: 8, runSpacing: 8, children: [
              OutlinedButton.icon(
                  onPressed: working ? null : () => run(() => showQr(table)),
                  icon: const Icon(Icons.qr_code),
                  label: const Text('QR meja')),
              if (table['visit_id'] != null) ...[
                if (table['state'] == 'closing')
                  FilledButton.icon(
                      onPressed: working
                          ? null
                          : () => run(() async {
                                await recoverPayment(table);
                              }),
                      icon: const Icon(Icons.sync),
                      label: const Text('Sinkronkan pembayaran')),
                if (table['state'] == 'open')
                  FilledButton.icon(
                      onPressed: working ? null : () => run(() => bill(table)),
                      icon: const Icon(Icons.payments_outlined),
                      label: const Text('Bayar di kasir')),
                OutlinedButton.icon(
                    onPressed: working || table['state'] != 'open'
                        ? null
                        : () => run(() => moveTable(table)),
                    icon: const Icon(Icons.swap_horiz),
                    label: const Text('Pindah meja')),
                OutlinedButton.icon(
                    onPressed: working || !canClose
                        ? null
                        : () => run(() => manualClose(table)),
                    icon: const Icon(Icons.delete_outline),
                    label: const Text('Hapus / tutup manual')),
                if (table['state'] == 'open' && batches.isEmpty)
                  TextButton(
                      onPressed: working
                          ? null
                          : () => run(() async {
                                await api.call('close_empty',
                                    {'visit_id': table['visit_id']});
                              }),
                      child: const Text('Batalkan kunjungan kosong')),
              ],
            ]),
            if (table['visit_id'] != null && !canClose)
              const Padding(
                  padding: EdgeInsets.only(top: 8),
                  child: Text(
                      'Hapus / tutup manual memerlukan owner, admin, atau manajer.',
                      style:
                          TextStyle(fontSize: 12, color: Color(0xff62756e)))),
            if (table['state'] == 'closing')
              const Padding(
                  padding: EdgeInsets.only(top: 12),
                  child: Text(
                      'Pembayaran sedang disinkronkan. Isi pesanan dikunci agar tagihan tidak berubah.',
                      style: TextStyle(color: Color(0xff9a651b)))),
          ])),
      const SizedBox(height: 20),
      Text('Pesanan (${active.length})',
          style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
      const SizedBox(height: 12),
      if (active.isEmpty)
        const Padding(
            padding: EdgeInsets.symmetric(vertical: 24),
            child: Text('Belum ada pesanan aktif di meja ini.')),
      for (final batch in active)
        batchCard(batch, editable: table['state'] == 'open'),
      if (history.isNotEmpty)
        ExpansionTile(
            tilePadding: EdgeInsets.zero,
            title: Text('Riwayat perubahan (${history.length})'),
            subtitle: const Text('Pesanan ditolak atau dibatalkan'),
            children: [
              for (final batch in history) batchCard(batch, editable: false)
            ]),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final tables = (data?['tables'] as List?) ?? [];
    final orders = (data?['orders'] as List?) ?? [];
    final selected =
        tables.where((t) => t['id'].toString() == selectedTableId).toList();
    final detail = selectedTableId != null && selected.isNotEmpty;
    return WillPopScope(
        onWillPop: () async {
          if (selectedTableId != null) {
            setState(() => selectedTableId = null);
            return false;
          }
          return true;
        },
        child: Scaffold(
            backgroundColor: const Color(0xfff1f6f3),
            appBar: AppBar(
                title: Text(detail
                    ? selected.first['name'].toString()
                    : 'Pesanan QR (${pending.length})'),
                leading: detail
                    ? IconButton(
                        icon: const Icon(Icons.arrow_back),
                        onPressed: () => setState(() => selectedTableId = null))
                    : null,
                actions: [
                  IconButton(
                      tooltip: 'Pesanan takeaway',
                      icon: const Icon(Icons.shopping_bag_outlined),
                      onPressed: working
                          ? null
                          : () => Navigator.push(
                              context,
                              MaterialPageRoute(
                                  builder: (_) => const TakeawayScreen()))),
                  IconButton(
                      tooltip: 'Muat ulang',
                      icon: const Icon(Icons.refresh),
                      onPressed: working ? null : load)
                ]),
            body: RefreshIndicator(
                onRefresh: load,
                child: ListView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: const EdgeInsets.all(16),
                    children: [
                      if (error != null)
                        Padding(
                            padding: const EdgeInsets.only(bottom: 12),
                            child: Text(error!,
                                style:
                                    const TextStyle(color: AppTheme.danger))),
                      if (loading && data == null)
                        const Center(child: CircularProgressIndicator()),
                      if (working)
                        const Padding(
                            padding: EdgeInsets.only(bottom: 12),
                            child: LinearProgressIndicator()),
                      if (detail)
                        tableDetail(selected.first, orders)
                      else
                        tableGrid(tables, orders),
                    ]))));
  }
}

class _QrPainter extends CustomPainter {
  final QrImage image;
  _QrPainter(String value)
      : image = QrImage(QrCode.fromData(
            data: value, errorCorrectLevel: QrErrorCorrectLevel.M));
  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = AppTheme.onAction);
    final unit = size.shortestSide / (image.moduleCount + 8);
    final paint = Paint()..color = AppTheme.textPrimary;
    for (var y = 0; y < image.moduleCount; y++)
      for (var x = 0; x < image.moduleCount; x++)
        if (image.isDark(y, x))
          canvas.drawRect(
              Rect.fromLTWH((x + 4) * unit, (y + 4) * unit, unit, unit), paint);
  }

  @override
  bool shouldRepaint(covariant _QrPainter old) => old.image != image;
}
