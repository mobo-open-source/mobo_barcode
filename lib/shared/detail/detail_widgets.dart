import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../core/theme/app_surfaces.dart';
import '../widgets/images/base64_image.dart';
import '../widgets/loaders/shimmer_skeleton.dart';
import 'detail_models.dart';

/// Number and date wording the detail screens share.
class DetailFormat {
  DetailFormat._();

  static final _dateTime = DateFormat.yMMMd().add_jm();
  static final _date = DateFormat.yMMMd();

  /// `12.0` as `12`, `2.5` as `2.5`.
  static String quantity(double value) =>
      value == value.roundToDouble() ? value.toInt().toString() : value.toString();

  /// `12.5` and `USD` as `12.50 USD`.
  static String money(double amount, String? currency) =>
      [amount.toStringAsFixed(2), currency].whereType<String>().join(' ');

  static String? dateTime(DateTime? date) =>
      date == null ? null : _dateTime.format(date);

  static String? date(DateTime? date) =>
      date == null ? null : _date.format(date);
}

/// One label/value line of a [DetailCard]. A null [value] means the line is
/// left out.
class DetailField {
  const DetailField(this.label, this.value, {this.isAlert = false, this.onTap});

  final String label;
  final String? value;

  /// Draws the value in the danger colour — an expired lot, negative stock.
  final bool isAlert;

  /// Makes the line a link to the record it names (a lot's product): it gets a
  /// chevron and opens that record when tapped.
  final VoidCallback? onTap;

  /// The fields of [fields] that have a value.
  static List<DetailField> present(Iterable<DetailField> fields) =>
      [for (final field in fields) if (field.value != null) field];
}

/// One label and value on a detail screen; nothing when the value is empty.
class DetailFieldRow extends StatelessWidget {
  const DetailFieldRow({super.key, required this.field});

  final DetailField field;

  @override
  Widget build(BuildContext context) {
    final value = field.value;
    if (value == null) return const SizedBox.shrink();
    final surfaces = context.surfaces;
    final row = Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            flex: 4,
            child: Text(
              field.label,
              style: TextStyle(fontSize: 13, color: surfaces.textSecondary),
            ),
          ),
          Expanded(
            flex: 6,
            child: Text(
              value,
              textAlign: TextAlign.end,
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w600,
                color: field.isAlert
                    ? surfaces.danger
                    : field.onTap != null
                        ? surfaces.accent
                        : surfaces.textPrimary,
              ),
            ),
          ),
          if (field.onTap != null)
            Icon(Icons.chevron_right, size: 20, color: surfaces.iconMuted),
        ],
      ),
    );
    if (field.onTap == null) return row;
    return InkWell(
      onTap: field.onTap,
      borderRadius: BorderRadius.circular(8),
      child: row,
    );
  }
}

/// A titled card on the scaffold, drawn like the other cards in the app.
class DetailCard extends StatelessWidget {
  const DetailCard({super.key, required this.title, required this.children});

  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final surfaces = context.surfaces;
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(top: 16),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: surfaces.card,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: surfaces.border),
        boxShadow: surfaces.cardShadow,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w700,
              color: surfaces.textPrimary,
            ),
          ),
          const SizedBox(height: 8),
          ...children,
        ],
      ),
    );
  }
}

/// A small muted line inside a card — "This package is empty."
class DetailHint extends StatelessWidget {
  const DetailHint(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Text(
          text,
          style: TextStyle(fontSize: 12, color: context.surfaces.textTertiary),
        ),
      );
}

/// The card at the top of a detail screen: a picture (or an icon), the record's
/// name, and one line under it.
class DetailHeader extends StatelessWidget {
  const DetailHeader({
    super.key,
    required this.title,
    this.subtitle,
    this.imageBase64,
    this.icon = Icons.inventory_2_outlined,
  });

  final String title;
  final String? subtitle;

