import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../features/auth/presentation/providers/auth_provider.dart';
import '../../features/qr_ordering/qr_order_service.dart';
import '../config/supabase_config.dart';
import '../utils/app_constants.dart';
import 'order_push_access.dart';
export 'order_push_access.dart';

class OrderPushHost extends StatefulWidget {
  final Widget child;
  final void Function(String kind) onOpen;
  const OrderPushHost({super.key, required this.child, required this.onOpen});
  @override
  State<OrderPushHost> createState() => _OrderPushHostState();
}

class _OrderPushHostState extends State<OrderPushHost>
    with WidgetsBindingObserver {
  static const channel = MethodChannel('kasirzela/order_push');
  Timer? timer;
  StreamSubscription<dynamic>? authEvents;
  String binding = 'uninitialized', installation = '';
  DateTime refreshed = DateTime.fromMillisecondsSinceEpoch(0);
  bool busy = false, foreground = true;
  Map<dynamic, dynamic>? pendingTap;

  @override
  void initState() {
    super.initState();
    if (!Platform.isAndroid) return;
    WidgetsBinding.instance.addObserver(this);
    channel.setMethodCallHandler((call) async {
      if (call.method == 'tap' && call.arguments is Map) {
        pendingTap = Map<dynamic, dynamic>.from(call.arguments as Map);
        unawaited(refresh());
      }
    });
    authEvents = SupabaseConfig.client.auth.onAuthStateChange.listen((event) {
      if (SupabaseConfig.client.auth.currentUser == null) {
        OrderPushAccess.ready = false;
        pendingTap = null;
        unawaited(channel.invokeMethod('bind', {'account': '', 'branch': ''}));
      }
      unawaited(refresh());
    });
    timer = Timer.periodic(const Duration(seconds: 5), (_) {
      if (foreground) unawaited(refresh());
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => refresh());
  }

  Future<void> refresh() async {
    if (busy || !mounted || !Platform.isAndroid) return;
    busy = true;
    try {
      final client = SupabaseConfig.client;
      final prefs = await SharedPreferences.getInstance();
      final auth = context.read<AuthProvider>();
      final account = client.auth.currentUser?.id ?? '';
      final branch = prefs.getString(AppConstants.keyBranchId) ?? '';
      final active = account.isNotEmpty &&
          branch.isNotEmpty &&
          auth.isLoggedIn &&
          !auth.isRetailMode &&
          OrderPushAccess.ready;
      final next = active ? '$account/$branch' : '';
      installation =
          prefs.getString('order_push_installation') ?? qrAttemptId();
      await prefs.setString('order_push_installation', installation);
      if (next != binding) {
        // Clear the native account/branch filter before a network operation.
        await channel.invokeMethod('bind', {'account': '', 'branch': ''});
        binding = next;
        refreshed = DateTime.fromMillisecondsSinceEpoch(0);
      }
      if (!active) {
        if (account.isNotEmpty && refreshed.year == 1970) {
          await client.rpc('app_order_push_device', params: {
            'p_installation_id': installation,
            'p_branch_id': null,
            'p_token': null,
            'p_enabled': false,
          }).timeout(const Duration(seconds: 12));
          refreshed = DateTime.now();
        }
        return;
      }
      pendingTap ??= await channel.invokeMapMethod<dynamic, dynamic>('takeTap');
      final tap = pendingTap;
      if (tap != null) {
        pendingTap = null;
        if (tap['account'] == account &&
            tap['branch'] == branch &&
            ['table', 'takeaway'].contains(tap['kind'])) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted && binding == next && OrderPushAccess.ready) {
              widget.onOpen(tap['kind'] as String);
            }
          });
        }
      }
      if (DateTime.now().difference(refreshed) < const Duration(minutes: 15)) {
        return;
      }
      if (!(prefs.getBool('order_push_permission_asked') ?? false)) {
        await prefs.setBool('order_push_permission_asked', true);
        await Permission.notification.request();
      }
      final allowed = await Permission.notification.isGranted;
      if (!allowed) {
        await client.rpc('app_order_push_device', params: {
          'p_installation_id': installation,
          'p_branch_id': null,
          'p_token': null,
          'p_enabled': false,
        }).timeout(const Duration(seconds: 12));
        refreshed = DateTime.now();
        return;
      }
      final token = await channel
          .invokeMethod<String>('token')
          .timeout(const Duration(seconds: 12));
      if (token == null ||
          token.isEmpty ||
          !mounted ||
          client.auth.currentUser?.id != account ||
          prefs.getString(AppConstants.keyBranchId) != branch ||
          !OrderPushAccess.ready) {
        return;
      }
      await client.rpc('app_order_push_device', params: {
        'p_installation_id': installation,
        'p_branch_id': branch,
        'p_token': token,
        'p_enabled': true,
      }).timeout(const Duration(seconds: 12));
      if (!mounted ||
          client.auth.currentUser?.id != account ||
          prefs.getString(AppConstants.keyBranchId) != branch ||
          !OrderPushAccess.ready) {
        return;
      }
      await channel
          .invokeMethod('bind', {'account': account, 'branch': branch});
      refreshed = DateTime.now();
    } catch (_) {
      // Optional push registration never blocks checkout, login or order sync.
      refreshed = DateTime.now().subtract(const Duration(minutes: 14));
    } finally {
      busy = false;
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    foreground = state == AppLifecycleState.resumed;
    if (foreground) {
      refreshed = DateTime.fromMillisecondsSinceEpoch(0);
      unawaited(refresh());
    }
  }

  @override
  void dispose() {
    timer?.cancel();
    authEvents?.cancel();
    if (Platform.isAndroid) {
      channel.setMethodCallHandler(null);
      WidgetsBinding.instance.removeObserver(this);
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
