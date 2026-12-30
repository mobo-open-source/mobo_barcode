import 'package:flutter/material.dart';
import 'package:hugeicons/hugeicons.dart';

import '../../../../core/theme/app_surfaces.dart';
import '../../../../shared/widgets/toggles/mobo_toggle.dart';

/// The lots chosen for a scrap — Odoo 20's many2many tags — each with a button to
/// take it out again.
class ScrapLotChips extends StatelessWidget {
  final List<ScrapChip> chips;
  final ValueChanged<ScrapChip> onRemove;

  const ScrapLotChips({super.key, required this.chips, required this.onRemove});

  @override
  Widget build(BuildContext context) {
    if (chips.isEmpty) return const SizedBox.shrink();
    final primary = Theme.of(context).primaryColor;
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          for (final chip in chips)
            Container(
              key: Key('scrap-lot-${chip.id}'),
              padding: const EdgeInsets.only(left: 12, right: 4, top: 4, bottom: 4),
              decoration: BoxDecoration(
                color: primary.withValues(alpha: 0.10),
                borderRadius: BorderRadius.circular(20),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    chip.name,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: primary,
                    ),
                  ),
                  InkWell(
                    key: Key('scrap-lot-remove-${chip.id}'),
                    onTap: () => onRemove(chip),
                    customBorder: const CircleBorder(),
                    child: Padding(
                      padding: const EdgeInsets.all(6),
                      child: HugeIcon(
                        icon: HugeIcons.strokeRoundedCancel01,
                        size: 14,
                        color: primary,
                      ),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

/// A lot as the chips show it.
class ScrapChip {
  final int id;
  final String name;
  const ScrapChip(this.id, this.name);
}

/// "Replenish Quantities": a card with the toggle on its right.
class ScrapSwitchRow extends StatelessWidget {
  final String title;
  final String? subtitle;
  final bool value;
  final ValueChanged<bool>? onChanged;

  const ScrapSwitchRow({
    super.key,
    required this.title,
    required this.value,
    required this.onChanged,
    this.subtitle,
  });

  @override
  Widget build(BuildContext context) {
    final surfaces = context.surfaces;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: BoxDecoration(
        color: surfaces.card,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: surfaces.border),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                    color: surfaces.textPrimary,
                  ),
                ),
                if (subtitle != null) ...[
                  const SizedBox(height: 2),
                  Text(
                    subtitle!,
                    style: TextStyle(fontSize: 12, color: surfaces.textSecondary),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: 12),
          MoboToggle(
            key: const Key('scrap-replenish'),
            value: value,
            onChanged: onChanged,
          ),
        ],
      ),
    );
  }
}

/// Which order the scrap is from: a quiet line under the app bar, so the screen
/// says what it is for.
class ScrapOrderBanner extends StatelessWidget {
  final String orderName;

  const ScrapOrderBanner({super.key, required this.orderName});

  @override
  Widget build(BuildContext context) {
    final surfaces = context.surfaces;
    final primary = Theme.of(context).primaryColor;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: primary.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          HugeIcon(icon: HugeIcons.strokeRoundedFactory, size: 18, color: primary),
          const SizedBox(width: 10),
          Expanded(
            child: Text.rich(
              TextSpan(
                text: 'Scrapping from ',
                style: TextStyle(fontSize: 13, color: surfaces.textSecondary),
                children: [
                  TextSpan(
                    text: orderName,
                    style: TextStyle(
                      fontWeight: FontWeight.w700,
                      color: surfaces.textPrimary,
                    ),
                  ),
                ],
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );
  }
}
