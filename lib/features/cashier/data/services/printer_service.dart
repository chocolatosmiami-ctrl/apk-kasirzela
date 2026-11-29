import 'kitchen_ticket_layout.dart';
import 'serial_print_queue.dart';
import '../../../../core/services/read_work.dart';
import 'dart:io';
import 'dart:math' as math;
import 'package:http/http.dart' as http;
import 'package:image/image.dart' as img;
import 'package:esc_pos_utils_plus/esc_pos_utils_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:print_bluetooth_thermal/print_bluetooth_thermal.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../../orders/data/models/order_models.dart';
import '../../../settings/presentation/providers/settings_provider.dart';
import '../../../../core/utils/app_utils.dart';

class PrinterDevice {
  final String name;
  final String address;
  const PrinterDevice({required this.name, required this.address});
}

enum PrintResult { success, noDevice, connectFailed, printFailed }

class PrinterService {
  static final PrinterService instance = PrinterService._();
  PrinterService._();
  final _printQueue = SerialPrintQueue();

  // ── Keys printer customer ─────────────────────────────
  static const String _keyPrinterName = 'bt_printer_name';
  static const String _keyPrinterAddress = 'bt_printer_address';
  static const String _keyPaperWidth = 'bt_printer_width';

  // ── Keys printer dapur ────────────────────────────────
  static const String _keyKitchenName = 'bt_kitchen_name';
  static const String _keyKitchenAddress = 'bt_kitchen_address';
  static const String _keyKitchenWidth = 'bt_kitchen_width';
  static const String _keyAutoPrintKitchen = 'auto_print_kitchen';

  // ── Simpan & load printer CUSTOMER ───────────────────
  Future<void> savePrinter(PrinterDevice device) async {
    final p = await SharedPreferences.getInstance();
    await p.setString(_keyPrinterName, device.name);
    await p.setString(_keyPrinterAddress, device.address);
  }

  Future<PrinterDevice?> getSavedPrinter() async {
    final p = await SharedPreferences.getInstance();
    final name = p.getString(_keyPrinterName) ?? '';
    final address = p.getString(_keyPrinterAddress) ?? '';
    if (name.isEmpty || address.isEmpty) return null;
    return PrinterDevice(name: name, address: address);
  }

  Future<void> savePaperWidth(String width) async {
    final p = await SharedPreferences.getInstance();
    await p.setString(_keyPaperWidth, width);
  }

  Future<String> getPaperWidth() async {
    final p = await SharedPreferences.getInstance();
    return p.getString(_keyPaperWidth) ?? '58';
  }

  // ── Simpan & load printer DAPUR ───────────────────────
  Future<void> saveKitchenPrinter(PrinterDevice device) async {
    final p = await SharedPreferences.getInstance();
    await p.setString(_keyKitchenName, device.name);
    await p.setString(_keyKitchenAddress, device.address);
  }

  Future<PrinterDevice?> getSavedKitchenPrinter() async {
    final p = await SharedPreferences.getInstance();
    final name = p.getString(_keyKitchenName) ?? '';
    final address = p.getString(_keyKitchenAddress) ?? '';
    if (name.isEmpty || address.isEmpty) return null;
    return PrinterDevice(name: name, address: address);
  }

  Future<void> saveKitchenPaperWidth(String width) async {
    final p = await SharedPreferences.getInstance();
    await p.setString(_keyKitchenWidth, width);
  }

  Future<String> getKitchenPaperWidth() async {
    final p = await SharedPreferences.getInstance();
    return p.getString(_keyKitchenWidth) ?? '58';
  }

  Future<void> setAutoPrintKitchen(bool value) async {
    final p = await SharedPreferences.getInstance();
    await p.setBool(_keyAutoPrintKitchen, value);
  }

  Future<bool> getAutoPrintKitchen() async {
    final p = await SharedPreferences.getInstance();
    return p.getBool(_keyAutoPrintKitchen) ?? false;
  }

  Future<void> removeKitchenPrinter() async {
    final p = await SharedPreferences.getInstance();
    await p.remove(_keyKitchenName);
    await p.remove(_keyKitchenAddress);
  }

