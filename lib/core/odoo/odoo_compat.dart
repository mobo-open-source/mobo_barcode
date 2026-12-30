import 'package:flutter/foundation.dart';

import 'odoo_version.dart';
import 'stock_barcode_module.dart';

/// Version-dependent field names, domain leaves and method availability for
/// Odoo 16 / 17 / 18 / 19 / 20, plus the one edition-dependent fact the barcode
/// screens need: whether Enterprise `stock_barcode` is installed.
///
/// Every entry below was verified against the Odoo source for all five
/// releases. The comment on each member records the release that changed it, so
/// adding a new version means checking these members rather than hunting
/// through call sites.
class OdooCompat {
  /// Major version this instance describes, e.g. `16`.
  final int major;

  /// Whether the Enterprise `stock_barcode` module is installed.
  ///
  /// When it is, the app uses the module's controllers and model methods; when
  /// it is not (Community), every one of them has a plain-RPC replacement. Not
  /// a release difference, but it lives here so call sites that already ask
  /// [OdooCompat] which fields exist get the edition answered in the same
  /// place. Defaults to true so a hand-built table describes Enterprise, the
  /// edition this app was written against.
  final bool hasStockBarcode;

  const OdooCompat(this.major, {this.hasStockBarcode = true});

  /// Compat table for the currently connected server.
  ///
  /// Holds no cache of its own: [OdooVersion.major] reads the live session every
  /// call, so switching or adding an account is picked up immediately.
  /// [StockBarcodeModule.isInstalled] does cache, but keyed by server and
  /// database, so an account switch never sees the previous server's answer.
  static Future<OdooCompat> current() async =>
      debugCurrent ??
      OdooCompat(
        await OdooVersion.major(),
        hasStockBarcode: await StockBarcodeModule.isInstalled(),
      );

  /// Answers [current] with a fixed table instead of asking the server; set by
  /// tests that run the scan code against a fake one.
  @visibleForTesting
  static OdooCompat? debugCurrent;

  // ---------------------------------------------------------------- products

  /// Odoo 18 replaced the `type == 'product'` selection value with a dedicated
  /// `is_storable` boolean. `is_storable` does not exist in 16/17, and
  /// `type='product'` is not a valid value in 18/19.
  bool get usesIsStorable => major >= 18;

  /// Domain leaf selecting storable (inventory-tracked) products.
  List<dynamic> get storableLeaf => usesIsStorable
      ? const ['is_storable', '=', true]
      : const ['type', '=', 'product'];

  /// Context defaults that pre-set a new product as storable.
  Map<String, dynamic> get storableDefaultsContext => usesIsStorable
      ? const {'default_is_storable': true}
      : const {'default_type': 'product'};

  /// Odoo 18 dropped `detailed_type` (it existed in 16/17 only).
  bool get hasDetailedType => major < 18;

  // -------------------------------------------------------- stock.move.line

  /// Processed quantity on `stock.move.line`.
  /// Odoo 17 renamed `qty_done` to `quantity`.
  String get moveLineQty => major >= 17 ? 'quantity' : 'qty_done';

  /// Quantity expressed in the product's UoM. Odoo 17 added it; absent in 16.
  String? get moveLineQtyProductUom =>
      major >= 17 ? 'quantity_product_uom' : null;

  /// Reserved quantity on `stock.move.line`.
  /// Odoo 17 folded `reserved_uom_qty` into `quantity`.
  String get moveLineReservedQty =>
      major >= 17 ? 'quantity' : 'reserved_uom_qty';

  /// Odoo 16's `stock.move.line` carries `reserved_uom_qty` (the demand shown
  /// by its barcode screen). From 17 on there is no such server field — the
  /// barcode client computes a same-named value in the browser — so the demand
  /// has to come from the move's `product_uom_qty` instead.
  bool get moveLineHasReservedQty => major < 17;

  /// Odoo 17 introduced `picked`, which marks a line as actually processed.
  /// On 16 a non-zero `qty_done` carries that meaning by itself.
  bool get hasPicked => major >= 17;

  // ------------------------------------------------------------- stock.move

  /// Processed quantity on `stock.move`.
  /// Odoo 17 renamed `quantity_done` to `quantity`.
  String get moveQty => major >= 17 ? 'quantity' : 'quantity_done';

  /// Reserved quantity on `stock.move`.
  /// Odoo 17 removed `reserved_availability`; `quantity` covers it.
  String get moveReservedQty =>
      major >= 17 ? 'quantity' : 'reserved_availability';

  // ------------------------------------------------------------ line forms

