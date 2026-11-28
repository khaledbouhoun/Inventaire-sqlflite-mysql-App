import 'package:flutter/material.dart';
import 'package:invontaire_local/constant/app_theme.dart';
import 'package:invontaire_local/constant/color.dart';
import 'package:invontaire_local/view/widget/ui_kit.dart';

/// Quick-action navigation card for the home dashboard.
class GotoWidget extends StatelessWidget {
  final VoidCallback? onTap;
  final String text;
  final String? subtitle;
  final IconData icon;
  final Color color;
  final Color background;

  const GotoWidget({
    super.key,
    required this.text,
    required this.onTap,
    this.subtitle,
    this.icon = Icons.arrow_forward_rounded,
    this.color = AppColor.primaryColor,
    this.background = AppColor.primarySoft,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: AppCard(
        onTap: onTap,
        padding: const EdgeInsets.all(16),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 64),
          child: Row(
            children: [
              IconTile(icon: icon, color: color, background: background, size: 52),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(text, style: AppText.heading.copyWith(fontSize: 17)),
                    if (subtitle != null) ...[const SizedBox(height: 2), Text(subtitle!, style: AppText.muted)],
                  ],
                ),
              ),
              const Icon(Icons.chevron_right_rounded, color: AppColor.grey, size: 28),
            ],
          ),
        ),
      ),
    );
  }
}