  // ── Request permissions ───────────────────────────────
  Future<bool> requestPermissions() async {
    if (!Platform.isAndroid) return true;
    debugPrint('🖨️ [BT-PERM] Checking permissions...');
    try {
      bool isOk(PermissionStatus s) =>
          s == PermissionStatus.granted || s == PermissionStatus.limited;

      var connectStatus = await Permission.bluetoothConnect.status;
      if (!isOk(connectStatus) && !connectStatus.isPermanentlyDenied) {
        connectStatus = await Permission.bluetoothConnect.request();
      }
      if (connectStatus.isPermanentlyDenied) {
        await openAppSettings();
        return false;
      }

      var scanStatus = await Permission.bluetoothScan.status;
      if (!isOk(scanStatus) && !scanStatus.isPermanentlyDenied) {
        scanStatus = await Permission.bluetoothScan.request();
      }

      try {
        var locStatus = await Permission.location.status;
        if (!isOk(locStatus) && !locStatus.isPermanentlyDenied) {
          await Permission.location.request();
        }
      } catch (_) {}

      return isOk(connectStatus);
    } catch (e) {
      debugPrint('🖨️ [BT-PERM] error: $e');
      return true;
    }
  }

  // ── Scan perangkat paired ─────────────────────────────
  Future<List<PrinterDevice>> getPairedDevices() async {
    try {
      await requestPermissions();
      final bool btEnabled = await PrintBluetoothThermal.bluetoothEnabled;
      if (!btEnabled) return [];
      final List<BluetoothInfo> devices =
          await PrintBluetoothThermal.pairedBluetooths;
      return devices
          .map((d) => PrinterDevice(name: d.name, address: d.macAdress))
          .toList();
    } catch (e) {
      debugPrint('🖨️ [BT] getPairedDevices error: $e');
      return [];
    }
  }

  // ── Connect ───────────────────────────────────────────
  Future<bool> connect(PrinterDevice device) async {
    try {
      final connected = await PrintBluetoothThermal.connectionStatus;
      if (connected) await PrintBluetoothThermal.disconnect;
      final result = await PrintBluetoothThermal.connect(
          macPrinterAddress: device.address);
      return result;
    } catch (e) {
      debugPrint('🖨️ [BT] connect error: $e');
      return false;
    }
  }

  Future<void> disconnect() async {
    try {
      await PrintBluetoothThermal.disconnect;
    } catch (_) {}
  }

  Future<bool> isConnected() async {
    try {
      return await PrintBluetoothThermal.connectionStatus;
    } catch (_) {
      return false;
    }
  }

  // ── ESC/POS helpers ───────────────────────────────────
  List<int> _encode(String text) => text.codeUnits;

  static const List<int> _reset = [0x1B, 0x40];
  static const List<int> _bold1 = [0x1B, 0x45, 0x01];
  static const List<int> _bold0 = [0x1B, 0x45, 0x00];
  static const List<int> _center = [0x1B, 0x61, 0x01];
  static const List<int> _left = [0x1B, 0x61, 0x00];
  static const List<int> _size2 = [0x1B, 0x21, 0x30];
  static const List<int> _size1 = [0x1B, 0x21, 0x00];
  static const List<int> _lf = [0x0A];
  static const List<int> _cut = [0x1D, 0x56, 0x41, 0x10];

  static final _logoReads = ReadFlights<List<int>?>();
  static final _logoCache = <String, _CachedLogo>{};
  static Future<List<int>?> _fetchAndConvertLogo(
      String url, int lineWidth) async {
    final key = '$lineWidth:$url';
    final saved = _logoCache.remove(key);
    final age = saved == null ? null : DateTime.now().difference(saved.created);
    if (saved != null &&
        age != null &&
        !age.isNegative &&
        age < const Duration(minutes: 1)) {
      _logoCache[key] = saved;
      return List.of(saved.bytes);
    }
    final bytes = await _logoReads.run(
        key, () => _downloadAndConvertLogo(url, lineWidth));
    if (bytes != null) {
      _logoCache[key] = _CachedLogo(List.of(bytes), DateTime.now());
      while (_logoCache.length > 4) {
        _logoCache.remove(_logoCache.keys.first);
      }
    }
    return bytes;
  }

