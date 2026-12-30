import 'package:flutter/material.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:mobo_barcode/core/theme/app_surfaces.dart';

/// A settings list tile that presents an Odoo-backed dropdown for selecting a value such as language or timezone.
class OdooDropdownTile extends StatelessWidget {
  final String title;
  final String subtitle;
  final List<List<dynamic>> icon;
  final String? selectedValue;
  final List<Map<String, dynamic>> options;
  final bool isLoading;
  final Function(String?) onChanged;
  final String displayKey;
  final String valueKey;
  final DateTime? lastUpdated;

  /// When true, shows the current value as plain text instead of a dropdown.
  final bool readOnly;

  const OdooDropdownTile({
    super.key,
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.selectedValue,
    required this.options,
    required this.isLoading,
    required this.onChanged,
    required this.displayKey,
    required this.valueKey,
    this.lastUpdated,
    this.readOnly = false,
  });

  String _formatLastUpdated(DateTime? dt) {
    if (dt == null) return '';
    final now = DateTime.now();
    final diff = now.difference(dt);
    if (diff.inMinutes < 1) return 'Just now';
    if (diff.inMinutes < 60) return '${diff.inMinutes} min ago';
    if (diff.inHours < 24) return '${diff.inHours} hr ago';
    return '${dt.year}-${dt.month.toString().padLeft(2, '0')}-${dt.day.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final surfaces = context.surfaces;

    final bool hasCurrent = options.any(
      (option) => option[valueKey] == selectedValue,
    );
    final List<Map<String, dynamic>> effectiveOptions = hasCurrent
        ? options
        : [
            {valueKey: selectedValue, displayKey: selectedValue},
            ...options,
          ];

    return ListTile(
      leading: HugeIcon(
        icon:
        icon,
        color: surfaces.iconMuted,
        size: 22,
      ),
      title: Text(
        title,
        style: TextStyle(
          fontWeight: FontWeight.w500,
          color: surfaces.textPrimary,
        ),
        overflow: TextOverflow.ellipsis,
        maxLines: 1,
      ),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            subtitle,
            style: TextStyle(
              fontSize: 12,
              color: surfaces.textSecondary,
            ),
          ),
          if (lastUpdated != null)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(
                'Last updated • ${_formatLastUpdated(lastUpdated)}',
                style: TextStyle(
                  fontSize: 11,
                  color: surfaces.textTertiary,
                ),
              ),
            ),
        ],
      ),
      trailing: (isLoading && options.isEmpty)
          ? const SizedBox(
              width: 140,
              height: 32,
              child: Center(
                child: SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              ),
            )
          : readOnly
          ? SizedBox(
              width: MediaQuery.of(context).size.width * .35,
              child: Text(
                effectiveOptions
                    .firstWhere(
                      (o) => o[valueKey] == selectedValue,
                      orElse: () => {displayKey: selectedValue ?? ''},
                    )[displayKey]
                    .toString(),
                textAlign: TextAlign.right,
                overflow: TextOverflow.ellipsis,
                maxLines: 2,
                style: TextStyle(fontSize: 14, color: surfaces.textPrimary),
              ),
            )
          : SizedBox(
              width: MediaQuery.of(context).size.width * .35,
              child: DropdownButton<String>(
                isExpanded: true,
                value:
                    effectiveOptions.any(
                      (option) => option[valueKey] == selectedValue,
                    )
                    ? selectedValue
                    : null,
                onChanged: onChanged,
                underline: const SizedBox(),
                selectedItemBuilder: (context) {
                  return effectiveOptions.map((option) {
                    final String displayText =
                        (option[displayKey] ?? option[valueKey] ?? '')
                            .toString();
                    return Align(
                      alignment: Alignment.centerRight,
                      child: Text(
                        displayText,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 14,
                          color: surfaces.textPrimary,
                        ),
                      ),
                    );
                  }).toList();
                },
                items: effectiveOptions.map((Map<String, dynamic> option) {
                  final String displayText =
                      (option[displayKey] ?? option[valueKey] ?? '').toString();

                  return DropdownMenuItem<String>(
                    value: option[valueKey],
                    child: Text(
                      displayText,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 14,
                        color: surfaces.textPrimary,
                      ),
                    ),
                  );
                }).toList(),
              ),
            ),
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
    );
  }
}
