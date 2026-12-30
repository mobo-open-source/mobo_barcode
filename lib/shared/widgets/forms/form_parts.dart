import 'package:flutter/material.dart';
import 'package:hugeicons/hugeicons.dart';

import '../../../core/theme/app_surfaces.dart';
import 'app_input.dart';

/// How a form's fields look: one box for every one of them — the profile screen's
/// 12-radius filled input, with no outline until it is typed in — in its filled
/// and muted (read-only) states. See [AppInput].
abstract final class FieldBoxStyle {
  /// The decoration of a field's box. A [muted] field is one the operator cannot
  /// change; a [focused] one has the brand colour's outline.
  static BoxDecoration box(
    BuildContext context, {
    bool muted = false,
    bool focused = false,
  }) {
    return BoxDecoration(
      color: AppInput.fill(context, muted: muted),
      borderRadius: BorderRadius.circular(AppInput.radius),
      border: Border.all(color: AppInput.outline(context, focused: focused)),
    );
  }
}

/// A field's label, with the red mark of a required one.
class FormLabel extends StatelessWidget {
  final String text;
  final bool required;

  const FormLabel(this.text, {super.key, this.required = false});

  @override
  Widget build(BuildContext context) {
    final surfaces = context.surfaces;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Text.rich(
        TextSpan(
          text: text,
          style: TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.w400,
            color: surfaces.textSecondary,
          ),
          children: [
            if (required)
              TextSpan(
                text: ' *',
                style: TextStyle(color: surfaces.danger),
              ),
          ],
        ),
      ),
    );
  }
}

/// A label over its field — the unit the line and scrap forms are built of.
class FormSection extends StatelessWidget {
  final String label;
  final bool required;
  final Widget child;

  const FormSection({
    super.key,
    required this.label,
    required this.child,
    this.required = false,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        FormLabel(label, required: required),
        child,
      ],
    );
  }
}

/// A field the operator can see but not change: a read-only value in a box, with
/// a lock.
class ReadOnlyField extends StatelessWidget {
  final List<List<dynamic>> icon;
  final String text;
  final String hint;

  const ReadOnlyField({
    super.key,
    required this.icon,
    required this.text,
    required this.hint,
  });

  @override
  Widget build(BuildContext context) {
    final surfaces = context.surfaces;
    final empty = text.isEmpty;
    return AppInputBox(
      muted: true,
      icon: icon,
      trailing: HugeIcon(
        icon: HugeIcons.strokeRoundedLockKey,
        size: 16,
        color: surfaces.textTertiary,
      ),
      child: Text(
        empty ? hint : text,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: empty
            ? AppInput.hintStyle(context).copyWith(fontStyle: FontStyle.normal)
            : AppInput.textStyle(context, muted: true),
      ),
    );
  }
}