  static Future<List<int>?> _downloadAndConvertLogo(
      String url, int lineWidth) async {
    try {
      final uri = Uri.parse(url);
      final response = await http.get(uri).timeout(const Duration(seconds: 5));
      if (response.statusCode != 200) return null;
      img.Image? decoded = img.decodeImage(response.bodyBytes);
      if (decoded == null) return null;
      final targetWidth = math.min(200, lineWidth * 6);
      decoded = img.copyResize(decoded,
          width: targetWidth,
          height: (targetWidth * decoded.height / decoded.width).round());
      final profile = await CapabilityProfile.load();
      final generator =
          Generator(lineWidth == 32 ? PaperSize.mm58 : PaperSize.mm80, profile);
      final List<int> bytes = [];
      bytes.addAll(generator.image(decoded, align: PosAlign.center));
      return bytes;
    } catch (e) {
      debugPrint('🖨️ [LOGO] error: $e');
      return null;
    }
  }

  List<int> _line(String text,
      {bool bold = false, bool center = false, bool big = false}) {
    final List<int> b = [];
    if (center)
      b.addAll(_center);
    else
      b.addAll(_left);
    if (big) b.addAll(_size2);
    if (bold) b.addAll(_bold1);
    b.addAll(_encode(text));
    if (bold) b.addAll(_bold0);
    if (big) b.addAll(_size1);
    b.addAll(_lf);
    return b;
  }

  List<int> _row(String left, String right, {int totalWidth = 32}) {
    final space = totalWidth - left.length - right.length;
    final gap = space > 0 ? ' ' * space : ' ';
    return _line('$left$gap$right');
  }

  List<int> _divider({int width = 32}) => _line('-' * width);

  String _rowStr(String left, String right, {int totalWidth = 32}) {
    final space = totalWidth - left.length - right.length;
    final gap = space > 0 ? ' ' * space : ' ';
    return '$left$gap$right';
  }

  Future<bool> _connectToAddress(String address) async {
    try {
      final connected = await PrintBluetoothThermal.connectionStatus;
      if (connected) await PrintBluetoothThermal.disconnect;
      return await PrintBluetoothThermal.connect(macPrinterAddress: address);
    } catch (e) {
      debugPrint('🖨️ [BT] _connectToAddress error: $e');
      return false;
    }
  }

  // ── Print nota DAPUR ──────────────────────────────────
  Future<PrintResult> printKitchenReceipt(
    OrderModel order, {
    String? heading,
    String? customerName,
    bool isCopy = false,
    bool allowCustomerPrinter = false,
    bool restoreCustomerPrinter = true,
    String? cancellationReason,
  }) =>
      _printQueue.run(() => _printKitchenReceipt(order,
          heading: heading,
          customerName: customerName,
          isCopy: isCopy,
          allowCustomerPrinter: allowCustomerPrinter,
          restoreCustomerPrinter: restoreCustomerPrinter,
          cancellationReason: cancellationReason));

