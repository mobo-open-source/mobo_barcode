import 'dart:async';

import 'package:flutter/material.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:provider/provider.dart';

import '../../../core/odoo/odoo_compat.dart';
import '../../../core/services/haptics_service.dart';
import '../../../core/theme/app_surfaces.dart';
import '../../../shared/widgets/forms/app_input.dart';
import '../../../shared/widgets/forms/form_parts.dart';
import '../../../shared/widgets/forms/quantity_field.dart';
import '../../../shared/widgets/sheets/app_sheet.dart';
import '../../../shared/widgets/bottom_action_bar.dart';
import '../../../shared/widgets/snackbars/custom_snackbar.dart';
import '../../count/model/inventory_item_model.dart';
import '../../count/providers/count_provider.dart';
import '../../../core/exceptions/readable_error.dart';

/// The form behind the pencil on the "Producing" card — what Odoo's barcode
/// screen opens from the same place (`mrp_product_selector`): the quantity
/// produced, with the digipad's shortcuts (none, -1, +1, all), and the lot or
/// serial number being produced, which can be typed, scanned into the field, or
/// generated.
///
/// Saving writes the quantity and carries it over to the components, as Odoo's
/// own form does on confirm — see [CountProvider.updateProduction].
class ProducingEditSheet extends StatefulWidget {
  /// The manufacturing order (`mrp.production`) being edited.
  final int moId;

  /// The finished-product card: product, quantity produced of quantity ordered,
  /// tracking and the lot set so far.
  final InventoryItem item;

  /// The order's state. A finished order can be edited too; see
  /// [CountProvider.updateProduction].
  final String state;

  const ProducingEditSheet({
    super.key,
    required this.moId,
    required this.item,
    required this.state,
  });

  /// Opens the sheet over the current screen.
  static Future<void> show(
    BuildContext context, {
    required int moId,
    required InventoryItem item,
    required String state,
  }) {
    return AppSheet.show<void>(
      context,
      builder: (_) => ChangeNotifierProvider<CountProvider>.value(
        value: context.read<CountProvider>(),
        child: ProducingEditSheet(moId: moId, item: item, state: state),
      ),
    );
  }

  @override
  State<ProducingEditSheet> createState() => _ProducingEditSheetState();
}

class _ProducingEditSheetState extends State<ProducingEditSheet> {
  late double _quantity;
  late final TextEditingController _lot;

  bool _saving = false;
  bool _generating = false;

  /// Filled in once the release is known; until then the lot field is left
  /// editable and the server has the last word.
  OdooCompat? _compat;

  String? get _tracking => widget.item.tracking;
  bool get _tracked => _tracking == 'lot' || _tracking == 'serial';
  bool get _isDone => widget.state == 'done';
  double get _ordered => widget.item.theoreticalQuantity;

  /// 17 and 18 hold a serial-tracked order to one unit.
  double? get _maxQuantity {
    final compat = _compat;
    if (_tracking == 'serial' &&
        compat != null &&
        !compat.moSerialAllowsMoreThanOne) {
      return 1;
    }
    return null;
  }

  /// 19 and 20 no longer carry a changed lot to the finished lines of a done
  /// order, so the field is closed there rather than saved to no effect.
  bool get _lotEditable =>
      !(_isDone && (_compat != null && !_compat!.doneOrderLotFollowsWrite));

  @override
  void initState() {
    super.initState();
    _quantity = widget.item.quantity;
    _lot = TextEditingController(text: widget.item.lotName ?? '');
    OdooCompat.current().then((compat) {
      if (mounted) setState(() => _compat = compat);
    });
  }

  @override
  void dispose() {
    _lot.dispose();
    super.dispose();
  }

  double get _value => _quantity;

