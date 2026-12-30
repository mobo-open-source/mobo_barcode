import 'package:flutter/material.dart';

import '../../../core/theme/app_surfaces.dart';
import '../../../shared/detail/async_detail_view.dart';
import '../../../shared/detail/detail_widgets.dart';
import '../../lot_detail/pages/lot_detail_page.dart';
import '../../product_listing/pages/product_listing_page.dart';
import '../model/product_detail.dart';
import '../services/product_detail_service.dart';

/// The details of one product — what Odoo's product form shows, as far as a
/// warehouse operator needs it. Opens when a product is tapped.
///
/// Shows the product and how it is tracked, how much is on hand and coming, its
/// prices when the user may see them, its lots, and its notes. The stock lines
/// are one tap away under "View Stock".
///
/// Loading, offline, "not found" and a failed refresh are [AsyncDetailView]'s.
class ProductDetailPage extends StatelessWidget {
  const ProductDetailPage({super.key, required this.productId, this.productName});

  final int productId;

  /// The product's name when the caller already has it, so the heading is not
  /// blank while the details load.
  final String? productName;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Product')),
      body: AsyncDetailView<ProductDetail>(
        load: () => ProductDetailService.fetch(productId),
        builder: _buildContent,
        skeletonTitle: productName,
        notFoundTitle: 'Product not found',
        notFoundMessage:
            'This product no longer exists. It may have been deleted. Go back '
            'and refresh the list.',
      ),
    );
  }

  Widget _buildContent(BuildContext context, ProductDetail product) {
    final surfaces = context.surfaces;
    final uom = product.uomName;

    String? quantity(double? value) => value == null
        ? null
        : [DetailFormat.quantity(value), uom].whereType<String>().join(' ');

    final information = DetailField.present([
      DetailField('Product Type', product.typeLabel),
      // Tracking only means something for a product whose stock is kept.
      DetailField('Tracking', product.isStorable ? product.trackingLabel : null),
      DetailField('Internal Reference', product.code),
      DetailField('Barcode', product.barcode),
      DetailField('Product Category', product.categoryName),
      DetailField('Unit of Measure', product.uomName),
      DetailField('Company', product.companyName),
      DetailField('Responsible', product.responsibleName),
      DetailField('Weight', product.weight),
      DetailField('Volume', product.volume),
    ]);

    final prices = DetailField.present([
      DetailField(
        'Sales Price',
        product.salesPrice == null
            ? null
            : DetailFormat.money(product.salesPrice!, product.currencyName),
      ),
      DetailField(
        'Cost',
        product.cost == null
            ? null
            : DetailFormat.money(product.cost!, product.currencyName),
      ),
    ]);

    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
      children: [
        DetailHeader(
          title: product.name,
          subtitle: product.code,
          imageBase64: product.image,
        ),
        if (product.archived)
          DetailCard(
            title: 'Archived',
            children: const [
              DetailHint(
                'This product is archived. It no longer shows in searches, '
                'but its stock and history are kept.',
              ),
            ],
          ),
        if (information.isNotEmpty)
          DetailCard(
            title: 'Information',
            children: [for (final field in information) DetailFieldRow(field: field)],
          ),
        DetailCard(
          title: 'Inventory',
          children: product.isStorable
              ? [
                  DetailFieldRow(
                    field: DetailField(
                      'On Hand',
                      quantity(product.onHand),
                      isAlert: (product.onHand ?? 0) < 0,
                    ),
                  ),
                  DetailFieldRow(
                    field: DetailField('Free to Use', quantity(product.free)),
                  ),
                  DetailFieldRow(
                    field: DetailField('Incoming', quantity(product.incoming)),
                  ),
                  DetailFieldRow(
                    field: DetailField('Outgoing', quantity(product.outgoing)),
                  ),
                  DetailFieldRow(
                    field: DetailField('Forecasted', quantity(product.forecast)),
                  ),
                  if (product.onHand == 0)
                    const DetailHint('No stock of this product is on hand right now.'),
                  const SizedBox(height: 4),
                  SizedBox(
                    width: double.infinity,
                    child: OutlinedButton.icon(
                      onPressed: () => _openStock(context, product),
                      icon: const Icon(Icons.warehouse_outlined),
                      label: const Text('View Stock'),
                    ),
                  ),
                ]
              : const [
                  DetailHint(
                    'Stock is not kept for this product, so there is no '
                    'quantity to show.',
                  ),
                ],
        ),
        if (prices.isNotEmpty)
          DetailCard(
            title: 'Prices',
            children: [for (final field in prices) DetailFieldRow(field: field)],
          ),
        if (product.lots != null) _lotsCard(context, product),
        if (product.note != null)
          DetailCard(
            title: 'Internal Notes',
            children: [
              Text(
                product.note!,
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

  Widget _lotsCard(BuildContext context, ProductDetail product) {
    final lots = product.lots!;
    final title = product.tracking == 'serial'
        ? 'Serial Numbers (${product.lotCount})'
        : 'Lots (${product.lotCount})';
    return DetailCard(
      title: title,
      children: [
        if (lots.isEmpty)
          DetailHint(
            product.tracking == 'serial'
                ? 'No serial numbers yet.'
                : 'No lots yet.',
          )
        else
          for (final lot in lots)
            DetailFieldRow(
              field: DetailField(
                lot.name,
                lot.quantity == null
                    ? 'Open'
                    : [DetailFormat.quantity(lot.quantity!), product.uomName]
                          .whereType<String>()
                          .join(' '),
                onTap: () => _openLot(context, lot),
              ),
            ),
        if (product.lotCount > lots.length)
          DetailHint('Showing the latest ${lots.length} of ${product.lotCount}'),
      ],
    );
  }

  Future<void> _openStock(BuildContext context, ProductDetail product) {
    return Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => ProductListingPage(id: product.id)),
    );
  }

  Future<void> _openLot(BuildContext context, ProductLot lot) {
    return Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => LotDetailPage(lotId: lot.id, lotName: lot.name),
      ),
    );
  }
}
