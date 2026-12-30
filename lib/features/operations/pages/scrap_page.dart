import 'dart:async';

import 'package:flutter/material.dart';
import 'package:hugeicons/hugeicons.dart';

import '../../../core/odoo/odoo_compat.dart';
import '../../../core/services/haptics_service.dart';
import '../../../shared/widgets/bottom_action_bar.dart';
import '../../../shared/widgets/loaders/list_shimmer.dart';
import '../../../shared/widgets/navigation/app_back_button.dart';
import '../../../shared/widgets/snackbars/custom_snackbar.dart';
import '../../scan/pages/scan_page.dart';
import '../services/operations_service.dart';
import '../../../shared/widgets/forms/busy_lock.dart';
import '../../../shared/widgets/forms/form_parts.dart';
import '../widgets/scrap/scrap_form_parts.dart';
import '../widgets/scrap/scrap_insufficient_dialog.dart';
import '../../../shared/widgets/forms/quantity_field.dart';
import '../widgets/scrap/scrap_scan.dart';
import '../../../shared/widgets/forms/app_search_field.dart';
import '../../../core/exceptions/readable_error.dart';

/// The Scrap screen of a manufacturing order: what is scrapped, how many, from and
/// to where — the form of Odoo's own barcode Scrap screen on every release it has
/// one, 17 to 20, and the same `stock.scrap` form on 16.
///
/// What it shows follows the server it is talking to, as Odoo's does:
///
/// * the products offered are the order's — its components while it is open, what
///   it made once it is done ([productid]);
/// * the quantity has the digipad (0, -1, +1), except for a serial-numbered
///   product, which is scrapped one at a time;
/// * the lot field is there for a tracked product, with Lots & Serial Numbers on;
///   on Odoo 20 several serial numbers can be chosen;
/// * the locations are there with Storage Locations on — both editable, only the
///   scrap location (18) or neither (17), per [OdooCompat];
/// * Replenish Quantities is there from 18.
///
/// Closes with `true` when something was scrapped, so the order can be reloaded.
class ScrapPage extends StatefulWidget {
  /// The manufacturing order (`mrp.production`) being scrapped from.
  final int id;

  /// The products that can be scrapped — Odoo's `product_ids`.
  final List<int> productid;

  /// The order's reference, for the line under the app bar.
  final String? moName;

  const ScrapPage({
    super.key,
    required this.id,
    required this.productid,
    this.moName,
  });

  @override
  State<ScrapPage> createState() => _ScrapPageState();
}

class _ScrapPageState extends State<ScrapPage> {
  final _service = OperationsService();

  final _productController = TextEditingController();
  final _lotController = TextEditingController();
  final _sourceController = TextEditingController();
  final _scrapLocationController = TextEditingController();

  // What the server says about the form, known once [_load] is done.
  OdooCompat? _compat;
  bool _multiLocations = false;
  bool _lotAccess = true;
  bool _uomAccess = false;
  int? _companyId;
  bool _ready = false;

  // What the operator has entered.
  Map<String, dynamic>? _product;
  List<ScrapChip> _lots = [];
  double _quantity = 1;
  bool _replenish = false;
  Map<String, dynamic>? _source;
  Map<String, dynamic>? _scrapLocation;
  int? get _sourceId => _source?['id'] as int?;
  int? get _scrapLocationId => _scrapLocation?['id'] as int?;

  bool _submitting = false;