  Future<PrintResult> _printKitchenReceipt(
    OrderModel order, {
    String? heading,
    String? customerName,
    bool isCopy = false,
    bool allowCustomerPrinter = false,
    bool restoreCustomerPrinter = true,
    String? cancellationReason,
  }) async {
    final configuredKitchen = await getSavedKitchenPrinter();
    final kitchenPrinter = configuredKitchen ??
        (allowCustomerPrinter ? await getSavedPrinter() : null);
    if (kitchenPrinter == null) return PrintResult.noDevice;

    final ok = await _connectToAddress(kitchenPrinter.address);
    if (!ok) return PrintResult.connectFailed;

    try {
      final width = configuredKitchen != null
          ? await getKitchenPaperWidth()
          : await getPaperWidth();
      final lineWidth = width == '80' ? 40 : 28;
      final List<int> ticket = [];
      ticket.addAll(_reset);
      ticket.addAll([0x1b, 0x4d, 0x00]); // Font A.
      ticket.addAll(_size1);
      void addText(String value,
          {bool bold = false, bool center = false, bool big = false}) {
        for (final line
            in kitchenLines(value, big ? lineWidth ~/ 2 : lineWidth)) {
          ticket.addAll(_line(line, bold: bold, center: center, big: big));
        }
      }

      addText('*** NOTA DAPUR ***', bold: true, center: true);
      if (isCopy || RegExp(r'^QR-[0-9a-f]{32}$').hasMatch(order.orderNumber)) {
        addText('SALINAN', bold: true, center: true);
        addText('JANGAN MASAK ULANG', center: true);
      }
      if (heading != null) addText(heading, bold: true, center: true);
      ticket.addAll(_lf);
      if (order.tableNumber != null && order.tableNumber!.trim().isNotEmpty) {
        addText(kitchenTableLabel(order.tableNumber!),
            bold: true, center: true);
      }
      if (customerName != null) addText('Nama: $customerName', bold: true);
      if (cancellationReason != null)
        addText('BATAL: $cancellationReason', bold: true);
      ticket.addAll(_divider(width: lineWidth));
      final orderNum = order.orderNumber.length > 8
          ? order.orderNumber.substring(order.orderNumber.length - 8)
          : order.orderNumber;
      addText('No: $orderNum');
      final created = AppUtils.safeParseDate(order.createdAt);
      addText('Tgl: ${AppUtils.formatDateTime(created)}');
      addText('Tipe: ${AppUtils.getOrderTypeLabel(order.orderType)}');
      if (order.cashierName != null && order.cashierName!.isNotEmpty) {
        addText('Kasir: ${order.cashierName}');
      }
      ticket.addAll(_divider(width: lineWidth));
      for (final item in order.items) {
        final qty = item.qty == item.qty.toInt()
            ? '${item.qty.toInt()}x'
            : '${item.qty}x';
        addText('$qty ${item.name}', bold: true, big: true);
        if (item.unit != null && item.unit!.isNotEmpty)
          addText('(${item.unit})');
        if (item.note != null && item.note!.isNotEmpty)
          addText('Catatan: ${item.note}', bold: true);
        ticket.addAll(_lf);
      }

      ticket.addAll(_divider(width: lineWidth));
      ticket.addAll(_line('Segera diproses!', center: true));
      ticket.addAll(_lf);
      ticket.addAll(_lf);
      ticket.addAll(_lf);
      ticket.addAll(_cut);

      final bool result = await PrintBluetoothThermal.writeBytes(ticket);
      debugPrint('🍳 [KITCHEN] writeBytes result: $result');

      final customerPrinter = await getSavedPrinter();
      if (restoreCustomerPrinter &&
          customerPrinter != null &&
          customerPrinter.address != kitchenPrinter.address) {
        await _connectToAddress(customerPrinter.address);
      }

      return result ? PrintResult.success : PrintResult.printFailed;
    } catch (e) {
      debugPrint('🍳 [KITCHEN] printKitchenReceipt error: $e');
      return PrintResult.printFailed;
    }
  }

  Future<PrintResult> printKitchenTestPage() =>
      _printQueue.run(() => _printKitchenTestPage());

  Future<PrintResult> _printKitchenTestPage() async {
    final kitchenPrinter = await getSavedKitchenPrinter();
    if (kitchenPrinter == null) return PrintResult.noDevice;

    final ok = await _connectToAddress(kitchenPrinter.address);
    if (!ok) return PrintResult.connectFailed;

    try {
      final width = await getKitchenPaperWidth();
      final lineWidth = width == '80' ? 42 : 32;
      final List<int> ticket = [];

      ticket.addAll(_reset);
      ticket.addAll(
          _line('TEST PRINTER DAPUR', bold: true, center: true, big: true));
      ticket.addAll(_divider(width: lineWidth));
      ticket.addAll(_line('Printer dapur terhubung!', center: true));
      ticket.addAll(_line('Lebar kertas: ${width}mm', center: true));
      ticket.addAll(_divider(width: lineWidth));
      ticket.addAll(_line('*** OK ***', bold: true, center: true));
      ticket.addAll(_lf);
      ticket.addAll(_lf);
      ticket.addAll(_lf);
      ticket.addAll(_cut);

      final bool result = await PrintBluetoothThermal.writeBytes(ticket);

      final customerPrinter = await getSavedPrinter();
      if (customerPrinter != null)
        await _connectToAddress(customerPrinter.address);

      return result ? PrintResult.success : PrintResult.printFailed;
    } catch (e) {
      debugPrint('🍳 [KITCHEN] testPage error: $e');
      return PrintResult.printFailed;
    }
  }

