import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'app_input.dart';

/// The arithmetic of the Scrap form's quantity, as Odoo's own does it
/// (`stock_barcode`'s digipad widget and the `scrap_qty` field).
abstract final class QuantityMath {
  /// Decimals the quantity keeps — the `Product Unit` precision the digipad rounds
  /// to (`field.digits[1]`).
  static const precision = 2;

  /// [value] kept to [precision] decimals.
  static double round(double value) =>
      double.parse(value.toStringAsFixed(precision));

  /// [value] moved by [delta] and never below zero — what -1 and +1 do
  /// (`Math.max(quantity + interval, 0)`).
  static double step(double value, double delta) =>
      round(math.max(value + delta, 0));

  /// Whole numbers without a trailing `.0`; a decimal quantity keeps its digits.
  static String format(double value) {
    final rounded = round(value);
    return rounded == rounded.roundToDouble()
        ? '${rounded.toInt()}'
        : '$rounded';
  }

  /// What was typed, as a quantity: null when it is empty or not a number. A
  /// comma is taken as the decimal point.
  static double? parse(String text) {
    final cleaned = text.trim().replaceAll(',', '.');
    if (cleaned.isEmpty) return null;
    return double.tryParse(cleaned);
  }
}

/// The Quantity field of the app's forms: a number box in the app's text-field
/// look — the number at the start of it, the unit of measure at its end.
///
/// The number is typed (decimals allowed, never negative). A serial-numbered
/// product is one at a time: the number is [locked].
class QuantityField extends StatefulWidget {
  /// The quantity.
  final double value;

  /// Called with each new quantity.
  final ValueChanged<double> onChanged;

  /// The unit of measure to show beside the number, or null for none (Odoo shows
  /// it only with the Units of Measure group).
  final String? unit;

  /// Whether the number is fixed — a serial number is one unit — rather than typed.
  final bool locked;

  /// What the keys of the field's parts start with: `<prefix>` for the number and
  /// `<prefix>-unit` for the unit.
  final String keyPrefix;

  /// The most the quantity can be, or null for no limit: what is typed stops there.
  final double? max;

  const QuantityField({
    super.key,
    required this.value,
    required this.onChanged,
    this.unit,
    this.locked = false,
    this.keyPrefix = 'qty',
    this.max,
  });

  @override
  State<QuantityField> createState() => _QuantityFieldState();
}

class _QuantityFieldState extends State<QuantityField> {
  late final TextEditingController _controller;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(
      text: QuantityMath.format(widget.value),
    );
  }

  @override
  void didUpdateWidget(QuantityField old) {
    super.didUpdateWidget(old);
    // A change from outside (a scan, a new product) shows in the field — but what
    // is being typed is left alone: an empty field is a zero, and rewriting it as
    // "0" under the operator's thumb is not help.
    final typed = QuantityMath.parse(_controller.text) ?? 0;
    if (typed != widget.value) {
      _controller.text = QuantityMath.format(widget.value);
      _controller.selection = TextSelection.collapsed(
        offset: _controller.text.length,
      );
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _typed(String text) {
    final parsed = QuantityMath.parse(text);
    final max = widget.max;
    final value = math.max(parsed ?? 0, 0).toDouble();
    widget.onChanged(max != null && value > max ? max : value);
  }

  @override
  Widget build(BuildContext context) {
    // The profile screen's box, with the unit at its end.
    return AppInputBox(
      muted: widget.locked,
      trailing: widget.unit != null && widget.unit!.isNotEmpty
          ? Text(
              widget.unit!,
              key: Key('${widget.keyPrefix}-unit'),
              style: AppInput.textStyle(context, muted: true),
            )
          : null,
      child: TextField(
        key: Key(widget.keyPrefix),
        controller: _controller,
        readOnly: widget.locked,
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        inputFormatters: [
          FilteringTextInputFormatter.allow(RegExp(r'^\d*[.,]?\d{0,2}')),
        ],
        onChanged: _typed,
        onTap: () => _controller.selection = TextSelection(
          baseOffset: 0,
          extentOffset: _controller.text.length,
        ),
        style: AppInput.textStyle(context, muted: widget.locked),
        cursorColor: AppInput.iconColor(context),
        decoration: AppInput.bare(context, hint: '0'),
      ),
    );
  }
}
