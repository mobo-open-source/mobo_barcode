import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:hugeicons/hugeicons.dart';

import '../../../../core/theme/app_surfaces.dart';
import '../../../../shared/widgets/dialogs/common_dialog.dart';
import '../../../../shared/widgets/forms/app_input.dart';
import '../../../../shared/widgets/forms/form_parts.dart';
import '../../services/count_inventory_service.dart';

/// What the operator asked for: [count] serial numbers, counted up from [first].
class AssignSerialsRequest {
  const AssignSerialsRequest({required this.first, required this.count});

  final String first;
  final int count;
}

/// Asks for the first serial number and how many to assign — the two things Odoo's
/// **Assign Serial Numbers** asks for. Completes with the answer, or null when it
/// was cancelled.
class AssignSerialsDialog extends StatefulWidget {
  const AssignSerialsDialog({
    super.key,
    required this.first,
    required this.count,
  });

  /// What the first field starts with: the serial number already typed on the line.
  final String first;

  /// What the count starts as: how many the line's move still needs.
  final int count;

  static Future<AssignSerialsRequest?> show(
    BuildContext context, {
    required String first,
    required int count,
  }) {
    return showDialog<AssignSerialsRequest>(
      context: context,
      builder: (_) => AssignSerialsDialog(first: first, count: count),
    );
  }

  @override
  State<AssignSerialsDialog> createState() => _AssignSerialsDialogState();
}

class _AssignSerialsDialogState extends State<AssignSerialsDialog> {
  late final _first = TextEditingController(text: widget.first);
  late final _count = TextEditingController(text: '${widget.count}');
  String? _problem;

  @override
  void dispose() {
    _first.dispose();
    _count.dispose();
    super.dispose();
  }

  void _assign() {
    final first = _first.text.trim();
    final count = int.tryParse(_count.text.trim()) ?? 0;
    final most = CountInventoryService.maxSerialNumbersAtOnce;
    final String? problem = first.isEmpty
        ? 'Enter the first serial number.'
        : count < 1
        ? 'Enter how many serial numbers to assign.'
        : count > most
        ? 'At most $most serial numbers can be assigned at once.'
        : null;
    if (problem != null) {
      setState(() => _problem = problem);
      return;
    }
    Navigator.pop(context, AssignSerialsRequest(first: first, count: count));
  }

  @override
  Widget build(BuildContext context) {
    final surfaces = context.surfaces;
    return CommonDialog(
      key: const Key('serials-dialog'),
      title: 'Assign serial numbers',
      icon: HugeIcons.strokeRoundedBarCode01,
      primaryLabel: 'Assign',
      onPrimary: _assign,
      secondaryLabel: 'Cancel',
      onSecondary: () => Navigator.pop(context),
      body: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          FormSection(
            label: 'First serial number',
            required: true,
            child: AppInputBox(
              icon: HugeIcons.strokeRoundedBarCode01,
              child: TextField(
                key: const Key('serials-first'),
                controller: _first,
                autofocus: true,
                textInputAction: TextInputAction.next,
                onChanged: (_) => setState(() => _problem = null),
                style: AppInput.textStyle(context),
                cursorColor: AppInput.iconColor(context),
                decoration: AppInput.bare(context, hint: 'For example SN0001'),
              ),
            ),
          ),
          const SizedBox(height: 14),
          FormSection(
            label: 'Number of serial numbers',
            required: true,
            child: AppInputBox(
              child: TextField(
                key: const Key('serials-count'),
                controller: _count,
                keyboardType: TextInputType.number,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                textInputAction: TextInputAction.done,
                onChanged: (_) => setState(() => _problem = null),
                onSubmitted: (_) => _assign(),
                style: AppInput.textStyle(context),
                cursorColor: AppInput.iconColor(context),
                decoration: AppInput.bare(context, hint: 'How many'),
              ),
            ),
          ),
          const SizedBox(height: 10),
          Text(
            // Odoo's counting: the last number in the name goes up and keeps its
            // zeros; a name with no number gets one, from 0.
            'The last number counts up and keeps its zeros: SN009 gives SN009, '
            'SN010, SN011. A name with no number gets one: mm gives mm0, mm1.',
            key: const Key('serials-hint'),
            style: TextStyle(
              fontSize: 12,
              height: 1.35,
              color: surfaces.textTertiary,
            ),
          ),
          if (_problem != null) ...[
            const SizedBox(height: 8),
            Text(
              _problem!,
              key: const Key('serials-error'),
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                color: surfaces.danger,
              ),
            ),
          ],
        ],
      ),
    );
  }
}