  // ── Print struk CUSTOMER ──────────────────────────────
  // Menggunakan effectiveStoreName, effectiveLogoUrl, dst. dari SettingsProvider
  // sehingga otomatis pakai setting per-cabang jika tersedia.
  Future<PrintResult> printReceipt(
          OrderModel order, SettingsProvider settings) =>
      _printQueue.run(() => _printReceipt(order, settings));

  Future<PrintResult> _printReceipt(
      OrderModel order, SettingsProvider settings) async {
    if (!await isConnected()) {
      final saved = await getSavedPrinter();
      if (saved == null) return PrintResult.noDevice;
      final ok = await connect(saved);
      if (!ok) return PrintResult.connectFailed;
    }

    try {
      final width = await getPaperWidth();
      final lineWidth = width == '80' ? 42 : 32;

      final List<int> ticket = [];
      ticket.addAll(_reset);

      // ── Header: pakai effective (per-cabang override global) ─────────────
      final headerName = settings.effectiveStoreName;
      final headerAddress = settings.effectiveStoreAddress;
      final headerPhone = settings.effectiveStorePhone;
      final headerFooter = settings.effectiveReceiptFooter;
      final headerLogo = settings.effectiveLogoUrl;

      debugPrint(
          '🖨️ [BT] headerName=$headerName addr=$headerAddress logo=$headerLogo');

      if (headerLogo.isNotEmpty) {
        try {
          final logoBytes = await _fetchAndConvertLogo(headerLogo, lineWidth);
          if (logoBytes != null && logoBytes.isNotEmpty) {
            ticket.addAll(logoBytes);
            debugPrint('🖨️ [BT] logo printed OK');
          }
        } catch (e) {
          debugPrint('🖨️ [BT] logo error: $e');
        }
      }

      ticket.addAll(_line(headerName, bold: true, center: true));
      if (headerAddress.isNotEmpty)
        ticket.addAll(_line(headerAddress, center: true));
      if (headerPhone.isNotEmpty)
        ticket.addAll(_line('Telp: $headerPhone', center: true));
      if (settings.receiptHeader.isNotEmpty)
        ticket.addAll(_line(settings.receiptHeader, center: true));

      ticket.addAll(_divider(width: lineWidth));

      // ── Info transaksi ───────────────────────────────────────────────────
      final orderNum = order.orderNumber.length > 12
          ? order.orderNumber.substring(order.orderNumber.length - 12)
          : order.orderNumber;
      ticket.addAll(_row('No', orderNum, totalWidth: lineWidth));
      if (order.dailySeq != null)
        ticket.addAll(_row('Struk ke', '#${order.dailySeq} hari ini',
            totalWidth: lineWidth));
      ticket.addAll(_row('Tgl',
          AppUtils.formatDateTime(AppUtils.safeParseDate(order.createdAt)),
          totalWidth: lineWidth));
      ticket.addAll(_row('Tipe', AppUtils.getOrderTypeLabel(order.orderType),
          totalWidth: lineWidth));
      if (order.tableNumber != null && order.tableNumber!.isNotEmpty)
        ticket.addAll(
            _row('Meja', 'Meja ${order.tableNumber}', totalWidth: lineWidth));
      if (order.cashierName != null && order.cashierName!.isNotEmpty)
        ticket.addAll(_row('Kasir', order.cashierName!, totalWidth: lineWidth));

      for (final field in order.memberReceiptRows) {
        ticket.addAll(_line('${field.key}: ${field.value}'));
      }
      ticket.addAll(_divider(width: lineWidth));

      // ── Items ────────────────────────────────────────────────────────────
      for (final item in order.items) {
        ticket.addAll(_line('${item.qty}x ${item.name}', bold: true));
        if (item.note != null && item.note!.isNotEmpty)
          ticket.addAll(_line('   * ${item.note}'));
        ticket.addAll(_row('   @${AppUtils.formatCurrency(item.price)}',
            AppUtils.formatCurrency(item.subtotal),
            totalWidth: lineWidth));
      }

      ticket.addAll(_divider(width: lineWidth));

      // ── Summary ──────────────────────────────────────────────────────────
      if (order.discountAmount > 0) {
        ticket.addAll(_row('Subtotal', AppUtils.formatCurrency(order.subtotal),
            totalWidth: lineWidth));
        // Tampilkan label diskon branch jika ada
        final diskonLabel = order.discountReceiptLabel(
            fallback: (order.memberNumber?.isNotEmpty != true &&
                    settings.branchDiskonEnabled)
                ? settings.branchDiskonLabel
                : 'Diskon');
        ticket.addAll(_row(
            diskonLabel, '-${AppUtils.formatCurrency(order.discountAmount)}',
            totalWidth: lineWidth));
      }
      if (order.taxAmount > 0)
        ticket.addAll(_row('Pajak ${order.taxPercent.toInt()}%',
            AppUtils.formatCurrency(order.taxAmount),
            totalWidth: lineWidth));
      if (order.serviceChargeAmount > 0)
        ticket.addAll(_row(
            'Service', AppUtils.formatCurrency(order.serviceChargeAmount),
            totalWidth: lineWidth));

      // Pembulatan — hanya tampilkan jika ada
      {
        // taxableAmount = subtotal - total discount (manual + branch)
        final taxableAmt = order.subtotal - order.discountAmount;
        final raw = taxableAmt + order.taxAmount + order.serviceChargeAmount;
        final roundDiff = order.total - raw;
        if (roundDiff.abs() >= 1)
          ticket.addAll(_row('Pembulatan',
              '${roundDiff >= 0 ? '+' : ''}${AppUtils.formatCurrency(roundDiff)}',
              totalWidth: lineWidth));
      }

      ticket.addAll(_line('=' * lineWidth));
      ticket.addAll(_line(
          _rowStr('TOTAL', AppUtils.formatCurrency(order.total),
              totalWidth: lineWidth),
          bold: true));
      ticket.addAll(_line('=' * lineWidth));

      // ── Pembayaran ───────────────────────────────────────────────────────
      ticket.addAll(_row(
          'Bayar', AppUtils.getPaymentMethodLabel(order.paymentMethod ?? ''),
          totalWidth: lineWidth));
      if (order.paymentMethod == 'cash') {
        ticket.addAll(_row('Terima', AppUtils.formatCurrency(order.paidAmount),
            totalWidth: lineWidth));
        ticket.addAll(_row(
            'Kembali', AppUtils.formatCurrency(order.changeAmount),
            totalWidth: lineWidth));
      }

      // ── Footer ───────────────────────────────────────────────────────────
      if (headerFooter.isNotEmpty) {
        ticket.addAll(_divider(width: lineWidth));
        ticket.addAll(_line(headerFooter, center: true));
      }
      ticket.addAll(_divider(width: lineWidth));
      ticket.addAll(_line('powered by kasirzela.id', center: true));
      ticket.addAll(_line('*** Terima Kasih ***', bold: true, center: true));
      ticket.addAll(_lf);
      ticket.addAll(_lf);
      ticket.addAll(_lf);
      ticket.addAll(_cut);

      final bool result = await PrintBluetoothThermal.writeBytes(ticket);
      debugPrint('🖨️ [BT] writeBytes result: $result');
      return result ? PrintResult.success : PrintResult.printFailed;
    } catch (e) {
      debugPrint('🖨️ [BT] printReceipt error: $e');
      return PrintResult.printFailed;
    }
  }

