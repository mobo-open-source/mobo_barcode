import 'dart:async';

import 'package:flutter/material.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:provider/provider.dart';

import '../../../../core/services/haptics_service.dart';
import '../../../../core/theme/app_surfaces.dart';
import '../../../../shared/widgets/forms/app_input.dart';
import '../../../../shared/widgets/forms/app_search_field.dart';
import '../../../../shared/widgets/forms/form_parts.dart';
import '../../../../shared/widgets/forms/quantity_pad.dart';
import '../../../../shared/widgets/loaders/list_shimmer.dart';
import '../../../../shared/widgets/sheets/app_sheet.dart';
import '../../../../shared/widgets/snackbars/custom_snackbar.dart';
import '../../../company/providers/company_provider.dart';
import '../../../scan/pages/scan_page.dart';
import '../../model/inventory_item_model.dart';
import '../../model/line_form_data.dart';
import '../../model/line_form_spec.dart';
import '../../providers/count_provider.dart';
import '../../providers/line_form_controller.dart';
import 'assign_serials_dialog.dart';
import '../../../../core/exceptions/readable_error.dart';

/// The line form: add a product to a transfer, an order or an inventory count, or
/// edit one of its lines — Odoo's barcode line form, field for field.
///
/// What it shows follows the release, the operation, the operator's groups and the
/// operation type's settings (see [LineFormSpec]): a receipt asks for a
/// destination and no source, a delivery the reverse; packages, an owner and the
/// lot appear with their groups; a lot is typed where the receipt creates its lots
/// and chosen where it uses the ones that exist. Under the fields, "Quantity in
/// Stock" lists where else the product can be taken from. An existing line has a
/// Delete, where Odoo allows it.
///
/// Closes with `true` when something was saved or deleted.
class OperationLineSheet extends StatefulWidget {
  final LineOperation operation;

  /// The line being edited, or null when adding.
  final InventoryItem? editItem;

  /// The transfer, batch or order the line belongs to.
  final int? documentId;
  final bool isBatch;

  /// For a new order: the operation type it is made under.
  final int? pickingTypeId;

  final bool byProduct;

  /// A product that cannot be added — the one an order makes.
  final int? excludeProductId;

  /// For tests: a controller built with its own services.
  final LineFormController? controller;

  const OperationLineSheet({
    super.key,
    required this.operation,
    this.editItem,
    this.documentId,
    this.isBatch = false,
    this.pickingTypeId,
    this.byProduct = false,
    this.excludeProductId,
    this.controller,
  });

  /// How much of the screen the sheet opens to.
  static const double openFraction = AppSheet.openFraction;

  /// How tall the sheet is. See [AppSheet.heightFor].
  static double heightFor(MediaQueryData media) => AppSheet.heightFor(media);

  /// Opens the sheet over [context]'s screen. Completes with `true` when
  /// something was saved.
  static Future<bool?> show(
    BuildContext context, {
    required LineOperation operation,
    InventoryItem? editItem,
    int? documentId,
    bool isBatch = false,
    int? pickingTypeId,
    bool byProduct = false,
    int? excludeProductId,
  }) {
    return AppSheet.show<bool>(
      context,
      builder: (_) => OperationLineSheet(
        operation: operation,
        editItem: editItem,
        documentId: documentId,
        isBatch: isBatch,
        pickingTypeId: pickingTypeId,
        byProduct: byProduct,
        excludeProductId: excludeProductId,
      ),
    );
  }

  @override
  State<OperationLineSheet> createState() => _OperationLineSheetState();
}

class _OperationLineSheetState extends State<OperationLineSheet> {
  late final LineFormController _form;
  final _productController = TextEditingController();
  final _lotController = TextEditingController();
  final _sourceController = TextEditingController();
  final _destinationController = TextEditingController();
  final _packageController = TextEditingController();
  final _resultPackageController = TextEditingController();
  final _outermostController = TextEditingController();
  final _ownerController = TextEditingController();

