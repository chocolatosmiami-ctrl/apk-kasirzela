import 'dart:convert';
import 'dart:math';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import '../../core/config/supabase_config.dart';
import '../../core/utils/app_constants.dart';

String qrRandomToken() => List.generate(32,
        (_) => Random.secure().nextInt(256).toRadixString(16).padLeft(2, '0'))
    .join();
String qrAttemptId() {
  final b = List.generate(16, (_) => Random.secure().nextInt(256));
  b[6] = (b[6] & 15) | 64;
  b[8] = (b[8] & 63) | 128;
  final s = b.map((v) => v.toRadixString(16).padLeft(2, '0')).join();
  return '${s.substring(0, 8)}-${s.substring(8, 12)}-${s.substring(12, 16)}-${s.substring(16, 20)}-${s.substring(20)}';
}

class QrOrderService {
  final String path;
  QrOrderService({this.path = '/api/dine-in/staff'});
  Future<Map<String, dynamic>> call(String action,
      [Map<String, dynamic> data = const {}]) async {
    final client = SupabaseConfig.client,
        prefs = await SharedPreferences.getInstance();
    final account = client.auth.currentUser?.id,
        session = client.auth.currentSession;
    final branch = prefs.getString(AppConstants.keyBranchId) ?? '';
    if (account == null || session == null || branch.isEmpty)
      throw StateError('Login dan pilih cabang terlebih dahulu.');
    final result = await http
        .post(Uri.parse('${SupabaseConfig.supabaseUrl}$path'),
            headers: {
              'Authorization': 'Bearer ${session.accessToken}',
              'Content-Type': 'application/json'
            },
            body: jsonEncode({
              'action': action,
              'data': {
                ...data,
                'branch_id': branch,
                if (path == '/api/takeaway/staff') 'flow_version': 2
              }
            }))
        .timeout(Duration(seconds: action == 'list' ? 30 : 15));
    if (client.auth.currentUser?.id != account ||
        prefs.getString(AppConstants.keyBranchId) != branch)
      throw StateError('Akun atau cabang telah berubah.');
    final body = jsonDecode(result.body);
    if (result.statusCode != 200 || body is! Map)
      throw StateError(body is Map
          ? (body['error']?.toString() ==
                  'Alasan atau status pesanan tidak valid'
              ? 'Pesanan berubah atau meja sudah masuk pembayaran. Muat ulang dan periksa status meja.'
              : body['error']?.toString() ?? 'Layanan QR belum tersedia.')
          : 'Layanan QR belum tersedia.');
    return Map<String, dynamic>.from(body);
  }

  Future<Map<String, dynamic>> manualClose(String visitId,
      List<Map<String, dynamic>> expected, String reason) async {
    final client = SupabaseConfig.client;
    final account = client.auth.currentUser?.id;
    final prefs = await SharedPreferences.getInstance();
    final branch = prefs.getString(AppConstants.keyBranchId) ?? '';
    if (account == null || branch.isEmpty)
      throw StateError('Login dan pilih cabang dahulu.');
    final result = await client.rpc('app_qr_manual_close', params: {
      'p_branch_id': branch,
      'p_visit_id': visitId,
      'p_operation_id': qrAttemptId(),
      'p_expected': expected,
      'p_reason': reason,
    }).timeout(const Duration(seconds: 18));
    if (client.auth.currentUser?.id != account ||
        prefs.getString(AppConstants.keyBranchId) != branch) {
      throw StateError('Akun atau cabang berubah. Muat ulang pesanan.');
    }
    return Map<String, dynamic>.from(result as Map);
  }

  Future<String> deviceId() async {
    final prefs = await SharedPreferences.getInstance();
    final existing = prefs.getString('qr_cashier_device');
    if (existing != null) return existing;
    final value = qrRandomToken();
    await prefs.setString('qr_cashier_device', value);
    return value;
  }

  Future<Map<String, dynamic>> change(
      String action, String visitId, Map<String, dynamic> data,
      {String? operationId}) async {
    final client = SupabaseConfig.client;
    final account = client.auth.currentUser?.id;
    final prefs = await SharedPreferences.getInstance();
    final branch = prefs.getString(AppConstants.keyBranchId) ?? '';
    if (account == null || branch.isEmpty)
      throw StateError('Login dan pilih cabang dahulu.');
    final result = await client.rpc('app_qr_staff_change', params: {
      'p_branch_id': branch,
      'p_visit_id': visitId,
      'p_action': action,
      'p_operation_id': operationId ?? qrAttemptId(),
      'p_data': data,
    }).timeout(const Duration(seconds: 18));
    if (client.auth.currentUser?.id != account ||
        prefs.getString(AppConstants.keyBranchId) != branch) {
      throw StateError('Akun atau cabang berubah. Muat ulang pesanan.');
    }
    return Map<String, dynamic>.from(result as Map);
  }
}
