import 'package:flutter/material.dart';
import 'package:shimmer/shimmer.dart';

import 'package:mobo_barcode/core/theme/app_surfaces.dart';

/// Defines the shimmer layout variant used by [ListShimmer.buildListShimmer].
enum ShimmerType { standard, simple, product, search, settings, profile, form }

/// One field of a form skeleton — see [ListShimmer.buildFormShimmer].
class FormShimmerField {
  /// The field's block is [height] high.
  final double height;

  /// The width of the label line above the field, or null for no label.
  final double? label;

  /// The width of the block, or null for the full width.
  final double? width;

  /// The side of a square block beside the field — a scan button — or null.
  final double? trailing;

  /// The space above this field, or null for the form's usual gap.
  final double? gapBefore;

  const FormShimmerField({
    required this.height,
    this.label,
    this.width,
    this.trailing,
    this.gapBefore,
  });

  /// A line of text with no label: "On Hand: 12".
  const FormShimmerField.line({
    double width = 130,
    double height = 16,
    double? gapBefore,
  }) : this(height: height, width: width, gapBefore: gapBefore);
}

/// Loading placeholders for lists.
///
/// A placeholder is one soft block the size of the card it stands for — the whole
/// card shimmers, with nothing drawn inside it — so what loads in takes its place
/// without anything jumping. A list of them shares a single sweep, so the light
/// travels across all the cards together instead of each card running its own.
class ListShimmer {
  // The heights of the cards the placeholders stand for (padding included).
  static const double _standardHeight = 96;
  static const double _simpleHeight = 70;
  static const double _productHeight = 96;
  static const double _itemHeight = 104;
  static const double _itemWithProgressHeight = 122;

  /// The Operations screen's card (`OperationCard.height`).
  static const double _operationHeight = 84;

  /// Runs the shimmer sweep over [child]. Every pixel [child] paints takes the
  /// sweep's colour, so [child] is made of plain blocks only.
  ///
  /// Stands still under the system's "remove animations" setting.
  static Widget _sweep(BuildContext context, Widget child) {
    final surfaces = context.surfaces;
    final reduce = MediaQuery.maybeOf(context)?.disableAnimations ?? false;
    return Shimmer.fromColors(
      baseColor: surfaces.shimmerBase,
      highlightColor: surfaces.shimmerHighlight,
      enabled: !reduce,
      child: child,
    );
  }

  /// The block that stands for one card.
  static Widget _card(
    BuildContext context, {
    required double height,
    required EdgeInsets margin,
    double radius = 12,
  }) {
    return Container(
      height: height,
      margin: margin,
      decoration: BoxDecoration(
        color: context.surfaces.shimmerBase,
        borderRadius: BorderRadius.circular(radius),
      ),
    );
  }

  static const _listMargin = EdgeInsets.symmetric(horizontal: 16, vertical: 8);
  static const _simpleMargin = EdgeInsets.symmetric(
    horizontal: 16,
    vertical: 6,
  );
  static const _itemMargin = EdgeInsets.only(bottom: 16);

  static Widget _standardCard(BuildContext context) =>
      _card(context, height: _standardHeight, margin: _listMargin);

  static Widget _simpleCard(BuildContext context) =>
      _card(context, height: _simpleHeight, margin: _simpleMargin);

  static Widget _productCard(BuildContext context) =>
      _card(context, height: _productHeight, margin: _listMargin);

  static Widget _itemCard(BuildContext context, {bool withProgress = true}) =>
      _card(
        context,
        height: withProgress ? _itemWithProgressHeight : _itemHeight,
        margin: _itemMargin,
        radius: 16,
      );

  static Widget _cardFor(BuildContext context, ShimmerType type) {
    switch (type) {
      case ShimmerType.product:
        return _productCard(context);
      case ShimmerType.simple:
        return _simpleCard(context);
      case ShimmerType.standard:
      default:
        return _standardCard(context);
    }
  }

