import 'package:shared_preferences/shared_preferences.dart';
import '../../core/utils/app_constants.dart';
import '../settings/presentation/screens/printer_settings_screen.dart';
import 'takeaway_actions.dart';
import 'takeaway_receipt_store.dart';
import 'takeaway_auto_print.dart';
import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../core/utils/app_utils.dart';
import 'qr_order_service.dart';

class TakeawayScreen extends StatefulWidget {
  const TakeawayScreen({super.key});
  @override
  State<TakeawayScreen> createState() => _TakeawayScreenState();
}

class _TakeawayScreenState extends State<TakeawayScreen> {
  final api = QrOrderService(path: '/api/takeaway/staff');
  Timer? timer;
  Map<String, dynamic>? data;
  String? error, actionError;
  bool busy = false, loading = false, autoPrint = false;
  bool showFinished = false;
  String search = "";
  @override
  void initState() {
    super.initState();
    load();
    timer = Timer.periodic(const Duration(seconds: 8), (_) {
      if (!busy && (ModalRoute.of(context)?.isCurrent ?? false)) load();
    });
  }

  @override
  void dispose() {
    timer?.cancel();
    super.dispose();
  }

  Future<void> load() async {
    if (loading || busy) return;
    loading = true;
    try {
      final value = await api.call('list', {'device_id': await api.deviceId()});
      for (final order in value['orders'] as List) {
        if (order['sale'] is Map) {
          await storeTakeawayReceipt(Map<String, dynamic>.from(order['sale']));
        }
      }
      final prefs = await SharedPreferences.getInstance();
      final branch = prefs.getString(AppConstants.keyBranchId) ?? '';
      final savedAuto = (prefs.getBool('auto_print_customer') ??
              prefs.getBool('takeaway_auto_print_$branch') ??
              false) ||
          (prefs.getBool('auto_print_kitchen') ??
              prefs.getBool('takeaway_auto_print_$branch') ??
              false);
      if (!mounted) return;
      setState(() {
        autoPrint = value['this_device_assigned'] == true && savedAuto;
        data = value;
        error = null;
        if (value["this_device_assigned"] != true) autoPrint = false;
      });
    } catch (e) {
      if (mounted) setState(() => error = e.toString());
    } finally {
      loading = false;
    }
  }