  Future<PrintResult> printTakeawayTicket(Map<String, dynamic> order) =>
      _printQueue.run(() => _printTakeawayTicket(order));

  Future<PrintResult> _printTakeawayTicket(Map<String, dynamic> order) async {
    final customer = order['print_kind'] == 'customer';
    final kitchen = customer ? null : await getSavedKitchenPrinter();
    final target = kitchen ?? await getSavedPrinter();
    if (target == null) return PrintResult.noDevice;
    if (!await _connectToAddress(target.address))
      return PrintResult.connectFailed;
    try {
      final paper = kitchen != null
          ? await getKitchenPaperWidth()
          : await getPaperWidth();
      final width = paper == '80' ? 40 : 28;
      final bytes = <int>[..._reset, 0x1b, 0x4d, 0x00];
      void line(String value, {bool bold = false, bool center = false}) {
        for (final row in kitchenLines(value, width)) {
          bytes.addAll(_line(row, bold: bold, center: center));
        }
      }

      line(order['branch_name']?.toString() ?? 'Kasir Zela',
          bold: true, center: true);
      final manuallyChecked = order['flow'] == 'order_first';
      line(customer ? 'STRUK PELANGGAN' : 'TIKET DAPUR',
          bold: true, center: true);
      line(manuallyChecked ? 'PESANAN TAKEAWAY' : 'TAKEAWAY - LUNAS',
          bold: true, center: true);
      if (order['copy'] == true)
        line(customer ? 'SALINAN PELANGGAN' : 'SALINAN - JANGAN MASAK ULANG',
            bold: true, center: true);
      final queue = order['queue_number'] as Map;
      line('ANTREAN TA-${queue['number'].toString().padLeft(3, '0')}',
          bold: true, center: true);
      line(queue['day'].toString(), center: true);
      bytes.addAll(_divider(width: width));
      line('Nama: ${order['name']}');
      line('HP: ${order['phone']}');
      line('Kode: ${order['id'].toString().substring(0, 8).toUpperCase()}');
      bytes.addAll(_divider(width: width));
      for (final item in order['items'] as List) {
        line('${item['quantity']}x ${item['item_name']}', bold: true);
        line(AppUtils.formatCurrency((item['price'] as num).toDouble() *
            (item['quantity'] as num).toDouble()));
        if (item['note']?.toString().isNotEmpty == true)
          line('Catatan: ${item['note']}');
      }
      bytes.addAll(_divider(width: width));
      for (final field in {
        'Subtotal': 'subtotal',
        'Diskon': 'discount',
        'Potongan unik': 'unique_discount',
        'Kode unik (+)': 'unique_addition',
        'Pajak': 'tax',
        'Service': 'service',
        'Pembulatan': 'rounding'
      }.entries) {
        final amount = (order[field.value] as num?)?.toDouble() ?? 0;
        if (amount != 0)
          line('${field.key}: ${AppUtils.formatCurrency(amount)}');
      }
      line(
          'TOTAL: ${AppUtils.formatCurrency((order['total'] as num).toDouble())}',
          bold: true);
      line(
          manuallyChecked
              ? (order['payment_mode'] == 'cash'
                  ? 'METODE: CASH'
                  : 'METODE: QRIS MANDIRI')
              : order['payment_mode'] == 'cash'
                  ? 'CASH - LUNAS'
                  : 'QRIS MANDIRI - LUNAS',
          bold: true);
      if (manuallyChecked) {
        line('PEMBAYARAN DICEK MANUAL', bold: true, center: true);
        line('Tiket pesanan, bukan bukti lunas.', center: true);
      }
      if (!manuallyChecked && order['payment_mode'] == 'cash') {
        line(
            'Tunai: ${AppUtils.formatCurrency((order['cash_received'] as num).toDouble())}');
        line(
            'Kembali: ${AppUtils.formatCurrency((order['change_amount'] as num).toDouble())}');
      }
      line('Terima kasih!', center: true);
      bytes.addAll([..._lf, ..._lf, ..._lf, ..._cut]);
      return await PrintBluetoothThermal.writeBytes(bytes)
          ? PrintResult.success
          : PrintResult.printFailed;
    } catch (_) {
      return PrintResult.printFailed;
    } finally {
      if (!customer) {
        final saved = await getSavedPrinter();
        if (saved != null && saved.address != target.address) {
          await _connectToAddress(saved.address);
        }
      }
    }
  }

