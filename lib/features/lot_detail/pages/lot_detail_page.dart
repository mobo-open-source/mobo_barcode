import 'package:flutter/material.dart';

import '../../../core/theme/app_surfaces.dart';
import '../../../shared/detail/async_detail_view.dart';
import '../../../shared/detail/detail_models.dart';
import '../../../shared/detail/detail_widgets.dart';
import '../../count/pages/count_inventory_page.dart';
import '../../product_detail/pages/product_detail_page.dart';
import '../../product_listing/pages/product_listing_page.dart';
import '../model/lot_detail.dart';
import '../services/lot_detail_service.dart';

/// The details of one lot or serial number — what Odoo's lot form shows when a
/// lot barcode is scanned on the main scan screen.
///
/// Shows the lot and its product, the quantity on hand and where it is, the
/// expiry dates when the database tracks them, the lot's note, and the
/// deliveries it has left in (each opens its transfer). The stock lines of the
/// lot, which this app used to open straight from the scan, are one tap away
/// under "View Stock Locations".
///
/// Loading, offline, "not found" and a failed refresh are [AsyncDetailView]'s.
class LotDetailPage extends StatelessWidget {
  const LotDetailPage({super.key, required this.lotId, this.lotName});

  final int lotId;

  /// The lot's name when the caller already has it, so the heading is not
  /// blank while the details load.
  final String? lotName;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Lot/Serial Number')),
      body: AsyncDetailView<LotDetail>(
        load: () => LotDetailService.fetch(lotId),
        builder: _buildContent,
        skeletonTitle: lotName,
        notFoundTitle: 'Lot not found',
        notFoundMessage:
            'This lot or serial number no longer exists. It may have been '
            'deleted. Scan the barcode again.',
      ),
    );
  }

  Widget _buildContent(BuildContext context, LotDetail lot) {
    final information = DetailField.present([
      DetailField(
        'Product',
        lot.productName,
        onTap: lot.productId == null
            ? null
            : () => _openProduct(context, lot),
      ),
      DetailField('Internal Reference', lot.reference),
      DetailField('Company', lot.companyName),
      DetailField(
        'Expiration Date',
        DetailFormat.dateTime(lot.expirationDate),
        isAlert: lot.expirationDate?.isBefore(DateTime.now()) ?? false,
      ),
      DetailField('Best Before Date', DetailFormat.dateTime(lot.useDate)),
      DetailField('Removal Date', DetailFormat.dateTime(lot.removalDate)),
      DetailField('Alert Date', DetailFormat.dateTime(lot.alertDate)),
    ]);
    final surfaces = context.surfaces;

    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
      children: [
        DetailHeader(
          title: lot.name,
          subtitle: lot.productName?.replaceAll(RegExp(r'\[.*?\]\s*'), ''),
          imageBase64: lot.productImage,
        ),
        if (information.isNotEmpty)
          DetailCard(
            title: 'Information',
            children: [for (final field in information) DetailFieldRow(field: field)],
          ),
        DetailCard(
          title: 'Inventory',
          children: [
            DetailFieldRow(
              field: DetailField(
                'On Hand Quantity',
                lot.quantity == null
                    ? null
                    : [DetailFormat.quantity(lot.quantity!), lot.uomName]
                          .whereType<String>()
                          .join(' '),
                // Negative stock is a fault worth seeing at a glance.
                isAlert: (lot.quantity ?? 0) < 0,
              ),
            ),
            DetailFieldRow(field: DetailField('Location', lot.locationName)),
            if (lot.quantity == 0)
              const DetailHint('No stock of this lot is on hand right now.'),
            if (lot.productId != null) ...[
              const SizedBox(height: 4),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  onPressed: () => _openStockLocations(context, lot),
                  icon: const Icon(Icons.warehouse_outlined),
                  label: const Text('View Stock Locations'),
                ),
              ),
            ],
          ],
        ),
        if (lot.transferCount > 0)
          DetailCard(
            title: 'Transfers (${lot.transferCount})',
            children: [
              for (final transfer in lot.transfers)
                DetailTransferTile(
                  transfer: transfer,
                  onTap: () => _openTransfer(context, transfer),
                ),
              if (lot.transferCount > lot.transfers.length)
                DetailHint(
                  'Showing the latest ${lot.transfers.length} of '
                  '${lot.transferCount}',
                ),
            ],
          ),
        if (lot.note != null)
          DetailCard(
            title: 'Description',
            children: [
              Text(
                lot.note!,
                style: TextStyle(
                  fontSize: 14,
                  height: 1.4,
                  color: surfaces.textPrimary,
                ),
              ),
            ],
          ),
      ],
    );
  }

  Future<void> _openProduct(BuildContext context, LotDetail lot) {
    return Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => ProductDetailPage(
          productId: lot.productId!,
          productName: lot.productName?.replaceAll(RegExp(r'\[.*?\]\s*'), ''),
        ),
      ),
    );
  }

  Future<void> _openStockLocations(BuildContext context, LotDetail lot) {
    return Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => ProductListingPage(
          id: lot.productId!,
          lotId: lot.id,
          lotName: lot.name,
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
