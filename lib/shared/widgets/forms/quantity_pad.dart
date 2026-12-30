import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/services/haptics_service.dart';
import '../../../core/theme/app_surfaces.dart';
import 'quantity_field.dart';

/// The quantity of the line form: a filled pill of − / number / +, the number
/// typed in place, and quick values beside it — Clear, 10, 50, 100 — that set
/// the quantity outright.
///
/// A [locked] quantity — a serial number is one unit — shows its number with the
/// buttons and quick values off.
class QuantityPad extends StatefulWidget {
  final double value;
  final ValueChanged<double> onChanged;
  final bool locked;

  /// What the keys of the parts start with: `<prefix>` for the number,
  /// `<prefix>-minus`, `<prefix>-plus` and `<prefix>-preset-<n>`.
  final String keyPrefix;

  static const presets = <double>[10, 50, 100];

  const QuantityPad({
    super.key,
    required this.value,
    required this.onChanged,
    this.locked = false,
    this.keyPrefix = 'qty',
  });

  @override
  State<QuantityPad> createState() => _QuantityPadState();
}

class _QuantityPadState extends State<QuantityPad> {
  late final TextEditingController _controller = TextEditingController(
    text: QuantityMath.format(widget.value),
  );

  @override
  void didUpdateWidget(QuantityPad old) {
    super.didUpdateWidget(old);
    // A change from outside shows; what is being typed is left alone.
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

  void _set(double value) {
    HapticsService.selection();
    widget.onChanged(QuantityMath.round(value < 0 ? 0 : value));
  }

  void _typed(String text) {
    final parsed = QuantityMath.parse(text) ?? 0;
    widget.onChanged(parsed < 0 ? 0 : parsed);
  }

  @override
  Widget build(BuildContext context) {
    final surfaces = context.surfaces;
    final primary = Theme.of(context).primaryColor;
    final active = !widget.locked;

    Widget stepButton(IconData icon, String key, VoidCallback? onTap) =>
        InkResponse(
          key: Key('${widget.keyPrefix}-$key'),
          onTap: onTap,
          radius: 20,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 9),
            child: Icon(
              icon,
              size: 18,
              color: Colors.white.withValues(alpha: onTap == null ? 0.5 : 1),
            ),
          ),
        );

    final pill = Container(
      decoration: BoxDecoration(
        color: active ? primary : primary.withValues(alpha: 0.5),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          stepButton(
            Icons.remove,
            'minus',
            active && widget.value > 0 ? () => _set(widget.value - 1) : null,
          ),
          IntrinsicWidth(
            child: ConstrainedBox(
              constraints: const BoxConstraints(minWidth: 20, maxWidth: 64),
              child: TextField(
                key: Key(widget.keyPrefix),
                controller: _controller,
                readOnly: !active,
                textAlign: TextAlign.center,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                inputFormatters: [
                  FilteringTextInputFormatter.allow(
                    RegExp(r'^\d*[.,]?\d{0,2}'),
                  ),
                ],
                onChanged: _typed,
                onTap: () => _controller.selection = TextSelection(
                  baseOffset: 0,
                  extentOffset: _controller.text.length,
                ),
                cursorColor: Colors.white,
                style: const TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.bold,
                  fontSize: 16,
                ),
                decoration: const InputDecoration(
                  isDense: true,
                  filled: false,
                  border: InputBorder.none,
                  enabledBorder: InputBorder.none,
                  focusedBorder: InputBorder.none,
                  disabledBorder: InputBorder.none,
                  contentPadding: EdgeInsets.symmetric(vertical: 8),
                  hintText: '0',
                  hintStyle: TextStyle(color: Colors.white70),
                ),
              ),
            ),
          ),
          stepButton(
            Icons.add,
            'plus',
            active ? () => _set(widget.value + 1) : null,
          ),
        ],
      ),
    );

    Widget preset(String label, String key, double value) => InkWell(
      key: Key('${widget.keyPrefix}-preset-$key'),
      onTap: () => _set(value),
      borderRadius: BorderRadius.circular(8),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        decoration: BoxDecoration(
          color: surfaces.cardMuted,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w500,
            color: surfaces.textSecondary,
          ),
        ),
      ),
    );

    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: surfaces.card,
        border: Border.all(color: surfaces.border),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          pill,
          const SizedBox(width: 10),
          if (active)
            Expanded(
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    preset('Clear', 'clear', 0),
                    for (final v in QuantityPad.presets) ...[
                      const SizedBox(width: 6),
                      preset(QuantityMath.format(v), QuantityMath.format(v), v),
                    ],
                  ],
                ),
              ),
            )
          else
            Expanded(
              child: Text(
                'One per serial number',
                key: Key('${widget.keyPrefix}-locked'),
                style: TextStyle(fontSize: 12, color: surfaces.textTertiary),
              ),
            ),
        ],
      ),
    );
  }
}
