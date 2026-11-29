import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:invontaire_local/constant/app_theme.dart';
import 'package:invontaire_local/constant/color.dart';

/// Matches the legacy "/ Qte X" suffix embedded in product names.
final RegExp _qtySuffix = RegExp(r'/\s*Qte\s*[:=]?\s*(\d+)\s*$', caseSensitive: false);

/// Display-only: product designation without the legacy "/ Qte X" suffix.
String cleanDesignation(String? name) => (name ?? '').replaceAll(_qtySuffix, '').trim();

/// Display-only: the quantity carried in the "/ Qte X" suffix, or null.
String? qtyFromDesignation(String? name) => _qtySuffix.firstMatch(name ?? '')?.group(1);

final NumberFormat _frNumber = NumberFormat('#,##0.##', 'fr_FR');

/// French number display: `10 000`, `1 250,5` (plain space separator, no trailing zeros).
String formatFrNumber(num? value) {
  if (value == null) return '0';
  return _frNumber.format(value).replaceAll('\u00A0', ' ').replaceAll('\u202F', ' ');
}

/// White surface with a 1px slate border and 16px corners.
class AppCard extends StatelessWidget {
  final Widget child;
  final EdgeInsetsGeometry padding;
  final VoidCallback? onTap;
  final Color? borderColor;
  final Color? color;

  const AppCard({super.key, required this.child, this.padding = const EdgeInsets.all(16), this.onTap, this.borderColor, this.color});

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(AppRadius.card);
    return Material(
      color: color ?? AppColor.surface,
      shape: RoundedRectangleBorder(borderRadius: radius, side: BorderSide(color: borderColor ?? AppColor.border)),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(padding: padding, child: child),
      ),
    );
  }
}

/// Small rounded label, e.g. status or metadata chip.
class AppPill extends StatelessWidget {
  final String label;
  final IconData? icon;
  final Color foreground;
  final Color background;
  final bool tabular;

  const AppPill({
    super.key,
    required this.label,
    this.icon,
    this.foreground = AppColor.textMuted,
    this.background = AppColor.background,
    this.tabular = false,
  });

  const AppPill.success({super.key, required this.label, this.icon, this.tabular = false})
    : foreground = AppColor.success,
      background = AppColor.successSoft;

  const AppPill.warning({super.key, required this.label, this.icon, this.tabular = false})
    : foreground = AppColor.warning,
      background = AppColor.warningSoft;

  const AppPill.danger({super.key, required this.label, this.icon, this.tabular = false})
    : foreground = AppColor.danger,
      background = AppColor.dangerSoft;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(color: background, borderRadius: BorderRadius.circular(AppRadius.pill)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[Icon(icon, size: 14, color: foreground), const SizedBox(width: 5)],
          Flexible(
            child: Text(
              label,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: foreground,
                fontFeatures: tabular ? AppText.tabular : null,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// "# prdNo" product code badge.
class CodeBadge extends StatelessWidget {
  final String code;
  const CodeBadge(this.code, {super.key});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: AppColor.primarySoft,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text('# $code', style: AppText.code),
    );
  }
}

/// Dedicated QTÉ badge — used ONLY in the QR ticket generation list.
class QtyBadge extends StatelessWidget {
  final String qty;
  const QtyBadge(this.qty, {super.key});

  @override
  Widget build(BuildContext context) {
    return Container(
      constraints: const BoxConstraints(minWidth: 56),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: AppColor.warningSoft,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: AppColor.warning.withValues(alpha: 0.25)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Text(
            'QTÉ',
            style: TextStyle(fontSize: 10, fontWeight: FontWeight.w800, color: AppColor.warning, letterSpacing: 0.8),
          ),
          Text(
            qty,
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: AppColor.black, fontFeatures: AppText.tabular),
          ),
        ],
      ),
    );
  }
}

/// Rounded square icon used as a leading visual.
class IconTile extends StatelessWidget {
  final IconData icon;
  final Color color;
  final Color background;
  final double size;

  const IconTile({super.key, required this.icon, this.color = AppColor.primaryColor, this.background = AppColor.primarySoft, this.size = 48});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(color: background, borderRadius: BorderRadius.circular(12)),
      child: Icon(icon, color: color, size: size * 0.5),
    );
  }
}

class EmptyState extends StatelessWidget {
  final IconData icon;
  final String title;
  final String? subtitle;

  const EmptyState({super.key, required this.icon, required this.title, this.subtitle});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 48, horizontal: 24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconTile(icon: icon, size: 72, color: AppColor.grey, background: AppColor.surface),
          const SizedBox(height: 16),
          Text(title, style: AppText.heading, textAlign: TextAlign.center),
          if (subtitle != null) ...[
            const SizedBox(height: 6),
            Text(subtitle!, style: AppText.muted, textAlign: TextAlign.center),
          ],
        ],
      ),
    );
  }
}

/// Standard back button for app bars.
class AppBackButton extends StatelessWidget {
  final VoidCallback onPressed;
  const AppBackButton({super.key, required this.onPressed});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(left: 8),
      child: IconButton(
        onPressed: onPressed,
        tooltip: 'Retour',
        style: IconButton.styleFrom(
          backgroundColor: AppColor.surface,
          minimumSize: const Size(44, 44),
          side: const BorderSide(color: AppColor.border),
        ),
        icon: const Icon(Icons.arrow_back_rounded, color: AppColor.black),
      ),
    );
  }
}

/// Two-line app bar title: headline + context subtitle.
class AppBarTitle extends StatelessWidget {
  final String title;
  final String? subtitle;
  const AppBarTitle({super.key, required this.title, this.subtitle});

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(title, style: AppText.title, overflow: TextOverflow.ellipsis),
        if (subtitle != null && subtitle!.isNotEmpty) Text(subtitle!, style: AppText.muted, overflow: TextOverflow.ellipsis),
      ],
    );
  }
}