  /// Whether a move line has `outermost_result_package_id` — the "Destination
  /// Container Package". Odoo 19 added it, but in the Enterprise `stock_barcode`
  /// module: a Community server has no such field to read or write.
  bool get hasOutermostPackage => major >= 19 && hasStockBarcode;

  // ------------------------------------------------------------ line delete

  /// The `stock.quant` method that takes a line out of an inventory count: it
  /// clears the counted quantity and the "set" flag, so the line is no longer part
  /// of the count. Odoo 17 named it `action_clear_inventory_quantity`; before it
  /// the same thing was `action_set_inventory_quantity_to_zero`
  /// (`stock/models/stock_quant.py`).
  String get clearCountMethod => major >= 17
      ? 'action_clear_inventory_quantity'
      : 'action_set_inventory_quantity_to_zero';

  // ------------------------------------------------------------ stock.scrap

  /// `should_replenish` was added in Odoo 17.
  bool get hasScrapShouldReplenish => major >= 17;

  /// The enterprise `stock_barcode` module adds `product_reference_code` and
  /// `image_1920` to `stock.quant` from Odoo 17 on. Odoo 16's `stock_barcode`
  /// does not, and Community has neither, so those two fields must be left out
  /// of 16 requests and of every request to a server without the module.
  bool get hasQuantBarcodeFields => major >= 17 && hasStockBarcode;

  /// The enterprise `stock_barcode` module gained
  /// `stock.picking.action_create_return_picking` in Odoo 17. Odoo 16's barcode
  /// module has no Return action at all, so the app hides its Return button
  /// there to match.
  bool get hasBarcodeReturnPicking => major >= 17;

  // -------------------------------------------------------- mrp.production

  /// The date a manufacturing order is scheduled to start.
  ///
  /// Odoo 17 merged the scheduled and the actual start into `date_start`. Before
  /// that `date_start` was the *actual* start — read-only and empty until work
  /// began — and the schedule lived in `date_planned_start`, which is also what
  /// 16's own `_order` and date filter use. Reading `date_start` on 16 left every
  /// order that had not started without a date.
  String get moScheduledDateField =>
      major >= 17 ? 'date_start' : 'date_planned_start';

  /// Unit of measure of the product being produced. Odoo 20 renamed
  /// `product_uom_id` to `uom_id` on `mrp.production`.
  String get moUomField => major >= 20 ? 'uom_id' : 'product_uom_id';

  /// Whether `mrp.production.set_qty_producing()` can be called over RPC. It is
  /// public in 17, 18, 19 and 20, and is what Odoo's own barcode form calls after
  /// saving a changed producing quantity: it carries `qty_producing` over to the
  /// component and by-product moves, which a plain write of the field does not.
  ///
  /// Odoo 16 has only the private `_set_qty_producing` — behind the form's
  /// onchange — which call_kw refuses, so there the same carry-over is done move
  /// by move (see `CountInventoryService.propagateProducingQuantity`).
  bool get hasPublicSetQtyProducing => major >= 17;

  /// The lot or serial being produced. 19 turned the many2one
  /// `lot_producing_id` (16, 17, 18) into the many2many `lot_producing_ids`, so
  /// that an order for several serial-tracked units can carry one per unit.
  String get moLotProducingField =>
      major >= 19 ? 'lot_producing_ids' : 'lot_producing_id';

  /// Whether [moLotProducingField] holds several lots.
  bool get moLotProducingIsMany => major >= 19;

  /// Whether changing the produced lot on a *done* order reaches the finished
  /// move lines. 16, 17 and 18 write `lot_id` onto them in `mrp.production.write`;
  /// 19 and 20 dropped that branch, so the lot would change on the order and not
  /// on what was produced.
  bool get doneOrderLotFollowsWrite => major <= 18;

  /// Whether a serial-tracked order can be produced in more than one unit.
  /// 17 and 18 hold to one — the barcode client refuses more ("To produce more
  /// products create a new MO") and core forces `qty_producing` back to 1 — while
  /// 19 and 20 take one serial number per unit.
  bool get moSerialAllowsMoreThanOne => major >= 19;

  /// Odoo 19 dropped `stock.move.name` entirely — `_rec_name` moved to the
  /// new computed `reference` field, and the model has no `name` field to
  /// write at all (`odoo/orm/models.py` raises `ValueError("Invalid field
  /// 'name' in 'stock.move'")` on `create`/`write` if it's passed). On
  /// 16/17/18 it is a required `Char` field (`stock/models/stock_move.py`)
  /// that must be supplied when creating a move by hand.
  bool get hasMoveNameField => major < 19;