  /// Set once a scrap went through and the screen is on its way out, so Scrap keeps
  /// spinning for the length of the slide rather than turning back into a button.
  bool _leaving = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _productController.dispose();
    _lotController.dispose();
    _sourceController.dispose();
    _scrapLocationController.dispose();
    super.dispose();
  }

  // ---------------------------------------------------------------- loading

  /// Asks the server what the form is made of — the release, the groups that show
  /// its blocks — and where a scrap from this order starts. The form is a skeleton
  /// until it knows, so nothing pops in or changes place afterwards.
  Future<void> _load() async {
    final results = await Future.wait<Object?>([
      OdooCompat.current(),
      _service.hasMultiLocationAccess(),
      _service.hasLotAccess(),
      _service.hasUomAccess(),
      // Defaults are a convenience: if the lookup fails the fields stay blank for
      // the operator to fill.
      _service.fetchScrapDefaultLocations(widget.id).then<Object?>(
        (value) => value,
        onError: (_) => const <String, dynamic>{},
      ),
    ]);
    if (!mounted) return;

    final defaults = results[4] as Map<String, dynamic>;
    final source = defaults['source'] as Map<String, dynamic>?;
    final destination = defaults['destination'] as Map<String, dynamic>?;
    setState(() {
      _compat = results[0] as OdooCompat;
      _multiLocations = results[1] as bool;
      _lotAccess = results[2] as bool;
      _uomAccess = results[3] as bool;
      _companyId = defaults['companyId'] as int?;
      if (source != null) {
        _source = source;
        _sourceController.text = '${source['complete_name']}';
      }
      if (destination != null) {
        _scrapLocation = destination;
        _scrapLocationController.text = '${destination['complete_name']}';
      }
      _ready = true;
    });
  }

  // ------------------------------------------------------------------ state

  String get _tracking => OdooCompat.normalizeTracking(_product?['tracking']);
  bool get _tracked => _product != null && _tracking != 'none';
  bool get _serial => _product != null && _tracking == 'serial';
  bool get _showLot => _tracked && _lotAccess;
  bool get _severalLots => (_compat?.scrapTakesSeveralLots ?? false) && _serial;

  /// The quantity that will be scrapped. A serial-numbered product is scrapped one
  /// unit per serial number: one, or — where several can be chosen — as many as
  /// were chosen.
  double get _effectiveQuantity => _serial
      ? (_severalLots ? (_lots.isEmpty ? 1 : _lots.length).toDouble() : 1)
      : _quantity;

  String? get _unit {
    if (!_uomAccess || _product == null) return null;
    final uom = _product!['uom_id'];
    return uom is List && uom.length > 1 ? '${uom[1]}' : null;
  }

  String get _productName => '${_product?['display_name'] ?? _product?['name'] ?? ''}';

  void _selectProduct(Map<String, dynamic> product) {
    setState(() {
      _product = product;
      _productController.text = '${product['display_name'] ?? product['name']}';
      // A new product starts from one, with none of the last one's lots
      // (`stock.scrap._compute_scrap_qty`, and `on_barcode_scanned`).
      _quantity = 1;
      _lots = [];
      _lotController.clear();
    });
  }

  void _forgetProduct() {
    if (_product == null) return;
    setState(() {
      _product = null;
      _quantity = 1;
      _lots = [];
      _lotController.clear();
    });
  }

  void _selectLot(Map<String, dynamic> lot) {
    final chip = ScrapChip(lot['id'] as int, '${lot['name']}');
    setState(() {
      if (_severalLots) {
        if (!_lots.any((l) => l.id == chip.id)) _lots = [..._lots, chip];
        _lotController.clear();
      } else {
        _lots = [chip];
        _lotController.text = chip.name;
      }
    });
  }

  void _forgetLot() {
    if (_lots.isEmpty || _severalLots) return;
    setState(() => _lots = []);
  }

  // ------------------------------------------------------------------- scan

  /// Reads a barcode into the form the way `stock.scrap.on_barcode_scanned` does:
  /// the product already chosen, scanned again, is one more; another product (or
  /// a lot or serial number, which names its product) starts at one.
  Future<void> _scan() async {
    final code = await Navigator.push<String>(
      context,
      MaterialPageRoute(builder: (_) => const ScanPage(isProduct: true)),
    );
    if (code == null || !mounted) return;

    try {
      final result = await _service.resolveScrapScan(code, widget.productid);
      if (!mounted) return;
      final scanned = ScrapScan.apply(
        ScrapEntry(product: _product, lots: _lots, quantity: _quantity),
        result,
        severalLots: (_compat?.scrapTakesSeveralLots ?? false),
      );
      if (scanned != null) {
        unawaited(HapticsService.success());
        _show(scanned);
      } else if (result['kind'] == 'notAllowed') {
        unawaited(HapticsService.warning());
        CustomSnackbar.showWarning(
          context,
          'That is not one of the products of this order',
        );
      } else {
        unawaited(HapticsService.warning());
        CustomSnackbar.showInfo(context, 'No product or lot found for "$code"');
      }
    } catch (e) {
      if (!mounted) return;
      CustomSnackbar.showError(
        context,
        readableOdooError(
          e,
          generic: "Couldn't read this scan. Please try again.",
        ),
      );
    }
  }

  /// Puts what a scan made of the form on screen.
  void _show(ScrapEntry entry) {
    final product = entry.product!;
    setState(() {
      _product = product;
      _productController.text = '${product['display_name'] ?? product['name']}';
      _quantity = entry.quantity;
      _lots = entry.lots;
      _lotController.text = (_severalLots || entry.lots.isEmpty)
          ? ''
          : entry.lots.first.name;
    });
  }

  // ----------------------------------------------------------------- submit

  /// What stops the scrap, as the server would — said before asking it.
  String? _problem() {
    if (_product == null) return 'Please select a product';
    if (_effectiveQuantity <= 0) return 'You can only enter positive quantities';
    if (_showLot && _lots.isEmpty) {
      return _serial ? 'Please select a serial number' : 'Please select a lot number';
    }
    // Where the location fields are shown they are required, as in Odoo.
    if (_multiLocations) {
      if ((_compat?.scrapShowsSourceLocation ?? true) && _sourceId == null) {
        return 'Please select the source location';
      }
      if (_scrapLocationId == null) return 'Please select the scrap location';
    }
    return null;
  }

  Future<void> _submit() async {
    final problem = _problem();
    if (problem != null) {
      unawaited(HapticsService.warning());
      CustomSnackbar.showWarning(context, problem);
      return;
    }

    setState(() => _submitting = true);
    try {
      // The background defaults may not have answered yet; `company_id` is never
      // left to the (possibly wrong) switcher.
      final companyId = _companyId ??
          (await _service.fetchScrapDefaultLocations(widget.id))['companyId'] as int?;
      final outcome = await _service.scrapProduction(
        productionId: widget.id,
        productId: _product!['id'] as int,
        quantity: _effectiveQuantity,
        sourceLocationId: _sourceId,
        scrapLocationId: _scrapLocationId,
        lotIds: [for (final lot in _lots) lot.id],
        companyId: companyId,
        replenish: (_compat?.scrapShowsReplenish ?? false) && _replenish,
      );
      if (!mounted) return;

      if (outcome['done'] == true) {
        _finish();
        return;
      }
      await _askInsufficient(outcome);
    } catch (e) {
      if (!mounted) return;
      unawaited(HapticsService.error());
      CustomSnackbar.showError(
        context,
        readableOdooError(
          e,
          generic: "Couldn't scrap this. Please try again.",
        ),
      );
    } finally {
      if (mounted && !_leaving) setState(() => _submitting = false);
    }
  }

  /// There is less in stock than is being scrapped: ask, then answer Odoo's wizard
  /// either way — the scrap was already made for the check, and has to be either
  /// completed or deleted.
  Future<void> _askInsufficient(Map<String, dynamic> outcome) async {
    final proceed = await showScrapInsufficientDialog(
      context,
      productName: _productName.isEmpty ? null : _productName,
    );
    if (!mounted) return;
    try {
      await _service.finishInsufficientScrap(
        wizardContext: Map<String, dynamic>.from(
          outcome['wizardContext'] as Map? ?? const {},
        ),
        confirm: proceed,
      );
    } catch (e) {
      final wentThrough = await _service.settleFailedScrap(
        e,
        scrapId: outcome['scrapId'] as int?,
        moveId: outcome['moveId'] as int?,
      );
      // Not wanted, and not made: there is nothing to report.
      if (!wentThrough && proceed) rethrow;
    }
    if (!mounted || !proceed) return;
    _finish();
  }

  void _finish() {
    unawaited(HapticsService.success());
    CustomSnackbar.showSuccess(context, 'Scrap completed');
    _leaving = true;
    Navigator.pop(context, true);
  }

  // ------------------------------------------------------------------ build

  @override
  Widget build(BuildContext context) {
    final label = _compat?.scrapButtonLabel ?? 'Scrap';
    final busy = !_ready || _submitting;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return PopScope(
      // Nothing to leave through while Odoo is being asked: the scrap is half made.
      canPop: !_submitting,
      child: Scaffold(
        backgroundColor: isDark ? Colors.grey[900]! : Colors.white,
        appBar: AppBar(
          backgroundColor: isDark ? Colors.grey[900]! : Colors.white,
          leading: const AppBackButton(),
          title: const Text(
            'Scrap product',
            style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
          ),
        ),
        body: AnimatedSwitcher(
          duration: const Duration(milliseconds: 250),
          // Locked while the scrap is being made: Odoo is answering for the
          // values the form had when Scrap was pressed, so none may change.
          child: _ready
              ? BusyLock(
                  key: const ValueKey('form-lock'),
                  busy: _submitting,
                  child: _form(context),
                )
              : _skeleton(context),
        ),
        bottomNavigationBar: BottomActionBar(
          children: [
            BottomActionBar.outlined(
              key: const Key('scrap-discard'),
              onPressed: _submitting ? null : () => Navigator.pop(context),
              icon: HugeIcon(
                icon: HugeIcons.strokeRoundedCancel01,
                size: 18,
                color: Theme.of(context).primaryColor,
              ),
              label: 'Discard',
            ),
            BottomActionBar.filled(
              context,
              key: const Key('scrap-submit'),
              onPressed: busy ? null : _submit,
              icon: _submitting
                  ? BottomActionBar.spinner(Colors.white)
                  : const HugeIcon(
                      icon: HugeIcons.strokeRoundedRecycle01,
                      size: 18,
                      color: Colors.white,
                    ),
              label: _submitting ? 'Scrapping...' : label,
              working: _submitting,
            ),
          ],
        ),
      ),
    );
  }

  /// The form, as a skeleton, while the server has yet to say what it is made of.
  Widget _skeleton(BuildContext context) {
    return SingleChildScrollView(
      key: const ValueKey('skeleton'),
      physics: const NeverScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
      child: ListShimmer.buildFormShimmer(
        context,
        fields: const [
          FormShimmerField(height: 40),
          FormShimmerField(label: 70, height: 52, trailing: 52),
          FormShimmerField(label: 70, height: 52),
          FormShimmerField(label: 100, height: 52),
          FormShimmerField(label: 90, height: 52),
        ],
      ),
    );
  }

  Widget _form(BuildContext context) {
    final compat = _compat!;
    final showSource = _multiLocations && compat.scrapShowsSourceLocation;
    final locked = !compat.scrapLocationsEditable;
    // With the keyboard up there is less screen; the form gets room to scroll a
    // low field up to where its list has space below it.
    final keyboard = MediaQuery.viewInsetsOf(context).bottom;

    return SingleChildScrollView(
      key: const ValueKey('form'),
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      // Always draggable, so the keyboard closing mid-drag cannot switch
      // dragging off during layout (see `AppSheet`).
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,

        children: [
          if (widget.moName != null && widget.moName!.isNotEmpty) ...[
            ScrapOrderBanner(orderName: widget.moName!),
            const SizedBox(height: 20),
          ],

          // ------------------------------------------------------- product
          FormSection(
            label: 'Product',
            required: true,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: AppSearchField<Map<String, dynamic>>(
                    key: const Key('scrap-product'),
                    keyPrefix: 'scrap-field',
                    controller: _productController,
                    icon: HugeIcons.strokeRoundedPackage,
                    hint: 'Product',
                    emptyText: 'No products found',
                    selected: _product,
                    isSelected: (p) => p['id'] == _product?['id'],
                    search: (q) => _service
                        .fetchMOComponents(q, widget.productid)
                        .catchError((_) => <Map<String, dynamic>>[]),
                    title: (p) => '${p['display_name'] ?? p['name']}',
                    onSelected: _selectProduct,
                    onCleared: _forgetProduct,
                  ),
                ),
                const SizedBox(width: 12),
                _scanButton(context),
              ],
            ),
          ),

          // ---------------------------------------------------------- lots
          AnimatedSize(
            duration: const Duration(milliseconds: 200),
            curve: Curves.easeOut,
            alignment: Alignment.topCenter,
            child: _showLot
                ? Padding(
                    padding: const EdgeInsets.only(top: 20),
                    child: FormSection(
                      label: _serial ? 'Serial Number' : 'Lot Number',
                      required: true,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          AppSearchField<Map<String, dynamic>>(
                            key: const Key('scrap-lot'),
                            keyPrefix: 'scrap-field',
                            controller: _lotController,
                            icon: HugeIcons.strokeRoundedBarCode01,
                            hint: _serial ? 'Serial Number' : 'Lot Number',
                            emptyText: 'No lots found',
                            selected: (_severalLots || _lots.isEmpty)
                                ? null
                                : {'id': _lots.first.id, 'name': _lots.first.name},
                            isSelected: (l) => _lots.any((c) => c.id == l['id']),
                            search: (q) => _service
                                .fetchLots(q, _product!['id'] as int, companyId: _companyId)
                                .catchError((_) => <Map<String, dynamic>>[]),
                            title: (l) => '${l['name']}',
                            onSelected: _selectLot,
                            onCleared: _forgetLot,
                          ),
                          if (_severalLots)
                            ScrapLotChips(
                              chips: _lots,
                              onRemove: (chip) => setState(
                                () => _lots = _lots.where((l) => l.id != chip.id).toList(),
                              ),
                            ),
                        ],
                      ),
                    ),
                  )
                : const SizedBox(width: double.infinity),
          ),

          // ----------------------------------------------------- quantity
          const SizedBox(height: 20),
          FormSection(
            label: 'Quantity',
            required: true,
            child: QuantityField(
              keyPrefix: 'scrap-qty',
              value: _effectiveQuantity,
              unit: _unit,
              locked: _serial,
              onChanged: (value) => setState(() => _quantity = value),
            ),
          ),

          // --------------------------------------------------- locations
          AnimatedSize(
            duration: const Duration(milliseconds: 200),
            curve: Curves.easeOut,
            alignment: Alignment.topCenter,
            child: _multiLocations
                ? Padding(
                    padding: const EdgeInsets.only(top: 20),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (showSource) ...[
                          FormSection(
                            label: 'Source Location',
                            required: !locked,
                            child: locked
                                ? ReadOnlyField(
                                    key: const Key('scrap-source'),
                                    icon: HugeIcons.strokeRoundedLocation01,
                                    text: _sourceController.text,
                                    hint: 'Source Location',
                                  )
                                : _locationField(
                                    key: const Key('scrap-source'),
                                    controller: _sourceController,
                                    hint: 'Source Location',
                                    scrap: false,
                                    selected: _source,
                                    onSelected: (l) => _source = l,
                                  ),
                          ),
                          const SizedBox(height: 20),
                        ],
                        FormSection(
                          label: 'Scrap Location',
                          required: !locked,
                          child: locked
                              ? ReadOnlyField(
                                  key: const Key('scrap-destination'),
                                  icon: HugeIcons.strokeRoundedLocation04,
                                  text: _scrapLocationController.text,
                                  hint: 'Scrap Location',
                                )
                              : _locationField(
                                  key: const Key('scrap-destination'),
                                  controller: _scrapLocationController,
                                  hint: 'Scrap Location',
                                  scrap: true,
                                  selected: _scrapLocation,
                                  onSelected: (l) => _scrapLocation = l,
                                ),
                        ),
                      ],
                    ),
                  )
                : const SizedBox(width: double.infinity),
          ),

          // -------------------------------------------------- replenish
          if (compat.scrapShowsReplenish) ...[
            const SizedBox(height: 20),
            ScrapSwitchRow(
              title: 'Replenish Quantities',
              subtitle: 'Trigger replenishment for scrapped products',
              value: _replenish,
              onChanged: _submitting ? null : (v) => setState(() => _replenish = v),
            ),
          ],

          // Room for a low field to be scrolled up while the keyboard is open.
          AnimatedContainer(
            duration: const Duration(milliseconds: 200),
            curve: Curves.easeOut,
            height: keyboard > 0 ? 280 : 0,
          ),
        ],
      ),
    );
  }

  /// A location the operator can pick: the internal locations for the source, the
  /// company's scrap locations for the destination.
  Widget _locationField({
    required Key key,
    required TextEditingController controller,
    required String hint,
    required bool scrap,
    required Map<String, dynamic>? selected,
    required void Function(Map<String, dynamic>? location) onSelected,
  }) {
    return AppSearchField<Map<String, dynamic>>(
      key: key,
      keyPrefix: 'scrap-field',
      controller: controller,
      icon: scrap ? HugeIcons.strokeRoundedLocation04 : HugeIcons.strokeRoundedLocation01,
      hint: hint,
      emptyText: 'No locations found',
      selected: selected,
      isSelected: (l) => l['id'] == selected?['id'],
      search: (q) =>
          (scrap
                  ? _service.fetchScrapLocations(q, companyId: _companyId)
                  : _service.fetchLocations(q, companyId: _companyId))
              .catchError((_) => <Map<String, dynamic>>[]),
      title: (l) => '${l['complete_name']}',
      onSelected: (l) => setState(() => onSelected(l)),
      onCleared: () => setState(() => onSelected(null)),
    );
  }

  Widget _scanButton(BuildContext context) {
    final primary = Theme.of(context).primaryColor;
    return InkWell(
      key: const Key('scrap-scan'),
      onTap: _scan,
      borderRadius: BorderRadius.circular(12),
      child: Container(
        width: 52,
        height: 52,
        decoration: BoxDecoration(
          color: primary.withValues(alpha: 0.10),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: primary.withValues(alpha: 0.5)),
        ),
        child: Icon(Icons.qr_code_scanner, color: primary),
      ),
    );
  }
}
