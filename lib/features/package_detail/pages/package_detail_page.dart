import 'package:flutter/material.dart';

import '../../../core/theme/app_surfaces.dart';
import '../../../shared/detail/async_detail_view.dart';
import '../../../shared/detail/detail_models.dart';
import '../../../shared/detail/detail_widgets.dart';
import '../../count/pages/count_inventory_page.dart';
import '../../product_detail/pages/product_detail_page.dart';
import '../model/package_detail.dart';
import '../services/package_detail_service.dart';

/// The details of one package — what Odoo's package form shows when a package
/// barcode is scanned on the main scan screen.
///
/// Shows the package's reference and type, where it is, who owns it, what it
/// holds (the quants in it), and the transfers it took part in, each of which
/// opens its transfer.
///
/// Loading, offline, "not found" and a failed refresh are [AsyncDetailView]'s.
class PackageDetailPage extends StatelessWidget {
  const PackageDetailPage({super.key, required this.packageId, this.packageName});

  final int packageId;

  /// The package's name when the caller already has it, so the heading is not
  /// blank while the details load.
  final String? packageName;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Package')),
      body: AsyncDetailView<PackageDetail>(
        load: () => PackageDetailService.fetch(packageId),
        builder: _buildContent,
        skeletonTitle: packageName,
        skeletonCardRows: const [3, 3],
        notFoundTitle: 'Package not found',
        notFoundMessage:
            'This package no longer exists. It may have been deleted. Scan '
            'the barcode again.',
      ),
    );
  }

  Widget _buildContent(BuildContext context, PackageDetail package) {
    final information = DetailField.present([
      DetailField('Package Type', package.packageTypeName),
      DetailField('Owner', package.ownerName),
      DetailField('Location', package.locationName),
      DetailField('Container', package.containerName),
      DetailField('Company', package.companyName),
      DetailField('Pack Date', DetailFormat.date(package.packDate)),
    ]);

    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
      children: [
        DetailHeader(
          title: package.name,
          subtitle: package.packageTypeName ?? package.locationName,
          icon: Icons.all_inbox_outlined,
        ),
        if (information.isNotEmpty)
          DetailCard(
            title: 'Information',
            children: [for (final field in information) DetailFieldRow(field: field)],
          ),
        DetailCard(
          title: 'Content (${package.contentCount})',
          children: [
            if (package.contents.isEmpty)
              const DetailHint('This package is empty.')
            else
              for (final item in package.contents)
                _ContentRow(
                  item: item,
                  onTap: item.productId == null
                      ? null
                      : () => _openProduct(context, item),
                ),
            if (package.contentCount > package.contents.length)
              DetailHint(
                'Showing the first ${package.contents.length} of '
                '${package.contentCount}',
              ),
          ],
        ),
        if (package.transferCount > 0)
          DetailCard(
            title: 'Package Transfers (${package.transferCount})',
            children: [
              for (final transfer in package.transfers)
                DetailTransferTile(
                  transfer: transfer,
                  onTap: () => _openTransfer(context, transfer),
                ),
              if (package.transferCount > package.transfers.length)
                DetailHint(
                  'Showing the latest ${package.transfers.length} of '
                  '${package.transferCount}',
                ),
            ],
          ),
      ],
    );
  }

  Future<void> _openProduct(BuildContext context, PackageContent item) {
    return Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => ProductDetailPage(
          productId: item.productId!,
          productName: item.productName.replaceAll(RegExp(r'\[.*?\]\s*'), ''),
        ),
      ),
    );
  }

  Future<void> _openTransfer(BuildContext context, DetailTransfer transfer) {
    return Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => CountInventoryPage(
          pickingId: transfer.id,
          pickingName: transfer.name,
        ),
      ),
    );
  }
}

/// One quant in the package: the product, its lot, the package it is really in
/// when that is one inside this one, and the quantity.
class _ContentRow extends StatelessWidget {
  const _ContentRow({required this.item, this.onTap});

  final PackageContent item;

  /// Opens the product; the row is not tappable without it.
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final surfaces = context.surfaces;
    final details = [
      if (item.lotName != null) 'Lot ${item.lotName}',
      if (item.nestedPackageName != null) 'in ${item.nestedPackageName}',
    ].join(' · ');
    final row = Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  item.productName.replaceAll(RegExp(r'\[.*?\]\s*'), ''),
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: surfaces.textPrimary,
                  ),
                ),
                if (details.isNotEmpty)
                  Text(
                    details,
                    style: TextStyle(fontSize: 12, color: surfaces.textSecondary),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          Text(
            [DetailFormat.quantity(item.quantity), item.uomName]
                .whereType<String>()
                .join(' '),
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w700,
              color: item.quantity < 0 ? surfaces.danger : surfaces.textPrimary,
            ),
          ),
          if (onTap != null)
            Icon(Icons.chevron_right, size: 20, color: surfaces.iconMuted),
        ],
      ),
    );
    if (onTap == null) return row;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: row,
    );
  }
}
