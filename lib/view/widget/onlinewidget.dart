import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:invontaire_local/constant/app_theme.dart';
import 'package:invontaire_local/constant/color.dart';
import 'package:invontaire_local/controoler/app_controller.dart';
import 'package:invontaire_local/controoler/home_controller.dart';
import 'package:invontaire_local/view/widget/ui_kit.dart';

/// Forces a connectivity re-check; refreshes Home data when back online.
Future<void> _recheck(AppController c) async {
  final online = await c.verifyOnline();
  if (online && Get.isRegistered<HomeController>()) {
    await Get.find<HomeController>().onRefresh();
  }
}

enum _SyncState { uploading, online, offline }

class _SyncStyle {
  final Color fg;
  final Color bg;
  final IconData icon;
  final String label;
  const _SyncStyle(this.fg, this.bg, this.icon, this.label);
}

_SyncState _stateOf(AppController c) {
  if (c.isUploading.value) return _SyncState.uploading;
  return c.isOnline.value ? _SyncState.online : _SyncState.offline;
}

_SyncStyle _styleOf(_SyncState s) {
  switch (s) {
    case _SyncState.uploading:
      return const _SyncStyle(AppColor.primaryColor, AppColor.primarySoft, Icons.cloud_sync_rounded, 'Synchronisation…');
    case _SyncState.online:
      return const _SyncStyle(AppColor.success, AppColor.successSoft, Icons.cloud_done_rounded, 'En ligne');
    case _SyncState.offline:
      return const _SyncStyle(AppColor.danger, AppColor.dangerSoft, Icons.cloud_off_rounded, 'Hors ligne');
  }
}

/// Full-width sync status banner (login screen).
class OnlineLoginWidget extends StatelessWidget {
  const OnlineLoginWidget({super.key});

  @override
  Widget build(BuildContext context) {
    final controller = Get.find<AppController>();
    return Obx(() {
      final st = _styleOf(_stateOf(controller));
      return AnimatedContainer(
        duration: const Duration(milliseconds: 250),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        decoration: BoxDecoration(color: st.bg, borderRadius: BorderRadius.circular(AppRadius.pill)),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            _Dot(color: st.fg, animate: controller.isUploading.value),
            const SizedBox(width: 8),
            Icon(st.icon, size: 18, color: st.fg),
            const SizedBox(width: 6),
            Text(
              st.label,
              style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: st.fg),
            ),
          ],
        ),
      );
    });
  }
}

/// Compact status pill for app bars, showing pending items when present.
class OnlineWidget extends StatelessWidget {
  const OnlineWidget({super.key});

  @override
  Widget build(BuildContext context) {
    final controller = Get.find<AppController>();
    return Obx(() {
      final st = _styleOf(_stateOf(controller));
      final pending = controller.countInvontaies.value + controller.countGestQr.value;
      return Padding(
        padding: const EdgeInsets.only(right: 12),
        child: Center(
          child: GestureDetector(
            onTap: () => _recheck(controller),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
              decoration: BoxDecoration(color: st.bg, borderRadius: BorderRadius.circular(AppRadius.pill)),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _Dot(color: st.fg, animate: controller.isUploading.value),
                  const SizedBox(width: 6),
                  Text(
                    st.label,
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: st.fg),
                  ),
                  if (pending > 0) ...[const SizedBox(width: 6), _CountBubble(count: pending, color: st.fg)],
                ],
              ),
            ),
          ),
        ),
      );
    });
  }
}

/// Icon-only sync indicator; shows [count] pending items while uploading.
class MiniOnlineWidget extends StatelessWidget {
  const MiniOnlineWidget({super.key, this.count});

  final RxInt? count;

  @override
  Widget build(BuildContext context) {
    final controller = Get.find<AppController>();
    return Obx(() {
      final state = _stateOf(controller);
      final st = _styleOf(state);
      final n = count?.value ?? 0;
      return Padding(
        padding: const EdgeInsets.only(right: 12),
        child: Tooltip(
          message: st.label,
          child: GestureDetector(
            onTap: () => _recheck(controller),
            child: Container(
              height: 44,
              constraints: const BoxConstraints(minWidth: 44),
              padding: const EdgeInsets.symmetric(horizontal: 10),
              decoration: BoxDecoration(color: st.bg, borderRadius: BorderRadius.circular(AppRadius.pill)),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(st.icon, size: 20, color: st.fg),
                  if (state == _SyncState.uploading) ...[
                    const SizedBox(width: 6),
                    Text(
                      formatFrNumber(n),
                      style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: st.fg, fontFeatures: AppText.tabular),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      );
    });
  }
}

class _CountBubble extends StatelessWidget {
  final int count;
  final Color color;
  const _CountBubble({required this.count, required this.color});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
      decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(AppRadius.pill)),
      child: Text(
        formatFrNumber(count),
        style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: Colors.white, fontFeatures: AppText.tabular),
      ),
    );
  }
}

class _Dot extends StatefulWidget {
  final Color color;
  final bool animate;
  const _Dot({required this.color, required this.animate});

  @override
  State<_Dot> createState() => _DotState();
}

class _DotState extends State<_Dot> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 900));

  @override
  void initState() {
    super.initState();
    if (widget.animate) _c.repeat(reverse: true);
  }

  @override
  void didUpdateWidget(covariant _Dot oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.animate && !_c.isAnimating) {
      _c.repeat(reverse: true);
    } else if (!widget.animate && _c.isAnimating) {
      _c.stop();
      _c.value = 1;
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FadeTransition(
      opacity: widget.animate ? Tween<double>(begin: 0.3, end: 1).animate(_c) : const AlwaysStoppedAnimation(1),
      child: Container(
        width: 8,
        height: 8,
        decoration: BoxDecoration(color: widget.color, shape: BoxShape.circle),
      ),
    );
  }
}