  /// The skeleton of a form — a sheet whose data is on its way: [fields] top to
  /// bottom, each a label line over a field block, all under one sweep, so the
  /// whole form shimmers as one rather than a block here and a block there.
  ///
  /// Sized like the fields it stands for, so what loads in takes its place with
  /// little more than a fade.
  static Widget buildFormShimmer(
    BuildContext context, {
    required List<FormShimmerField> fields,
    double gap = 24,
  }) {
    final base = context.surfaces.shimmerBase;

    Widget block(double height, double? width, double radius) => Container(
      height: height,
      width: width ?? double.infinity,
      decoration: BoxDecoration(
        color: base,
        borderRadius: BorderRadius.circular(radius),
      ),
    );

    return _sweep(
      context,
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var i = 0; i < fields.length; i++) ...[
            if (i > 0) SizedBox(height: fields[i].gapBefore ?? gap),
            if (fields[i].label != null) ...[
              block(14, fields[i].label, 6),
              const SizedBox(height: 10),
            ],
            if (fields[i].trailing != null)
              Row(
                children: [
                  Expanded(child: block(fields[i].height, null, 12)),
                  const SizedBox(width: 12),
                  block(fields[i].trailing!, fields[i].trailing, 12),
                ],
              )
            else
              block(
                fields[i].height,
                fields[i].width,
                fields[i].width != null && fields[i].height <= 20 ? 6 : 12,
              ),
          ],
        ],
      ),
    );
  }

  /// [rows] suggestion rows under one sweep: what a search dropdown shows while
  /// its results are on their way.
  static Widget buildSuggestionShimmer(BuildContext context, {int rows = 4}) {
    return _sweep(
      context,
      Padding(
        padding: const EdgeInsets.all(8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (var i = 0; i < rows; i++)
              _card(
                context,
                height: 44,
                margin: EdgeInsets.only(bottom: i == rows - 1 ? 0 : 8),
                radius: 8,
              ),
          ],
        ),
      ),
    );
  }

  /// Build standard list item shimmer (for customers, contacts, etc.)
  static Widget buildListItemShimmer(BuildContext context) =>
      _sweep(context, _standardCard(context));

  /// Build simple list item shimmer (compact version)
  static Widget buildSimpleListItemShimmer(BuildContext context) =>
      _sweep(context, _simpleCard(context));

  /// Build product list item shimmer
  static Widget buildProductListItemShimmer(BuildContext context) =>
      _sweep(context, _productCard(context));

  /// A placeholder the size of the item card of the count, transfer and
  /// manufacturing screens — with, by default, the room its progress bar takes.
  static Widget buildItemCardShimmer(
    BuildContext context, {
    bool withProgress = true,
  }) => _sweep(context, _itemCard(context, withProgress: withProgress));

  /// A placeholder laid out like the item card: image, product code, name,
  /// quantity and stepper, progress bar — so it reads as a card on its way, not
  /// a grey block.
  static Widget _structuredItemCard(BuildContext context) {
    final base = context.surfaces.shimmerBase;

    Widget block(double w, double h, {double radius = 6}) => Container(
      width: w,
      height: h,
      decoration: BoxDecoration(
        color: base,
        borderRadius: BorderRadius.circular(radius),
      ),
    );

    return Container(
      // The height of the card it stands for, so the row that replaces it
      // takes its place without the list jumping.
      height: _itemWithProgressHeight,
      margin: const EdgeInsets.only(bottom: 16),
      padding: const EdgeInsets.all(12),
      clipBehavior: Clip.hardEdge,
      decoration: BoxDecoration(
        color: context.surfaces.card,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: context.surfaces.border, width: 1),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Image
              Container(
                width: 80,
                height: 80,
                decoration: BoxDecoration(
                  color: base,
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Product code, then name
                    block(120, 16),
                    const SizedBox(height: 6),
                    block(160, 13),
                    const SizedBox(height: 13),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        // Quantity
                        block(48, 18),
                        // Stepper
                        block(96, 32, radius: 8),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
          const Spacer(),
          // Progress bar
          block(double.infinity, 6, radius: 3),
        ],
      ),
    );
  }

  /// [count] item-card placeholders under one sweep: what a list shows at its
  /// head while a scan, an added product or a refresh is on its way — one card
  /// for each thing still to come.
  static Widget buildPendingCards(BuildContext context, {int count = 1}) {
    return _sweep(
      context,
      Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var i = 0; i < count; i++)
            KeyedSubtree(
              key: ValueKey('pending-card-$i'),
              child: _structuredItemCard(context),
            ),
        ],
      ),
    );
  }

  /// [rows] placeholders for the operation-type cards of the Operations screen —
  /// the height of the card, and the same gap between them — so the cards take
  /// their places without the list changing size.
  static Widget buildOperationCardsShimmer(
    BuildContext context, {
    int rows = 7,
  }) {
    return ListView(
      physics: const NeverScrollableScrollPhysics(),
      padding: const EdgeInsets.all(16),
      children: [
        _sweep(
          context,
          Column(
            children: [
              for (var i = 0; i < rows; i++)
                _card(
                  context,
                  height: _operationHeight,
                  // The card's own margin and the list's separator.
                  margin: const EdgeInsets.only(bottom: 12),
                  radius: 18,
                ),
            ],
          ),
        ),
      ],
    );
  }

  /// The loading state of a manufacturing order's screen: the Producing card,
  /// then a few component rows — the same sizes, in the same places, as what
  /// replaces them.
  static Widget buildManufacturingShimmer(
    BuildContext context, {
    int rows = 4,
  }) {
    return ListView(
      physics: const NeverScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(16, 20, 16, 16),
      children: [
        _sweep(
          context,
          Column(
            children: [
              _itemCard(context, withProgress: false),
              const SizedBox(height: 4),
              for (var i = 0; i < rows; i++) _itemCard(context),
            ],
          ),
        ),
      ],
    );
  }

  /// Build list shimmer with multiple items
  static Widget buildListShimmer(
    BuildContext context, {
    int itemCount = 8,
    ShimmerType type = ShimmerType.standard,
  }) {
    return _sweep(
      context,
      ListView(
        shrinkWrap: true,
        physics: const NeverScrollableScrollPhysics(),
        children: [for (var i = 0; i < itemCount; i++) _cardFor(context, type)],
      ),
    );
  }

  /// Build grouped list shimmer (for group by views)
  static Widget buildGroupedListShimmer(
    BuildContext context, {
    int groupCount = 3,
    int itemsPerGroup = 3,
    ShimmerType type = ShimmerType.standard,
  }) {
    final base = context.surfaces.shimmerBase;

    Widget bar(double width, double height) => Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        color: base,
        borderRadius: BorderRadius.circular(4),
      ),
    );

    return _sweep(
      context,
      Column(
        children: List.generate(groupCount, (groupIndex) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 12,
                ),
                child: Row(
                  children: [
                    bar(20, 20),
                    const SizedBox(width: 12),
                    bar(150, 18),
                    const Spacer(),
                    bar(30, 16),
                  ],
                ),
              ),
              ...List.generate(
                itemsPerGroup,
                (itemIndex) => _cardFor(context, type),
              ),
              const SizedBox(height: 16),
            ],
          );
        }),
      ),
    );
  }
}