  @override
  void initState() {
    super.initState();
    _form =
        widget.controller ??
        LineFormController(
          operation: widget.operation,
          provider: context.read<CountProvider>(),
          companyId: context.read<CompanyProvider>().selectedCompanyId ?? 1,
          editItem: widget.editItem,
          documentId: widget.documentId,
          isBatch: widget.isBatch,
          byProduct: widget.byProduct,
          pickingTypeId: widget.pickingTypeId,
          excludeProductId: widget.excludeProductId,
        );
    _form.addListener(_syncTexts);
    _form.load().then((_) => _syncTexts());
  }

  @override
  void dispose() {
    _form.removeListener(_syncTexts);
    if (widget.controller == null) _form.dispose();
    for (final c in [
      _productController,
      _lotController,
      _sourceController,
      _destinationController,
      _packageController,
      _resultPackageController,
      _outermostController,
      _ownerController,
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  /// Puts what the form holds into the fields' texts — after a scan, a stock row
  /// or a load changed it without the operator typing there.
  void _syncTexts() {
    // The field being typed in is left alone: typing forgets the field's choice,
    // and writing that empty choice back would erase each letter as it lands.
    final typing = FocusManager.instance.primaryFocus?.context
        ?.findAncestorWidgetOfExactType<EditableText>()
        ?.controller;
    void put(TextEditingController c, String text) {
      if (identical(c, typing)) return;
      if (c.text != text) c.text = text;
    }

    put(_productController, _form.product?.displayName ?? '');
    put(_sourceController, _form.source?.name ?? '');
    put(_destinationController, _form.destination?.name ?? '');
    put(_packageController, _form.package?.name ?? '');
    put(_resultPackageController, _form.resultPackage?.name ?? '');
    put(_outermostController, _form.outermostPackage?.name ?? '');
    put(_ownerController, _form.owner?.name ?? '');
    put(_lotController, _form.lot?.name ?? _form.lotName);
  }

  String get _title {
    final order = widget.operation == LineOperation.manufacturing;
    final count = widget.operation == LineOperation.count;
    if (count) return widget.editItem == null ? 'Physical Inventory' : 'Edit Count';
    final noun = order ? 'Component' : 'Product';
    return widget.editItem == null ? 'Add $noun' : 'Edit $noun';
  }

  Future<void> _scan() async {
    final code = await Navigator.push<String>(
      context,
      MaterialPageRoute(builder: (_) => const ScanPage(isProduct: true)),
    );
    if (code == null || !mounted) return;
    try {
      final note = await _form.applyScan(code);
      if (!mounted) return;
      if (note == null) {
        unawaited(HapticsService.warning());
        CustomSnackbar.showInfo(context, 'No product found for scanned code');
      } else {
        unawaited(HapticsService.success());
      }
    } catch (e) {
      if (mounted) {
        CustomSnackbar.showError(
          context,
          readableOdooError(
            e,
            generic: "Couldn't read this scan. Please try again.",
          ),
        );
      }
    }
  }

  /// Odoo's **Assign Serial Numbers**: asks for the first serial number and how
  /// many, gives the line's move one line for each, and closes the form — the line
  /// it was editing is now several.
  Future<void> _assignSerials() async {
    final typed = _lotController.text.trim();
    final request = await AssignSerialsDialog.show(
      context,
      first: typed.isNotEmpty ? typed : (_form.lot?.name ?? _form.lotName),
      count: _form.serialsRemaining,
    );
    if (request == null || !mounted) return;
    try {
      final message = await _form.assignSerialNumbers(
        first: request.first,
        count: request.count,
      );
      if (!mounted) return;
      unawaited(HapticsService.success());
      Navigator.pop(context, true);
      CustomSnackbar.showSuccess(context, message);
    } catch (e) {
      if (!mounted) return;
      unawaited(HapticsService.error());
      CustomSnackbar.showError(
        context,
        readableOdooError(
          e,
          generic: "Couldn't assign the serial numbers. Please try again.",
        ),
      );
    }
  }

  Future<void> _confirm() async {
    try {
      final message = await _form.save();
      if (!mounted) return;
      unawaited(HapticsService.success());
      Navigator.pop(context, true);
      CustomSnackbar.showSuccess(context, message);
    } catch (e) {
      if (!mounted) return;
      unawaited(HapticsService.error());
      CustomSnackbar.showError(
        context,
        readableOdooError(
          e,
          generic: "Couldn't save this line. Please try again.",
        ),
      );
    }
  }

  // ------------------------------------------------------------------- build
  @override
  Widget build(BuildContext context) {
    // The fields scroll inside a sheet of a fixed height, and Discard and Confirm
    // stay in view: nothing resizes as the form loads or a list opens.
    return ListenableBuilder(
      listenable: _form,
      builder: (context, _) => AppSheet(
        keyPrefix: 'line',
        title: _title,
        // Saving: nothing in the form can be changed, and the sheet cannot be
        // closed, until Odoo has answered.
        busy: _form.submitting,
        body: AnimatedSwitcher(
          duration: const Duration(milliseconds: 220),
          // Both are laid out from the top, so the skeleton gives way to the form
          // without anything sliding.
          layoutBuilder: (current, previous) => Stack(
            alignment: Alignment.topCenter,
            children: [...previous, ?current],
          ),
          child: _form.ready
              ? _fields(context)
              : KeyedSubtree(
                  key: const ValueKey('skeleton'),
                  child: _skeleton(context),
                ),
        ),
        footer: (context, keyboardOpen) => SheetActions(
          keyPrefix: 'line',
          // Only Confirm; the close (x) in the header dismisses the sheet.
          showDiscard: false,
          busy: _form.submitting,
          onDiscard: () => Navigator.pop(context),
          onConfirm: (_form.ready && _form.canSave) ? _confirm : null,
        ),
      ),
    );
  }

  Widget _skeleton(BuildContext context) {
    return ListShimmer.buildFormShimmer(
      context,
      fields: const [
        FormShimmerField(label: 70, height: 52, trailing: 52),
        FormShimmerField(label: 80, height: 52),
        FormShimmerField(label: 100, height: 52),
        FormShimmerField(label: 90, height: 52),
      ],
    );
  }

  /// The fields, in Odoo's order.
  Widget _fields(BuildContext context) {
    final spec = _form.spec;
    final children = <Widget>[
      _productSection(context, spec),
      _quantitySection(context, spec),
      if (spec.showSourceLocation) _sourceSection(context, spec),
      if (spec.showDestinationLocation) _destinationSection(context, spec),
      if (spec.showSourcePackage) _packageSection(context, spec),
      if (spec.showResultPackage) _resultPackageSection(context),
      if (spec.showOutermostPackage) _outermostSection(context),
      if (spec.showOwner) _ownerSection(context, spec),
      if (spec.lot != LotInput.none) _lotSection(context, spec),
      if (spec.showStockQuants) _stockSection(context),
    ];
    return Column(
      key: const ValueKey('fields'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < children.length; i++) ...[
          if (i > 0) const SizedBox(height: 20),
          children[i],
        ],
      ],
    );
  }

  // ----------------------------------------------------------------- product
  Widget _productSection(BuildContext context, LineFormSpec spec) {
    final surfaces = context.surfaces;
    final product = _form.product;
    final primary = Theme.of(context).primaryColor;

    final Widget field = spec.productEditable
        ? Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: AppSearchField<LineProduct>(
                  key: const Key('line-product'),
                  keyPrefix: 'line-product-field',
                  controller: _productController,
                  icon: HugeIcons.strokeRoundedPackage,
                  hint: 'Search a product',
                  emptyText: 'No products found',
                  selected: product,
                  isSelected: (p) => p.id == product?.id,
                  search: (q) => _form.searchProducts(q).catchError((_) => <LineProduct>[]),
                  title: (p) => p.displayName,
                  onSelected: _form.selectProduct,
                  onCleared: _form.clearProduct,
                ),
              ),
              const SizedBox(width: 12),
              InkWell(
                key: const Key('line-scan'),
                onTap: _scan,
                borderRadius: BorderRadius.circular(12),
                child: Container(
                  width: 48,
                  height: 48,
                  decoration: BoxDecoration(
                    color: primary.withValues(alpha: 0.10),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: primary.withValues(alpha: 0.5)),
                  ),
                  child: Icon(Icons.qr_code_scanner, color: primary),
                ),
              ),
            ],
          )
        : ReadOnlyField(
            key: const Key('line-product'),
            icon: HugeIcons.strokeRoundedPackage,
            text: product?.displayName ?? '',
            hint: 'Product',
          );

    return FormSection(
      label: 'Product',
      required: spec.productEditable,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          field,
          if (_form.scanNote != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Row(
                children: [
                  Icon(Icons.auto_awesome_outlined, size: 14, color: primary),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      'From barcode — ${_form.scanNote}',
                      style: TextStyle(fontSize: 12, color: surfaces.textSecondary),
                    ),
                  ),
                ],
              ),
            ),
          if (widget.operation == LineOperation.count && product != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: _form.loadingDetails && _form.onHand == null
                  ? Align(
                      alignment: Alignment.centerLeft,
                      child: SizedBox(
                        width: 120,
                        child: ListShimmer.buildFormShimmer(
                          context,
                          fields: const [FormShimmerField.line(width: 120)],
                        ),
                      ),
                    )
                  : (_form.onHand != null
                        ? Text(
                            'On Hand: ${_form.onHand!.toStringAsFixed(2)}',
                            key: const Key('line-on-hand'),
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.bold,
                              color: primary,
                            ),
                          )
                        : const SizedBox.shrink()),
            ),
        ],
      ),
    );
  }

  // ---------------------------------------------------------------- quantity
  Widget _quantitySection(BuildContext context, LineFormSpec spec) {
    final unit = spec.showUnit ? _form.unit?.name : null;
    return FormSection(
      label: unit == null || unit.isEmpty
          ? spec.quantityLabel
          : '${spec.quantityLabel} ($unit)',
      required: true,
      child: QuantityPad(
        keyPrefix: 'line-qty',
        value: _form.effectiveQuantity,
        locked: _form.quantityLocked,
        onChanged: _form.setQuantity,
      ),
    );
  }

  // --------------------------------------------------------------- locations
  Widget _placeField({
    required String key,
    required TextEditingController controller,
    required List<List<dynamic>> icon,
    required String hint,
    required LinePlace? value,
    required Future<List<LinePlace>> Function(String) search,
    required ValueChanged<LinePlace?> onChanged,
    required bool editable,
  }) {
    if (!editable) {
      return ReadOnlyField(key: Key(key), icon: icon, text: value?.name ?? '', hint: hint);
    }
    return AppSearchField<LinePlace>(
      key: Key(key),
      keyPrefix: '$key-field',
      controller: controller,
      icon: icon,
      hint: hint,
      emptyText: 'Nothing found',
      selected: value,
      isSelected: (p) => p.id == value?.id,
      search: (q) => search(q).catchError((_) => <LinePlace>[]),
      title: (p) => p.name,
      onSelected: onChanged,
      onCleared: () => onChanged(null),
    );
  }

  Widget _sourceSection(BuildContext context, LineFormSpec spec) => FormSection(
    label: spec.sourceLocationLabel,
    required: widget.operation == LineOperation.count && spec.sourceLocationEditable,
    child: _placeField(
      key: 'line-source',
      controller: _sourceController,
      icon: HugeIcons.strokeRoundedLocation01,
      hint: spec.sourceLocationLabel,
      value: _form.source,
      search: _form.searchSourceLocations,
      onChanged: _form.setSource,
      editable: spec.sourceLocationEditable,
    ),
  );

  Widget _destinationSection(BuildContext context, LineFormSpec spec) => FormSection(
    label: 'Destination Location',
    child: _placeField(
      key: 'line-destination',
      controller: _destinationController,
      icon: HugeIcons.strokeRoundedLocation04,
      hint: 'Destination Location',
      value: _form.destination,
      search: _form.searchDestinationLocations,
      onChanged: _form.setDestination,
      editable: true,
    ),
  );

  // ---------------------------------------------------------------- packages
  Widget _packageSection(BuildContext context, LineFormSpec spec) => FormSection(
    label: spec.sourcePackageLabel,
    child: _placeField(
      key: 'line-package',
      controller: _packageController,
      icon: HugeIcons.strokeRoundedArchive,
      hint: spec.sourcePackageLabel,
      value: _form.package,
      search: _form.searchPackages,
      onChanged: _form.setPackage,
      editable: spec.sourcePackageEditable,
    ),
  );

  Widget _resultPackageSection(BuildContext context) => FormSection(
    label: 'Destination Package',
    child: _placeField(
      key: 'line-result-package',
      controller: _resultPackageController,
      icon: HugeIcons.strokeRoundedArchive,
      hint: 'Destination Package',
      value: _form.resultPackage,
      search: _form.searchPackages,
      onChanged: _form.setResultPackage,
      editable: true,
    ),
  );

  Widget _outermostSection(BuildContext context) => FormSection(
    label: 'Destination Container Package',
    child: _placeField(
      key: 'line-outermost-package',
      controller: _outermostController,
      icon: HugeIcons.strokeRoundedArchive,
      hint: 'Destination Container Package',
      value: _form.outermostPackage,
      search: _form.searchPackages,
      onChanged: _form.setOutermostPackage,
      editable: true,
    ),
  );

  Widget _ownerSection(BuildContext context, LineFormSpec spec) => FormSection(
    label: 'Owner',
    child: _placeField(
      key: 'line-owner',
      controller: _ownerController,
      icon: HugeIcons.strokeRoundedUser,
      hint: 'Owner',
      value: _form.owner,
      search: _form.searchOwners,
      onChanged: _form.setOwner,
      editable: spec.ownerEditable,
    ),
  );

  // --------------------------------------------------------------------- lot
  Widget _lotSection(BuildContext context, LineFormSpec spec) {
    final lot = _form.lot?.name ?? _form.lotName;
    final Widget field;
    if (!spec.lotEditable) {
      field = ReadOnlyField(
        key: const Key('line-lot'),
        icon: HugeIcons.strokeRoundedBarCode01,
        text: lot,
        hint: 'Serial/Lot Number',
      );
    } else if (spec.lot == LotInput.text) {
      field = AppInputBox(
        icon: HugeIcons.strokeRoundedBarCode01,
        child: TextField(
          key: const Key('line-lot'),
          controller: _lotController,
          onChanged: _form.setLotName,
          style: AppInput.textStyle(context),
          cursorColor: AppInput.iconColor(context),
          decoration: AppInput.bare(context, hint: 'Serial/Lot Number'),
        ),
      );
    } else {
      final creatable = spec.lot == LotInput.selectOrCreate;
      field = AppSearchField<LinePlace>(
        key: const Key('line-lot'),
        keyPrefix: 'line-lot-field',
        controller: _lotController,
        icon: HugeIcons.strokeRoundedBarCode01,
        hint: 'Serial/Lot Number',
        emptyText: 'No lots found',
        emptyHint: 'Type a lot/serial number to create it',
        isCreate: (p) => p.id == -1,
        selected: _form.lot,
        isSelected: (p) => p.id == _form.lot?.id,
        search: (q) async {
          final found = await _form.searchLots(q).catchError((_) => <LinePlace>[]);
          final typed = q.trim();
          // What was typed can be created, as Odoo's many2one offers — where the
          // operation type allows it, and whenever no lot matches it, so a
          // product with no lot or serial yet always gets its first one.
          if (typed.isNotEmpty &&
              !found.any((l) => l.name == typed) &&
              (creatable || found.isEmpty)) {
            return [...found, LinePlace(-1, typed)];
          }
          return found;
        },
        title: (p) => p.id == -1 ? 'Create "${p.name}"' : p.name,
        onSelected: (p) {
          if (p.id == -1) {
            _form.setLotName(p.name);
          } else {
            _form.setLot(p);
          }
        },
        // What is typed is the lot: saved as typed, it is found or created.
        onCleared: () {
          final typed = _lotController.text.trim();
          if (typed.isEmpty) {
            _form.setLot(null);
          } else {
            _form.setLotName(typed);
          }
        },
      );
    }

    final section = FormSection(
      label: 'Serial/Lot Number',
      required: _form.product?.isSerial ?? false,
      child: field,
    );
    final note = _form.serialNote;
    if (note == null && !_form.canAssignSerials) return section;

    final surfaces = context.surfaces;
    final primary = Theme.of(context).primaryColor;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        section,
        // A serial number is one unit; with a quantity above one it is the first of
        // that many. Said here, where it is typed, so a quantity is never dropped to
        // one without the operator seeing why.
        if (note != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              note.text,
              key: const Key('line-serial-note'),
              style: TextStyle(
                fontSize: 12.5,
                height: 1.35,
                fontWeight: note.error ? FontWeight.w600 : FontWeight.w400,
                color: note.error ? surfaces.danger : surfaces.textTertiary,
              ),
            ),
          ),
        // A serial number is one unit, so a line of ten needs ten of them: this makes
        // them all, as Odoo's own button does, instead of one at a time.
        if (_form.canAssignSerials)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              key: const Key('line-assign-serials'),
              onPressed: _form.submitting ? null : _assignSerials,
              icon: HugeIcon(icon: HugeIcons.strokeRoundedBarCode01, size: 18, color: primary),
              label: const Text('Assign serial numbers'),
              style: TextButton.styleFrom(
                foregroundColor: primary,
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
                textStyle: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
              ),
            ),
          ),
      ],
    );
  }

  // ---------------------------------------------------------- quantity in stock
  Widget _stockSection(BuildContext context) {
    final surfaces = context.surfaces;
    final quants = _form.quants;
    if (_form.product == null) return const SizedBox.shrink();
    if (_form.loadingDetails && quants.isEmpty) {
      return ListShimmer.buildFormShimmer(
        context,
        fields: const [FormShimmerField(height: 64), FormShimmerField(height: 64)],
        gap: 10,
      );
    }
    if (quants.isEmpty) return const SizedBox.shrink();

    final selectable = _form.groups.multiLocations || _form.groups.lots || _form.groups.owners;
    return Column(
      key: const Key('line-quants'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'Quantity in Stock',
          style: TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w700,
            color: surfaces.textSecondary,
          ),
        ),
        if (selectable)
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Text(
              'Select where else to pick the product from',
              style: TextStyle(fontSize: 12, color: surfaces.textTertiary),
            ),
          ),
        const SizedBox(height: 10),
        for (final quant in quants)
          _QuantTile(
            key: Key('line-quant-${quant.id}'),
            quant: quant,
            unit: _form.spec.showUnit ? _form.unit?.name : null,
            onTap: selectable ? () => _form.useQuant(quant) : null,
          ),
      ],
    );
  }

  // ----------------------------------------------------------------- buttons
}

/// One row of "Quantity in Stock": where the product is, in which lot, package and
/// whose, and how much. Tapping it takes the line from there.
class _QuantTile extends StatelessWidget {
  final StockQuant quant;
  final String? unit;
  final VoidCallback? onTap;

  const _QuantTile({super.key, required this.quant, this.unit, this.onTap});

  @override
  Widget build(BuildContext context) {
    final surfaces = context.surfaces;
    final details = [
      if (quant.lot != null) 'Lot ${quant.lot!.name}',
      if (quant.package != null) quant.package!.name,
      if (quant.owner != null) quant.owner!.name,
    ];
    final amount = quant.quantity == quant.quantity.roundToDouble()
        ? '${quant.quantity.toInt()}'
        : '${quant.quantity}';

    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Material(
        color: surfaces.card,
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(12),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: surfaces.border),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        quant.location?.name ?? '—',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                          color: surfaces.textPrimary,
                        ),
                      ),
                      if (details.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: 2),
                          child: Text(
                            details.join('  ·  '),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 12, color: surfaces.textSecondary),
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                Text(
                  unit == null ? amount : '$amount $unit',
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: surfaces.textPrimary,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