  // ----------------------------------------------------------- stock.scrap

  /// Odoo 19 removed `stock.location.scrap_location` entirely and reverted
  /// `stock.scrap.scrap_location_id`'s domain back to
  /// `[('usage', '=', 'inventory')]` — the pre-17 approach (verified in
  /// `addons/stock/models/stock_scrap.py`: 16/17/18 use
  /// `[('scrap_location', '=', True)]`, 19 uses `[('usage', '=',
  /// 'inventory')]`, and 19's `stock_location.py` has no `scrap_location`
  /// field left to filter on at all — searching it raises "Invalid field
  /// 'scrap_location' in condition").
  bool get hasScrapLocationFlag => major < 19;

  /// Domain leaf selecting scrap locations, following [hasScrapLocationFlag].
  List<dynamic> get scrapLocationLeaf => hasScrapLocationFlag
      ? const ['scrap_location', '=', true]
      : const ['usage', '=', 'inventory'];

  // ------------------------------------------------------- barcode scrap UI

  /// Odoo 17's barcode Scrap screen hardcodes `location_id` and
  /// `scrap_location_id` as `readonly="1"` — the operator sees the computed
  /// defaults but can never edit them
  /// (`stock_barcode_mrp/views/stock_scrap.xml`, 17 only). 18 and 19 leave
  /// both editable until the record is done
  /// (`stock_barcode/views/stock_scrap_views.xml`).
  bool get scrapLocationsEditable => major != 17;

  /// Odoo 18's barcode Scrap screen drops the Source Location field
  /// entirely — only Scrap (destination) Location is shown. 17 and 19 both
  /// show it (verified in each version's `scrap_product_selector` view).
  bool get scrapShowsSourceLocation => major != 18;

  /// What the barcode Scrap screen's confirming button says: "Confirm" on 17,
  /// "Scrap" on 18 and later (`scrap_product_selector`'s `o_save` button; 17's
  /// lives in `stock_barcode_mrp/views/stock_scrap.xml`).
  String get scrapButtonLabel => major == 17 ? 'Confirm' : 'Scrap';

  /// Where a scrap from a manufacturing order starts. Odoo 16 and 17 work it out
  /// from the order's moves: its source location while it still has raw
  /// materials to consume, otherwise its destination (`_onchange_production_id`).
  /// Odoo 18 and later work it out from the order's state: the source location
  /// until the order is done, its destination after (`_compute_location_id`).
  bool get scrapSourceFollowsOrderState => major >= 18;

  /// Odoo 20's Scrap form holds the lots in a many2many (`lot_ids`), so several
  /// serial numbers can be scrapped at once; before it, one `lot_id`.
  bool get scrapTakesSeveralLots => major >= 20;

  /// Odoo 20 rewrote `read_group`: it no longer takes `fields`/`lazy` and returns
  /// tuples (`odoo/orm/models.py`). The dict-shaped grouping the list headers
  /// read — a `__count` and the group's own domain per row — is
  /// `formatted_read_group` there (`addons/web/models/models.py`), whose domain
  /// is only the group's own part (`__extra_domain`), not the whole search.
  bool get groupsViaFormattedReadGroup => major >= 20;

  /// "Replenish Quantities" only appears in the barcode Scrap screen from
  /// Odoo 18 on, even though the underlying `should_replenish` field exists
  /// on the model since 17 (see [hasScrapShouldReplenish]) — 17's barcode
  /// view simply never renders it.
  bool get scrapShowsReplenish => major >= 18;

  /// Whether the barcode client's `produceQty()` decides per move with
  /// `stock.move.manual_consumption` — a raw-material move is auto-filled when
  /// the produced quantity increases, or must be scanned individually. That
  /// client exists from Odoo 17 (the Manufacturing screen of `stock_barcode_mrp`)
  /// until 19; 20 reads `picked` instead — see [consumptionFollowsPicked].
  ///
  /// The *field* is older: it is on `stock.move` in 16 too (`mrp/models/
  /// stock_move.py`), where 16's own `_set_qty_producing` honours it, but 16 has
  /// no barcode Manufacturing screen and so no `produceQty()` — see
  /// [hasPublicSetQtyProducing] for how 16 is handled.
  bool get hasManualConsumption => major >= 17 && major < 20;