  Future<PrintResult> printTestPage() =>
      _printQueue.run(() => _printTestPage());

  Future<PrintResult> _printTestPage() async {
    if (!await isConnected()) {
      final saved = await getSavedPrinter();
      if (saved == null) return PrintResult.noDevice;
      final ok = await connect(saved);
      if (!ok) return PrintResult.connectFailed;
    }

    try {
      final width = await getPaperWidth();
      final lineWidth = width == '80' ? 42 : 32;
      final List<int> ticket = [];

      ticket.addAll(_reset);
      ticket.addAll(_line('TEST PRINT', bold: true, center: true, big: true));
      ticket.addAll(_line('POS Kasir App', center: true));
      ticket.addAll(_divider(width: lineWidth));
      ticket.addAll(_line('Printer terhubung!', center: true));
      ticket.addAll(_line('Lebar kertas: ${width}mm', center: true));
      ticket.addAll(_divider(width: lineWidth));
      ticket.addAll(_line('*** OK ***', bold: true, center: true));
      ticket.addAll(_lf);
      ticket.addAll(_lf);
      ticket.addAll(_lf);
      ticket.addAll(_cut);

      final bool result = await PrintBluetoothThermal.writeBytes(ticket);
      return result ? PrintResult.success : PrintResult.printFailed;
    } catch (e) {
      debugPrint('🖨️ [BT] testPage error: $e');
      return PrintResult.printFailed;
    }
  }