  Future<void> _generate() async {
    final provider = context.read<CountProvider>();
    setState(() => _generating = true);
    try {
      await provider.generateProducingLot(widget.moId);
      if (!mounted) return;
      final generated = provider.producingProd;
      setState(() {
        _lot.text = generated?.lotName ?? _lot.text;
        if (generated != null && _tracking == 'serial') {
          _quantity = generated.quantity;
        }
      });
    } catch (e) {
      if (mounted) {
        CustomSnackbar.showError(
          context,
          readableOdooError(
            e,
            generic: "Couldn't generate a lot number. Please try again.",
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _generating = false);
    }
  }

  Future<void> _save() async {
    final provider = context.read<CountProvider>();
    final lot = _lot.text.trim();
    final lotChanged =
        _tracked && lot.isNotEmpty && lot != (widget.item.lotName ?? '');

    setState(() => _saving = true);
    try {
      await provider.updateProduction(
        moid: widget.moId,
        quantity: _value,
        lotName: lotChanged ? lot : null,
      );
      if (!mounted) return;
      // The buzz goes alongside, never in front of the sheet closing.
      unawaited(HapticsService.success());
      Navigator.pop(context);
      CustomSnackbar.showSuccess(context, 'Produced quantity updated');
    } catch (e) {
      if (!mounted) return;
      unawaited(HapticsService.error());
      CustomSnackbar.showError(
        context,
        readableOdooError(
          e,
          generic: "Couldn't update the produced quantity. Please try again.",
        ),
      );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final surfaces = context.surfaces;
    final primary = theme.primaryColor;
    final unit = widget.item.uom;
    final max = _maxQuantity;

    Widget note(String text) => Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Text(
        text,
        style: TextStyle(fontSize: 12, color: surfaces.textSecondary),
      ),
    );

    // The same sheet as Add Product and Edit Count: the title and close at the top,
    // the fields under them, Discard and Save at the bottom — only as tall as its
    // fields.
    return AppSheet(
      keyPrefix: 'producing',
      title: _isDone ? 'Produced' : 'Producing',
      subtitle: widget.item.name,
      fixedHeight: false,
      // Saving, or generating the lot the form is about to show: the quantity
      // and the lot can't be changed under either.
      busy: _saving || _generating,
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          FormSection(
            label: 'Quantity${unit != null ? ' ($unit)' : ''}',
            required: true,
            child: QuantityField(
              keyPrefix: 'producing-qty',
              value: _quantity,
              unit: unit,
              max: max,
              onChanged: (v) => setState(() => _quantity = v),
            ),
          ),
          note('Ordered ${QuantityMath.format(_ordered)}'),
          if (max != null)
            note(
              'A serial-numbered product is produced one unit at a time on '
              'this Odoo version. Create a new order to produce more.',
            ),
          if (_tracked) ...[
            const SizedBox(height: 20),
            FormSection(
              label: _tracking == 'serial' ? 'Serial Number' : 'Lot',
              child: AppInputBox(
                icon: HugeIcons.strokeRoundedBarCode01,
                muted: !_lotEditable,
                trailing: (_lotEditable && !_isDone)
                    ? InkResponse(
                        key: const Key('producing-generate'),
                        radius: 20,
                        onTap: (_saving || _generating) ? null : _generate,
                        child: Padding(
                          padding: const EdgeInsets.all(2),
                          child: _generating
                              ? BottomActionBar.dotsWave(primary)
                              : Icon(
                                  Icons.auto_awesome_outlined,
                                  size: 20,
                                  color: primary,
                                ),
                        ),
                      )
                    : null,
                child: TextField(
                  key: const Key('producing-lot'),
                  controller: _lot,
                  enabled: _lotEditable && !_saving,
                  style: AppInput.textStyle(context, muted: !_lotEditable),
                  cursorColor: AppInput.iconColor(context),
                  decoration: AppInput.bare(
                    context,
                    hint: _tracking == 'serial'
                        ? 'Scan or type a serial number'
                        : 'Scan or type a lot',
                  ),
                ),
              ),
            ),
            if (!_lotEditable)
              note(
                "The lot of a finished order can't be changed on this Odoo "
                'version.',
              ),
          ],
          if (_isDone)
            note(
              'This order is done. Changing the quantity updates what it '
              'produced.',
            ),
        ],
      ),
      footer: (context, keyboardOpen) => SheetActions(
        keyPrefix: 'producing',
        confirmLabel: 'Save',
        busy: _saving,
        onDiscard: _generating ? null : () => Navigator.pop(context),
        onConfirm: (_saving || _generating) ? null : _save,
      ),
    );
  }
}