  /// A picture as base64 text; [icon] stands in when null.
  final String? imageBase64;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final surfaces = context.surfaces;
    final image = imageBase64;
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: surfaces.card,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: surfaces.border),
        boxShadow: surfaces.cardShadow,
      ),
      child: Row(
        children: [
          Container(
            width: 72,
            height: 72,
            decoration: BoxDecoration(
              color: surfaces.cardMuted,
              borderRadius: BorderRadius.circular(12),
            ),
            child: image == null
                ? Icon(icon, size: 32, color: surfaces.iconMuted)
                : ClipRRect(
                    borderRadius: BorderRadius.circular(12),
                    child: Base64Image(
                      data: image,
                      width: 72,
                      height: 72,
                      errorBuilder: (_) => Icon(
                        Icons.broken_image_outlined,
                        color: surfaces.iconMuted,
                      ),
                    ),
                  ),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w800,
                    color: surfaces.textPrimary,
                  ),
                ),
                if (subtitle != null) ...[
                  const SizedBox(height: 4),
                  Text(
                    subtitle!,
                    style: TextStyle(fontSize: 14, color: surfaces.textSecondary),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// A transfer row: its name, who and when, its state, and a chevron — it opens
/// the transfer.
class DetailTransferTile extends StatelessWidget {
  const DetailTransferTile({
    super.key,
    required this.transfer,
    required this.onTap,
  });

  final DetailTransfer transfer;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final surfaces = context.surfaces;
    final subtitle = [transfer.partnerName, DetailFormat.dateTime(transfer.date)]
        .whereType<String>()
        .join(' · ');
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Row(
          children: [
            Icon(Icons.local_shipping_outlined, size: 20, color: surfaces.accent),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    transfer.name,
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: surfaces.textPrimary,
                    ),
                  ),
                  if (subtitle.isNotEmpty)
                    Text(
                      subtitle,
                      style: TextStyle(fontSize: 12, color: surfaces.textSecondary),
                    ),
                ],
              ),
            ),
            if (transfer.status != null)
              Padding(
                padding: const EdgeInsets.only(right: 4),
                child: Text(
                  transfer.status!,
                  style: TextStyle(fontSize: 12, color: surfaces.textSecondary),
                ),
              ),
            Icon(Icons.chevron_right, color: surfaces.iconMuted),
          ],
        ),
      ),
    );
  }
}

/// The strip above the details when the last refresh failed: what is on screen
/// is the last thing that loaded, and may be out of date.
class StaleDataStrip extends StatelessWidget {
  const StaleDataStrip({super.key, required this.reason, required this.onRetry});

  /// Short, e.g. "You're offline".
  final String reason;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final surfaces = context.surfaces;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(16, 4, 8, 4),
      color: surfaces.warning.withValues(alpha: 0.14),
      child: Row(
        children: [
          Icon(Icons.cloud_off_rounded, size: 16, color: surfaces.warning),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              '$reason. Showing the last details loaded.',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: surfaces.textPrimary,
              ),
            ),
          ),
          TextButton(
            onPressed: onRetry,
            style: TextButton.styleFrom(
              visualDensity: VisualDensity.compact,
              foregroundColor: surfaces.accent,
            ),
            child: const Text('Retry'),
          ),
        ],
      ),
    );
  }
}

/// The placeholder shown while a detail screen loads: the same cards the
/// details are drawn in, with grey bars where the text will be, so nothing
/// jumps when it arrives. [title] is real text when the scan already knew it.
class DetailSkeleton extends StatelessWidget {
  const DetailSkeleton({super.key, this.title, this.cardRows = const [3, 2]});

  final String? title;

  /// How many label/value rows each card under the header has.
  final List<int> cardRows;

  @override
  Widget build(BuildContext context) {
    final surfaces = context.surfaces;
    return ListView(
      physics: const NeverScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
      children: [
        _card(
          context,
          Row(
            children: [
              const SkeletonBox(height: 72, width: 72),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (title != null)
                      Text(
                        title!,
                        style: TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.w800,
                          color: surfaces.textPrimary,
                        ),
                      )
                    else
                      const SkeletonLine(width: 150, height: 20),
                    const SizedBox(height: 10),
                    const SkeletonLine(width: 190),
                  ],
                ),
              ),
            ],
          ),
          margin: EdgeInsets.zero,
        ),
        for (final rows in cardRows)
          _card(
            context,
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const SkeletonLine(width: 110, height: 16),
                for (var i = 0; i < rows; i++) ...[
                  const SizedBox(height: 16),
                  const Row(
                    children: [
                      SkeletonLine(width: 90),
                      Spacer(),
                      SkeletonLine(width: 130),
                    ],
                  ),
                ],
              ],
            ),
          ),
      ],
    );
  }

  Widget _card(
    BuildContext context,
    Widget child, {
    EdgeInsets margin = const EdgeInsets.only(top: 16),
  }) {
    final surfaces = context.surfaces;
    return Container(
      width: double.infinity,
      margin: margin,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: surfaces.card,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: surfaces.border),
      ),
      child: child,
    );
  }
}
