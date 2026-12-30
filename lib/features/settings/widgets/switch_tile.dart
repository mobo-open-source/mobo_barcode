import 'package:flutter/material.dart';
import 'package:hugeicons/hugeicons.dart';
import '../../../shared/widgets/toggles/mobo_toggle.dart';
import 'package:mobo_barcode/core/theme/app_surfaces.dart';

/// A settings list tile with an icon, title, subtitle, and a [MoboToggle] for boolean preferences.
class SwitchTile extends StatelessWidget {
  final String title;
  final String subtitle;
  final List<List<dynamic>> icon;
  final bool value;
  final Function(bool)? onChanged;

  const SwitchTile({
    super.key,
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.value,
    this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final surfaces = context.surfaces;

    return ListTile(
      leading: HugeIcon(icon: icon, color: surfaces.textSecondary),
      title: Text(
        title,
        style: TextStyle(
          fontWeight: FontWeight.w500,
          color: surfaces.textPrimary,
        ),
      ),
      subtitle: Text(
        subtitle,
        style: TextStyle(
          fontSize: 13,
          color: surfaces.textSecondary,
        ),
      ),
      trailing: MoboToggle(
        value: value,
        onChanged: onChanged,
      ),
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
    );
  }
}