  Future<void> run(Future<void> Function() action) async {
    if (busy) return;
    setState(() {
      busy = true;
      actionError = null;
    });
    try {
      await action();
    } catch (e) {
      if (mounted) setState(() => actionError = e.toString());
      if (mounted)
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(e.toString())));
    } finally {
      if (mounted) setState(() => busy = false);
    }
    await load();
  }

  Future<void> printOrder(Map<String, dynamic> order,
      {bool copy = false, bool customer = false}) async {
    await TakeawayAutoPrint.instance
        .manual(order, kind: customer ? 'customer' : 'kitchen', copy: copy);
  }

  Future<void> setAutoPrint(bool value) async {
    final prefs = await SharedPreferences.getInstance();
    final branch = prefs.getString(AppConstants.keyBranchId) ?? '';
    await prefs.setBool('takeaway_auto_print_$branch', value);
    await prefs.setBool('auto_print_customer', value);
    await prefs.setBool('auto_print_kitchen', value);
    if (mounted) setState(() => autoPrint = value);
  }

  Future<void> resumeReview(Map<String, dynamic> order) async {
    final accepted = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
                title: const Text('Lanjutkan pesanan ini?'),
                content: const Text(
                    'Pembayaran sudah dicatat, tetapi pesanan tertahan karena waktu pembayaran atau stok. Pastikan dana benar-benar masuk dan pesanan dapat dibuat. Stok akan diperiksa ulang; transaksi dan struk dibuat satu kali.'),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(ctx, false),
                      child: const Text('Batal')),
                  FilledButton(
                      onPressed: () => Navigator.pop(ctx, true),
                      child: const Text('Ya, lanjut proses'))
                ]));
    if (accepted == true)
      await api.call(
          'resume_review', {'order_id': order['id'], 'accept_review': true});
  }

  static const ink = Color(0xff123e32);
  static const green = Color(0xff13765d);
  static const muted = Color(0xff687b73);
  static const canvas = Color(0xfff1f6f3);
  static const border = Color(0xffdce8e0);

  String money(dynamic value) =>
      AppUtils.formatCurrency((value as num?)?.toDouble() ?? 0);
  bool get myPrinter => data?['this_device_assigned'] == true;
  String stateLabel(dynamic state) =>
      const {
        'submitted': 'Pesanan masuk',
        'awaiting_cash': 'Belum bayar cash',
        'awaiting_proof': 'Menunggu bukti',
        'ai_review': 'Memeriksa gambar',
        'pending_cashier': 'Periksa pembayaran',
        'payment_review': 'Perlu ditinjau',
        'paid': 'Sedang disiapkan',
        'preparing': 'Sedang disiapkan',
        'ready': 'Siap diambil',
        'collected': 'Sudah diambil',
        'cancelled': 'Dibatalkan',
      }[state] ??
      'Periksa pesanan';

  Widget panel(Widget child, {EdgeInsets padding = const EdgeInsets.all(18)}) =>
      Container(
          padding: padding,
          decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: border)),
          child: child);
  Widget pill(String label, {Color color = green, IconData? icon}) => Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
          color: color.withAlpha(22), borderRadius: BorderRadius.circular(9)),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        if (icon != null) ...[
          Icon(icon, size: 14, color: color),
          const SizedBox(width: 5)
        ],
        Text(label,
            style: TextStyle(
                fontSize: 12, fontWeight: FontWeight.w700, color: color))
      ]));
  Widget metric(String label, int count) => Expanded(
      child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 5),
          child: panel(
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('$count',
                    style: const TextStyle(
                        fontSize: 25, fontWeight: FontWeight.w800, color: ink)),
                const SizedBox(height: 4),
                Text(label, style: const TextStyle(fontSize: 12, color: muted))
              ]),
              padding: const EdgeInsets.all(13))));

  Future<void> viewProof(Uint8List bytes) async {
    await showDialog<void>(
        context: context,
        builder: (ctx) => Dialog.fullscreen(
                child: Scaffold(
              appBar: AppBar(
                  title: const Text('Bukti pembayaran'),
                  leading: IconButton(
                      icon: const Icon(Icons.close),
                      onPressed: () => Navigator.pop(ctx))),
              body: Center(
                  child: InteractiveViewer(
                      minScale: 1,
                      maxScale: 5,
                      child: Image.memory(bytes, fit: BoxFit.contain))),
            )));
  }

  Future<void> review(Map<String, dynamic> order) async {
    final proof = await api.call('proof', {'order_id': order['id']});
    if (mounted) await paymentSheet(order, proof: proof);
  }

  Future<void> receiveCash(Map<String, dynamic> order) => paymentSheet(order);

  Future<void> paymentSheet(Map<String, dynamic> order,
      {Map<String, dynamic>? proof}) async {
    final cash = order['payment_mode'] == 'cash';
    final canConfirm = cash
        ? order['state'] == 'awaiting_cash'
        : order['state'] == 'pending_cashier';
    final amount = TextEditingController();
    final bytes = proof == null ? null : base64Decode(proof['image'] as String);
    final report = proof?['report'];
    final readAmount = report is Map && report['amount'] is num
        ? (report['amount'] as num).toInt()
        : null;
    final total = (order['total'] as num).toInt();
    bool checked = false;
    final result = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(26))),
      builder: (ctx) => StatefulBuilder(builder: (ctx, update) {
        final media = MediaQuery.of(ctx),
            entered = int.tryParse(amount.text) ?? 0;
        final valid = checked &&
            (cash ? entered >= total && entered <= 10000000 : entered == total);
        return Padding(
            padding: EdgeInsets.only(bottom: media.viewInsets.bottom),
            child: SizedBox(
              height: (media.size.height - media.viewInsets.bottom) * .9,
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Center(
                        child: Container(
                            width: 42,
                            height: 4,
                            margin: const EdgeInsets.only(top: 10, bottom: 15),
                            decoration: BoxDecoration(
                                color: border,
                                borderRadius: BorderRadius.circular(8)))),
                    Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 22),
                        child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              pill(cash ? 'CASH / TUNAI' : 'QRIS MANDIRI',
                                  icon: cash
                                      ? Icons.payments_outlined
                                      : Icons.qr_code_2,
                                  color: cash
                                      ? const Color(0xff9b6516)
                                      : const Color(0xff2563a0)),
                              const SizedBox(height: 10),
                              Text(
                                  canConfirm
                                      ? (cash
                                          ? 'Terima pembayaran'
                                          : 'Periksa pembayaran')
                                      : 'Detail pembayaran',
                                  style: const TextStyle(
                                      fontSize: 23,
                                      fontWeight: FontWeight.w800,
                                      color: ink)),
                              const SizedBox(height: 4),
                              Text(order['name'].toString(),
                                  style: const TextStyle(
                                      color: muted, fontSize: 15)),
                            ])),
                    const SizedBox(height: 14),
                    Flexible(
                        child: SingleChildScrollView(
                            padding: const EdgeInsets.fromLTRB(22, 0, 22, 20),
                            child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  Container(
                                      padding: const EdgeInsets.all(16),
                                      decoration: BoxDecoration(
                                          color: canvas,
                                          borderRadius:
                                              BorderRadius.circular(14)),
                                      child: Row(children: [
                                        const Expanded(
                                            child: Text('Total tagihan',
                                                style:
                                                    TextStyle(color: muted))),
                                        Text(money(total),
                                            style: const TextStyle(
                                                fontSize: 22,
                                                fontWeight: FontWeight.w800,
                                                color: ink))
                                      ])),
                                  if (bytes != null) ...[
                                    const SizedBox(height: 18),
                                    InkWell(
                                        onTap: () => viewProof(bytes),
                                        borderRadius: BorderRadius.circular(14),
                                        child: Container(
                                            padding: const EdgeInsets.all(10),
                                            decoration: BoxDecoration(
                                                border:
                                                    Border.all(color: border),
                                                borderRadius:
                                                    BorderRadius.circular(14)),
                                            child: Column(children: [
                                              Image.memory(bytes,
                                                  height: 190,
                                                  fit: BoxFit.contain),
                                              const SizedBox(height: 8),
                                              const Row(
                                                  mainAxisAlignment:
                                                      MainAxisAlignment.center,
                                                  children: [
                                                    Icon(Icons.zoom_in,
                                                        size: 17, color: green),
                                                    SizedBox(width: 5),
                                                    Text(
                                                        'Ketuk untuk memperbesar',
                                                        style: TextStyle(
                                                            color: green,
                                                            fontSize: 12,
                                                            fontWeight:
                                                                FontWeight
                                                                    .w600))
                                                  ])
                                            ]))),
                                    const SizedBox(height: 12),
                                    Container(
                                        padding: const EdgeInsets.all(14),
                                        decoration: BoxDecoration(
                                            color: readAmount != null &&
                                                    readAmount != total
                                                ? const Color(0xfffff2e5)
                                                : canvas,
                                            borderRadius:
                                                BorderRadius.circular(12)),
                                        child: Column(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            children: [
                                              Text(
                                                  readAmount == null
                                                      ? 'Nominal bukti belum terbaca'
                                                      : 'Hermes membaca ${money(readAmount)}',
                                                  style: const TextStyle(
                                                      fontWeight:
                                                          FontWeight.w700,
                                                      color: ink)),
                                              const SizedBox(height: 5),
                                              Text(
                                                  readAmount != null &&
                                                          readAmount != total
                                                      ? 'Berbeda ${money((readAmount - total).abs())} dari tagihan. Periksa dana masuk sebelum melunaskan.'
                                                      : 'Pembacaan gambar membantu pemeriksaan, bukan konfirmasi dana masuk.',
                                                  style: const TextStyle(
                                                      fontSize: 13,
                                                      color: muted)),
                                            ])),
                                  ],
                                  const SizedBox(height: 18),
                                  Text(
                                      cash
                                          ? 'Terima dan hitung uang tunai dahulu. Makanan baru dibuat setelah pembayaran dikonfirmasi.'
                                          : 'Buka Livin’ Merchant/Mandiri. Cocokkan penerima, waktu, status sukses, dan nominal transaksi masuk.',
                                      style: const TextStyle(
                                          fontSize: 14,
                                          color: muted,
                                          height: 1.45)),
                                  if (canConfirm) ...[
                                    const SizedBox(height: 18),
                                    TextField(
                                        controller: amount,
                                        keyboardType: TextInputType.number,
                                        inputFormatters: [
                                          FilteringTextInputFormatter.digitsOnly
                                        ],
                                        onChanged: (_) => update(() {}),
                                        decoration: InputDecoration(
                                          labelText: cash
                                              ? 'Uang tunai diterima'
                                              : 'Nominal masuk di Mandiri',
                                          prefixText: 'Rp ',
                                          filled: true,
                                          fillColor: canvas,
                                          helperText: cash
                                              ? 'Minimal ${money(total)}'
                                              : 'Harus sesuai tagihan ${money(total)}',
                                          helperMaxLines: 2,
                                          border: OutlineInputBorder(
                                              borderRadius:
                                                  BorderRadius.circular(14),
                                              borderSide: const BorderSide(
                                                  color: border)),
                                        )),
                                    if (cash)
                                      Padding(
                                          padding:
                                              const EdgeInsets.only(top: 12),
                                          child: Text(
                                              'Kembalian ${money((entered - total).clamp(0, 10000000))}',
                                              style: const TextStyle(
                                                  fontWeight: FontWeight.w700,
                                                  color: green))),
                                    const SizedBox(height: 16),
                                    Container(
                                        padding: const EdgeInsets.fromLTRB(
                                            4, 8, 12, 8),
                                        decoration: BoxDecoration(
                                            color: canvas,
                                            borderRadius:
                                                BorderRadius.circular(14)),
                                        child: Row(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            children: [
                                              Checkbox(
                                                  value: checked,
                                                  activeColor: green,
                                                  onChanged: (v) => update(() =>
                                                      checked = v ?? false)),
                                              Expanded(
                                                  child: Padding(
                                                      padding:
                                                          const EdgeInsets.only(
                                                              top: 10),
                                                      child: Text(
                                                          cash
                                                              ? 'Uang tunai sudah saya terima dan hitung.'
                                                              : 'Dana sudah masuk di Mandiri dan belum dipakai untuk pesanan lain.',
                                                          style:
                                                              const TextStyle(
                                                                  fontSize: 14,
                                                                  color: ink,
                                                                  height:
                                                                      1.4)))),
                                            ])),
                                  ],
                                ]))),
                    Padding(
                        padding: const EdgeInsets.fromLTRB(22, 12, 22, 18),
                        child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              if (canConfirm)
                                SizedBox(
                                    height: 50,
                                    child: FilledButton(
                                        style: FilledButton.styleFrom(
                                            backgroundColor: green),
                                        onPressed: valid
                                            ? () => Navigator.pop(ctx, true)
                                            : null,
                                        child: Text(cash
                                            ? 'Konfirmasi cash diterima'
                                            : 'Konfirmasi lunas'))),
                              TextButton(
                                  onPressed: () => Navigator.pop(ctx, false),
                                  child: const Text('Tutup',
                                      style: TextStyle(color: muted))),
                            ])),
                  ]),
            ));
      }),
    );
    try {
      if (result == true) {
        final response = await api.call('confirm', {
          'order_id': order['id'],
          'confirmation': cash
              ? {
                  'received_cash': true,
                  'amount': total,
                  'cash_received': int.parse(amount.text)
                }
              : {
                  'checked_in_merchant': true,
                  'amount': int.parse(amount.text),
                  'currency': 'IDR'
                }
        });
        if (mounted)
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(
              content: Text(response['state'] == 'paid'
                  ? 'Pembayaran dikonfirmasi. Pesanan masuk antrean.'
                  : 'Pembayaran dicatat. Kasir perlu meninjau stok atau waktu pesanan.')));
      }
    } finally {
      amount.dispose();
    }
  }

  Widget action(String label, IconData icon, Future<void> Function() task,
      {bool primary = false}) {
    final child = Row(mainAxisSize: MainAxisSize.min, children: [
      Icon(icon, size: 18),
      const SizedBox(width: 7),
      Flexible(child: Text(label, textAlign: TextAlign.center))
    ]);
    return primary
        ? FilledButton(
            style: FilledButton.styleFrom(
                backgroundColor: green,
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 14)),
            onPressed: busy ? null : () => run(task),
            child: child)
        : OutlinedButton(
            style: OutlinedButton.styleFrom(
                foregroundColor: green,
                side: const BorderSide(color: border),
                padding:
                    const EdgeInsets.symmetric(horizontal: 13, vertical: 12)),
            onPressed: busy ? null : () => run(task),
            child: child);
  }

  Widget orderCard(Map<String, dynamic> o) {
    final q = o['queue_number'],
        cash = o['payment_mode'] == 'cash',
        state = o['state'];
    final queue = q is Map
        ? 'TA-${q['number'].toString().padLeft(3, '0')}'
        : 'PESANAN BARU';
    final statusColor =
        ['pending_cashier', 'awaiting_cash', 'payment_review'].contains(state)
            ? const Color(0xff9b6516)
            : green;
    return Padding(
        padding: const EdgeInsets.only(bottom: 14),
        child: panel(
            Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Expanded(
                child: Text(queue,
                    style: const TextStyle(
                        fontSize: 24,
                        fontWeight: FontWeight.w900,
                        color: ink,
                        letterSpacing: -.5))),
            pill(cash ? 'CASH' : 'QRIS',
                icon: cash ? Icons.payments_outlined : Icons.qr_code_2,
                color: cash ? const Color(0xff9b6516) : const Color(0xff2563a0))
          ]),
          const SizedBox(height: 10),
          Text(o['name'].toString(),
              style: const TextStyle(
                  fontSize: 18, fontWeight: FontWeight.w700, color: ink)),
          const SizedBox(height: 4),
          Text(o['phone'].toString(),
              style: const TextStyle(fontSize: 13, color: muted)),
          const SizedBox(height: 11),
          Wrap(spacing: 8, runSpacing: 7, children: [
            pill(stateLabel(state), color: statusColor),
            if (o['flow'] == 'order_first')
              pill('Pembayaran dicek manual', color: const Color(0xff9b6516)),
            if (o['print_state'] == 'sent')
              pill('Terkirim ke printer', icon: Icons.print_outlined),
            if (o['print_state'] == 'confirmed')
              pill('Sudah dicetak', icon: Icons.print_outlined)
          ]),
          const SizedBox(height: 16),
          Container(
              padding: const EdgeInsets.all(13),
              decoration: BoxDecoration(
                  color: canvas, borderRadius: BorderRadius.circular(14)),
              child: Column(children: [
                for (final i in o['items'] as List)
                  Padding(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            SizedBox(
                                width: 29,
                                child: Text('${i['quantity']}×',
                                    style: const TextStyle(
                                        fontWeight: FontWeight.w700,
                                        color: green))),
                            Expanded(
                                child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                  Text(i['item_name'].toString(),
                                      style: const TextStyle(color: ink)),
                                  if (i['note']?.toString().trim().isNotEmpty ==
                                      true)
                                    Padding(
                                        padding: const EdgeInsets.only(top: 4),
                                        child: Text('Catatan: ${i['note']}',
                                            style: const TextStyle(
                                                fontSize: 12, color: green))),
                                ])),
                            const SizedBox(width: 8),
                            Text(
                                money((i['price'] as num) *
                                    (i['quantity'] as num)),
                                style:
                                    const TextStyle(fontSize: 12, color: muted))
                          ])),
              ])),
          const SizedBox(height: 14),
          Row(children: [
            const Expanded(
                child: Text('Total pembayaran',
                    style: TextStyle(color: muted, fontSize: 13))),
            Text(money(o['total']),
                style: const TextStyle(
                    fontSize: 22, fontWeight: FontWeight.w800, color: ink))
          ]),
          if ((o['unique_addition'] as num? ?? 0) > 0)
            Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                    'Termasuk kode unik +${money(o['unique_addition'])}',
                    textAlign: TextAlign.right,
                    style: const TextStyle(fontSize: 12, color: muted))),
          if (state == 'awaiting_cash')
            const Padding(
                padding: EdgeInsets.only(top: 12),
                child: Text('Belum dibayar. Jangan buat makanan dahulu.',
                    style: TextStyle(
                        color: Color(0xff9b6516),
                        fontSize: 13,
                        fontWeight: FontWeight.w600))),
          if (o['print_state'] == 'uncertain')
            Container(
                margin: const EdgeInsets.only(top: 12),
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                    color: const Color(0xfffff2e5),
                    borderRadius: BorderRadius.circular(12)),
                child: const Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(Icons.print_outlined,
                          size: 18, color: Color(0xff9b6516)),
                      SizedBox(width: 8),
                      Expanded(
                          child: Text(
                              'Hasil cetak belum dipastikan. Periksa kertas sebelum mencetak salinan.',
                              style: TextStyle(
                                  fontSize: 13, color: Color(0xff805014))))
                    ])),
          const SizedBox(height: 15),
          if (o['customer_print_state'] != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Text(
                  'Struk pelanggan: ${switch (o['customer_print_state']) {
                    'pending' => 'menunggu cetak',
                    'sent' => 'terkirim ke printer',
                    'confirmed' => 'sudah dicetak',
                    'claimed' => 'sedang dicetak',
                    'uncertain' => 'periksa kertas / cetak salinan',
                    _ => 'belum dicetak',
                  }}',
                  style: const TextStyle(fontSize: 13)),
            ),
          if (state == 'payment_review')
            const Padding(
                padding: EdgeInsets.only(bottom: 12),
                child: Text(
                    'Pembayaran tercatat, tetapi pesanan belum masuk dapur. Tekan Lanjut proses untuk memeriksa ulang stok dan membuat antrean cetak.',
                    style: TextStyle(color: Color(0xff805014), fontSize: 13))),
          Wrap(spacing: 8, runSpacing: 8, children: [
            if (takeawayActions(o).contains('cash'))
              action('Terima pembayaran cash', Icons.payments_outlined,
                  () => receiveCash(o),
                  primary: true),
            if (takeawayActions(o).contains('confirm'))
              action('Periksa pembayaran', Icons.verified_outlined,
                  () => review(o),
                  primary: true),
            if (takeawayActions(o).contains('resume'))
              action('Lanjut proses', Icons.play_arrow_rounded,
                  () => resumeReview(o),
                  primary: true),
            if (takeawayActions(o).contains('process'))
              action('Lanjut proses', Icons.play_arrow_rounded, () async {
                await api.call('process', {'order_id': o['id']});
              }, primary: true),
            if (takeawayActions(o).contains('print'))
              action('Cetak tiket dapur', Icons.print_outlined,
                  () => printOrder(o),
                  primary: true),
            if (takeawayActions(o).contains('copy'))
              action('Salinan dapur', Icons.copy_outlined,
                  () => printOrder(o, copy: true)),
            if (o['queue_number'] != null &&
                (o['flow'] == 'order_first' || o['paid_at'] != null) &&
                ['submitted', 'paid', 'preparing', 'ready', 'collected']
                    .contains(state))
              action(
                  ['sent', 'confirmed', 'uncertain']
                          .contains(o['customer_print_state'])
                      ? 'Salinan pelanggan'
                      : 'Cetak struk pelanggan',
                  Icons.receipt_long_outlined,
                  () => printOrder(o,
                      customer: true,
                      copy: ['sent', 'confirmed', 'uncertain']
                          .contains(o['customer_print_state']))),
            if (takeawayActions(o).contains('ready'))
              action('Siap diambil', Icons.takeout_dining_outlined, () async {
                await api.call('ready', {'order_id': o['id']});
              }),
            if (takeawayActions(o).contains('collect'))
              action(
                  o['flow'] == 'order_first'
                      ? 'Selesaikan & catat pembayaran'
                      : 'Selesaikan pesanan',
                  Icons.check_circle_outline, () async {
                final result =
                    await api.call('collected', {'order_id': o['id']});
                if (result['receipt'] is Map) {
                  await storeTakeawayReceipt(
                      Map<String, dynamic>.from(result['receipt']));
                }
              }, primary: true),
            if (takeawayActions(o).contains('proof') &&
                state != 'pending_cashier')
              action(
                  'Lihat bukti', Icons.receipt_long_outlined, () => review(o)),
          ]),
        ])));
  }

  @override
  Widget build(BuildContext context) {
    final orders = ((data?['orders'] as List?) ?? [])
        .map((o) => Map<String, dynamic>.from(o as Map))
        .toList();
    final visible = orders.where((o) {
      final finished = ['collected', 'cancelled'].contains(o['state']);
      return finished == showFinished &&
          '${o['name']} ${o['phone']} ${o['queue_number']?['number'] ?? ''}'
              .toLowerCase()
              .contains(search.toLowerCase());
    }).toList();
    return Scaffold(
      backgroundColor: canvas,
      appBar: AppBar(
          backgroundColor: canvas,
          foregroundColor: ink,
          surfaceTintColor: canvas,
          elevation: 0,
          title: const Text('Pesanan takeaway',
              style: TextStyle(fontWeight: FontWeight.w700)),
          actions: [
            IconButton(
                tooltip: 'Muat ulang',
                onPressed: busy ? null : load,
                icon: const Icon(Icons.refresh))
          ]),
      body: SafeArea(
          child: RefreshIndicator(
              onRefresh: load,
              child: Align(
                  alignment: Alignment.topCenter,
                  child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 840),
                      child: ListView(
                          padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
                          children: [
                            ValueListenableBuilder<String?>(
                              valueListenable: TakeawayAutoPrint.instance.error,
                              builder: (context, message, _) => message == null
                                  ? const SizedBox.shrink()
                                  : Container(
                                      margin: const EdgeInsets.only(bottom: 12),
                                      padding: const EdgeInsets.all(12),
                                      decoration: BoxDecoration(
                                          color: const Color(0xfffff0d8),
                                          borderRadius:
                                              BorderRadius.circular(12)),
                                      child: Row(children: [
                                        const Icon(Icons.print_outlined,
                                            color: Color(0xff754700)),
                                        const SizedBox(width: 10),
                                        Expanded(
                                            child: Text(message,
                                                style: const TextStyle(
                                                    color: Color(0xff754700),
                                                    fontSize: 12)))
                                      ])),
                            ),
                            Container(
                                padding: const EdgeInsets.all(20),
                                decoration: BoxDecoration(
                                    color: ink,
                                    borderRadius: BorderRadius.circular(22)),
                                child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      const Row(children: [
                                        Icon(Icons.takeout_dining_outlined,
                                            color: Colors.white, size: 22),
                                        SizedBox(width: 10),
                                        Text('PESAN & AMBIL',
                                            style: TextStyle(
                                                color: Color(0xffb8dfcc),
                                                fontSize: 12,
                                                fontWeight: FontWeight.w700,
                                                letterSpacing: 1.4))
                                      ]),
                                      const SizedBox(height: 12),
                                      Text(
                                          data?['branch_name']?.toString() ??
                                              'Cabang aktif',
                                          style: const TextStyle(
                                              color: Colors.white,
                                              fontSize: 25,
                                              fontWeight: FontWeight.w800)),
                                      const SizedBox(height: 6),
                                      Text(
                                          data?['enabled'] == true
                                              ? 'Cash & QRIS · Bayar dulu, baru diproses'
                                              : 'Takeaway belum dibuka · Periksa pencetak cabang',
                                          style: const TextStyle(
                                              color: Color(0xffc6e4d5),
                                              fontSize: 13)),
                                    ])),
                            if (busy || loading && data == null)
                              const Padding(
                                  padding: EdgeInsets.only(top: 10),
                                  child: LinearProgressIndicator(color: green)),
                            if (error != null || actionError != null)
                              Padding(
                                  padding: const EdgeInsets.only(top: 12),
                                  child: panel(Text(actionError ?? error!,
                                      style: const TextStyle(
                                          color: Color(0xffa73d2d))))),
                            const SizedBox(height: 16),
                            Row(children: [
                              metric(
                                  'Pembayaran',
                                  orders
                                      .where((o) => [
                                            'awaiting_cash',
                                            'awaiting_proof',
                                            'ai_review',
                                            'pending_cashier'
                                          ].contains(o['state']))
                                      .length),
                              metric(
                                  'Diproses',
                                  orders
                                      .where((o) => [
                                            'submitted',
                                            'paid',
                                            'preparing'
                                          ].contains(o['state']))
                                      .length),
                              metric(
                                  'Siap diambil',
                                  orders
                                      .where((o) => o['state'] == 'ready')
                                      .length)
                            ]),
                            const SizedBox(height: 15),
                            panel(
                                ExpansionTile(
                                    tilePadding: EdgeInsets.zero,
                                    childrenPadding:
                                        const EdgeInsets.only(top: 8),
                                    shape: const Border(),
                                    collapsedShape: const Border(),
                                    leading: Icon(Icons.print_outlined,
                                        color: myPrinter ? green : muted),
                                    title: const Text('Printer & QR pemesanan',
                                        style: TextStyle(
                                            fontSize: 15,
                                            fontWeight: FontWeight.w700,
                                            color: ink)),
                                    subtitle: Text(
                                        myPrinter
                                            ? 'HP ini pencetak · Otomatis ${autoPrint ? 'aktif' : 'nonaktif'}'
                                            : data?['printer_assigned'] == true
                                                ? 'Pencetak cabang sudah ditunjuk'
                                                : 'Belum ada HP pencetak',
                                        style: const TextStyle(
                                            fontSize: 12, color: muted)),
                                    children: [
                                      if (data?['url'] != null)
                                        OutlinedButton.icon(
                                            onPressed: busy
                                                ? null
                                                : () async {
                                                    await Clipboard.setData(
                                                        ClipboardData(
                                                            text: data!['url']
                                                                as String));
                                                    if (mounted)
                                                      ScaffoldMessenger.of(
                                                              context)
                                                          .showSnackBar(
                                                              const SnackBar(
                                                                  content: Text(
                                                                      'Tautan pemesanan disalin.')));
                                                  },
                                            icon: const Icon(
                                                Icons.copy_outlined,
                                                size: 18),
                                            label: const Text(
                                                'Salin tautan QR takeaway')),
                                      OutlinedButton.icon(
                                          onPressed: busy
                                              ? null
                                              : () => run(() async {
                                                    await api.call(
                                                        'assign_printer', {
                                                      'device_id':
                                                          await api.deviceId()
                                                    });
                                                  }),
                                          icon: const Icon(Icons.phone_android,
                                              size: 18),
                                          label: Text(myPrinter
                                              ? 'HP ini sudah terdaftar'
                                              : 'Tunjuk HP ini sebagai pencetak')),
                                      TextButton.icon(
                                          onPressed: () => Navigator.push(
                                              context,
                                              MaterialPageRoute(
                                                  builder: (_) =>
                                                      const PrinterSettingsScreen())),
                                          icon: const Icon(
                                              Icons.settings_bluetooth),
                                          label: const Text(
                                              'Pengaturan printer Bluetooth')),
                                      SwitchListTile(
                                          contentPadding: EdgeInsets.zero,
                                          activeThumbColor: green,
                                          title: const Text('Cetak otomatis',
                                              style: TextStyle(
                                                  fontSize: 15,
                                                  fontWeight: FontWeight.w600)),
                                          subtitle: const Text(
                                              'QR takeaway langsung mencetak dapur dan pelanggan tanpa menunggu bayar. Aplikasi harus tetap aktif.',
                                              style: TextStyle(fontSize: 12)),
                                          value: autoPrint,
                                          onChanged: busy || !myPrinter
                                              ? null
                                              : (v) {
                                                  setAutoPrint(v)
                                                      .then((_) => load());
                                                }),
                                    ]),
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 16, vertical: 4)),
                            const SizedBox(height: 20),
                            const Text('Daftar pesanan',
                                style: TextStyle(
                                    fontSize: 20,
                                    fontWeight: FontWeight.w800,
                                    color: ink)),
                            const SizedBox(height: 12),
                            TextField(
                                onChanged: (v) => setState(() => search = v),
                                decoration: InputDecoration(
                                    hintText:
                                        'Cari nama, nomor HP, atau antrean',
                                    prefixIcon:
                                        const Icon(Icons.search, color: muted),
                                    filled: true,
                                    fillColor: Colors.white,
                                    border: OutlineInputBorder(
                                        borderRadius: BorderRadius.circular(14),
                                        borderSide:
                                            const BorderSide(color: border)))),
                            const SizedBox(height: 12),
                            Wrap(spacing: 8, children: [
                              ChoiceChip(
                                  label: const Text('Berjalan'),
                                  selected: !showFinished,
                                  onSelected: (_) =>
                                      setState(() => showFinished = false)),
                              ChoiceChip(
                                  label: const Text('Selesai'),
                                  selected: showFinished,
                                  onSelected: (_) =>
                                      setState(() => showFinished = true))
                            ]),
                            const SizedBox(height: 14),
                            if (visible.isEmpty)
                              panel(Column(children: [
                                const Icon(Icons.receipt_long_outlined,
                                    size: 36, color: muted),
                                const SizedBox(height: 10),
                                Text(
                                    search.isEmpty
                                        ? 'Belum ada pesanan ${showFinished ? 'selesai' : 'berjalan'}.'
                                        : 'Tidak ada pesanan yang cocok.',
                                    style: const TextStyle(color: muted))
                              ])),
                            for (final o in visible) orderCard(o),
                          ]))))),
    );
  }
}