  // ── Build teks struk (fallback share) ─────────────────
  String buildReceiptText(OrderModel order, SettingsProvider settings) {
    final sb = StringBuffer();
    // Gunakan effective (per-cabang)
    sb.writeln(settings.effectiveStoreName);
    if (settings.effectiveStoreAddress.isNotEmpty)
      sb.writeln(settings.effectiveStoreAddress);
    if (settings.effectiveStorePhone.isNotEmpty)
      sb.writeln('Telp: ${settings.effectiveStorePhone}');
    sb.writeln('--------------------------------');
    sb.writeln('No: ${order.orderNumber}');
    if (order.dailySeq != null)
      sb.writeln('Struk ke-${order.dailySeq} hari ini');
    sb.writeln(
        'Tgl: ${AppUtils.formatDateTime(AppUtils.safeParseDate(order.createdAt))}');
    if (order.cashierName != null && order.cashierName!.isNotEmpty)
      sb.writeln('Kasir: ${order.cashierName}');
    for (final field in order.memberReceiptRows) {
      sb.writeln('${field.key}: ${field.value}');
    }
    sb.writeln('--------------------------------');
    for (final item in order.items) {
      sb.writeln('${item.qty}x ${item.name}');
      sb.writeln(
          '   ${AppUtils.formatCurrency(item.price)} = ${AppUtils.formatCurrency(item.subtotal)}');
      if (item.note != null && item.note!.isNotEmpty)
        sb.writeln('   *${item.note}');
    }
    sb.writeln('--------------------------------');
    if (order.discountAmount > 0) {
      sb.writeln('Subtotal: ${AppUtils.formatCurrency(order.subtotal)}');
      final label = order.discountReceiptLabel(
          fallback: (order.memberNumber?.isNotEmpty != true &&
                  settings.branchDiskonEnabled)
              ? settings.branchDiskonLabel
              : 'Diskon');
      sb.writeln('$label  : -${AppUtils.formatCurrency(order.discountAmount)}');
    }
    if (order.taxAmount > 0)
      sb.writeln(
          'Pajak ${order.taxPercent.toInt()}%: ${AppUtils.formatCurrency(order.taxAmount)}');
    sb.writeln('================================');
    sb.writeln('TOTAL: ${AppUtils.formatCurrency(order.total)}');
    sb.writeln('================================');
    sb.writeln(
        'Bayar: ${AppUtils.getPaymentMethodLabel(order.paymentMethod ?? '')}');
    if (order.paymentMethod == 'cash') {
      sb.writeln('Terima : ${AppUtils.formatCurrency(order.paidAmount)}');
      sb.writeln('Kembali: ${AppUtils.formatCurrency(order.changeAmount)}');
    }
    final footer = settings.effectiveReceiptFooter;
    if (footer.isNotEmpty) sb.writeln(footer);
    sb.writeln('Terima kasih!');
    return sb.toString();
  }
}

class _CachedLogo {
  final List<int> bytes;
  final DateTime created;
  _CachedLogo(this.bytes, this.created);
}
