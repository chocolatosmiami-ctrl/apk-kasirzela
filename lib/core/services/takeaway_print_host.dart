import 'dart:async';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../features/auth/presentation/providers/auth_provider.dart';
import '../../features/qr_ordering/takeaway_auto_print.dart';
import 'order_push_access.dart';

class TakeawayPrintHost extends StatefulWidget {
  final Widget child;
  const TakeawayPrintHost({super.key, required this.child});
  @override
  State<TakeawayPrintHost> createState() => _TakeawayPrintHostState();
}

class _TakeawayPrintHostState extends State<TakeawayPrintHost>
    with WidgetsBindingObserver {
  Timer? timer;
  bool foreground = true;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    timer = Timer.periodic(const Duration(seconds: 5), (_) => tick());
    WidgetsBinding.instance.addPostFrameCallback((_) => tick());
  }

  void tick() {
    if (!mounted || !foreground || !OrderPushAccess.ready) return;
    final auth = context.read<AuthProvider>();
    if (auth.isLoggedIn && !auth.isRetailMode) {
      unawaited(TakeawayAutoPrint.instance.poll());
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    foreground = state == AppLifecycleState.resumed;
    if (foreground) tick();
  }

  @override
  void dispose() {
    timer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