  /// Odoo 20 dropped `manual_consumption` and let the `picked` flag carry its
  /// meaning: a raw-material move whose lines are picked was handled by the
  /// operator, and is left alone when the produced quantity changes
  /// (`mrp.production._set_qty_producing` skips picked moves, and
  /// `stock_barcode_mrp`'s `isManualConsumptionLine` is `picked || !quantity`).
  /// Lines filled in automatically are therefore left unpicked.
  bool get consumptionFollowsPicked => major >= 20;

  // ---------------------------------------------------------------- packages

  /// Model holding physical packages.
  ///
  /// Odoo 19 renamed `stock.quant.package` to `stock.package`. The field names
  /// that point at it — `package_id`, `result_package_id` on
  /// `stock.move.line`, `package_id` on `stock.quant` — are unchanged; only the
  /// model itself moved.
  String get packageModel =>
      major >= 19 ? 'stock.package' : 'stock.quant.package';

  /// Key under which `/stock_barcode/get_specific_barcode_data` returns
  /// packages. Follows [packageModel].
  String get packageDataKey => packageModel;

  /// The package field listing the quants it holds — what Odoo's package form
  /// shows as "Content". Odoo 19 added `contained_quant_ids`, which also takes
  /// in the quants of the packages inside it; before that there was only
  /// `quant_ids`.
  String get packageContentField =>
      major >= 19 ? 'contained_quant_ids' : 'quant_ids';

  /// Whether a package can sit inside another one (`parent_package_id`, the
  /// package form's "Container"). Odoo 19 added it.
  bool get hasPackageContainer => major >= 19;

  /// Whether `/stock_barcode/get_specific_barcode_data` returns every record a
  /// barcode matches. Odoo 16 to 18 return one per model unless the database is
  /// GS1; 19 rewrote the endpoint to return them all.
  bool get returnsEveryMatch => major >= 19;

  /// Model describing a barcode that stands for several units of a product.
  ///
  /// Odoo 19 replaced `product.packaging` with `product.uom`.
  String get packagingModel => major >= 19 ? 'product.uom' : 'product.packaging';

  /// Odoo 19's `product.uom` says how many units a barcode stands for by
  /// naming a `uom_id` rather than by carrying `product.packaging`'s `qty`
  /// float, so the quantity has to be derived from the UoM's ratio instead of
  /// read from a field.
  bool get packagingCarriesQty => major < 19;

  /// Whether `uom.uom.factor` counts reference units per unit of this UoM.
  ///
  /// Odoo 19 inverted the field's meaning. Up to 18, `factor` is a ratio and
  /// converting reads `qty / from.factor * to.factor`; from 19 it is an
  /// absolute quantity and the same conversion reads
  /// `qty * from.factor / to.factor`. Using the wrong direction turns a dozen
  /// into a twelfth.
  bool get uomFactorIsAbsolute => major >= 19;

  /// Converts [qty] expressed in [fromFactor] into the UoM with [toFactor],
  /// applying whichever direction this release uses.
  double convertUomQty(double qty, double fromFactor, double toFactor) {
    if (fromFactor == 0 || toFactor == 0) return qty;
    return uomFactorIsAbsolute
        ? qty * fromFactor / toFactor
        : qty / fromFactor * toFactor;
  }

  // ---------------------------------------------------------------- wizards

  /// Odoo 19 removed the `stock.track.confirmation` wizard. On 19 the tracking
  /// confirmation step does not exist and must be skipped.
  bool get hasTrackConfirmation => major < 19;

  // ---------------------------------------------------------------- tracking

  /// The tracking method of a product — `lot`, `serial` or `none` — from the
  /// value Odoo sent for a `tracking` / `has_tracking` field.
  ///
  /// Odoo 20 removed `'none'` from that selection ("False on a storable
  /// product means it's tracked by quantity only", `stock/models/product.py`),
  /// so an untracked product now arrives as `false`. Reading it with
  /// `as String?`, or `.toString()`, either throws or yields the text
  /// "false", which then reads as *tracked*. Every release's untracked product
  /// is `'none'` here.
  static String normalizeTracking(Object? value) =>
      value is String && value.isNotEmpty ? value : 'none';

  // ------------------------------------------------------------ access checks

  /// Odoo 18 made `res.users.has_group` a record method, called with
  /// `([uid], group)`. Odoo 16 and 17 declare it `@api.model` and take the group
  /// alone, so the 18 shape raises there.
  bool get hasGroupIsRecordMethod => major >= 18;

  /// `has_access(operation)` — the ORM's own "may I" question — exists from
  /// Odoo 18. Before that it is `check_access_rights(operation,
  /// raise_exception=False)`, which Odoo 20 removed.
  bool get hasHasAccessApi => major >= 18;

  // ------------------------------------------------------- units of measure

  /// Odoo 20 renamed the unit-of-measure many2one on `stock.move` from
  /// `product_uom` to `uom_id`.
  String get moveUomField => major >= 20 ? 'uom_id' : 'product_uom';

  /// Odoo 20 renamed the unit-of-measure many2one on `stock.quant` and
  /// `stock.move.line` from `product_uom_id` to `uom_id`.
  String get lineUomField => major >= 20 ? 'uom_id' : 'product_uom_id';

  // ----------------------------------------------------------------- returns

  /// Odoo 20 removed the `stock.return.picking` wizard. A return is made on
  /// the picking itself: `action_return` creates the return in draft, and
  /// `action_return_all` fills in every quantity still left to return.
  bool get returnsOnPicking => major >= 20;

  // ------------------------------------------------------------------- scrap

  /// Odoo 20 removed `stock.scrap`. A scrap is now a `stock.move` flagged
  /// `is_scrap`, finished with `action_scrap`.
  bool get scrapIsMove => major >= 20;

  // ------------------------------------------------------------- validation

  /// Odoo 20's `stock.picking.action_confirm` — which `button_validate` runs
  /// on a draft picking — answers with a Zero Demand wizard when any move has
  /// no demand, and that is every move a scan creates. `stock_barcode`'s own
  /// validation passes `skip_zero_demand_check` to avoid it, so the app does
  /// the same.
  bool get hasZeroDemandWizard => major >= 20;

  // ---------------------------------------------------------------- partners

  /// Odoo 19 removed `mobile` from `res.partner` / `res.users`, merging it into
  /// `phone`.
  bool get hasMobileField => major < 19;

  /// Field to read a contact number from.
  String get partnerPhoneField => hasMobileField ? 'mobile' : 'phone';

  /// Whether `phone` can be written on the user's own `res.users` record.
  ///
  /// `res.users.write` bypasses access rights (`self.sudo()`) only when every
  /// key of the write is in `SELF_WRITEABLE_FIELDS`. Odoo 19 added `phone` to
  /// that list — its own Preferences form edits `phone` on `res.users` — while
  /// 16/17/18 list only `signature, action_id, company_id, email, name,
  /// image_1920, lang, tz` and so must write the number on `res.partner`
  /// instead, which needs `base.group_partner_manager`. Odoo 20 replaced the
  /// list with a `user_writeable=True` flag on each field (`res_users.py`),
  /// set on `phone` as well.
  bool get userPhoneIsSelfWritable => major >= 19;

  /// Fields a user may write on their own `res.users` record on this release.
  ///
  /// Anything outside this set has to be written on `res.partner`. Up to 19
  /// `base.group_user` grants read only there — see
  /// [userPhoneIsSelfWritable]; Odoo 20 lets a user write their own partner
  /// record, so the routing is harmless there, just no longer needed.
  ///
  /// Odoo 20 dropped `action_id` from the self-writable fields.
  Set<String> get userSelfWritableFields => {
        'signature',
        if (major < 20) 'action_id',
        'company_id',
        'email',
        'name',
        'image_1920',
        'lang',
        'tz',
        if (userPhoneIsSelfWritable) 'phone',
      };

  // ----------------------------------------------------------- RPC methods

  /// `web_save` and `web_read` are web-client helpers added in Odoo 17. On 16
  /// the equivalent is `create`/`write` followed by `read`.
  bool get hasWebSave => major >= 17;

  /// Odoo 17 changed `onchange` from
  /// `onchange(values, field_name, field_onchange)` with a flat
  /// `{field: ''}` spec to `onchange(values, field_names, fields_spec)` with a
  /// nested `{field: {'fields': {...}}}` spec.
  bool get usesNestedOnchangeSpec => major >= 17;

  /// Converts a nested Odoo 17+ onchange spec into the flat form Odoo 16 wants.
  ///
  /// Odoo 16 expects `{'field_name': ''}` for every field it should evaluate;
  /// the nested sub-`fields` maps carry no meaning there.
  static Map<String, dynamic> flattenOnchangeSpec(Map<String, dynamic> spec) =>
      {for (final key in spec.keys) key: ''};

  /// True when the server is outside the range this app was built against.
  /// Calls still go through — the nearest supported behaviour is used — but the
  /// caller may want to warn.
  bool get isUntested =>
      major < OdooVersion.minSupported || major > OdooVersion.maxSupported;

  @override
  String toString() => 'OdooCompat(major: $major)';
}
