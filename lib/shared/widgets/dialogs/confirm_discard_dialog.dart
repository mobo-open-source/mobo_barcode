import 'package:flutter/material.dart';
import 'package:hugeicons/hugeicons.dart';
import 'common_dialog.dart';

/// A confirmation dialog that asks the user whether to discard unsaved changes and leave the current screen.
class ConfirmDiscardDialog extends StatelessWidget {
  final String title;
  final String message;
  final String cancelLabel;
  final String discardLabel;

  const ConfirmDiscardDialog({
    super.key,
    required this.title,
    required this.message,
    this.cancelLabel = 'Stay',
    this.discardLabel = 'Leave',
  });

  @override
  Widget build(BuildContext context) {
    return CommonDialog(
      title: title,
      message: message,
      icon: HugeIcons.strokeRoundedAlert01 as dynamic,
      primaryLabel: discardLabel,
      onPrimary: () => Navigator.of(context).pop(true),
      secondaryLabel: cancelLabel,
      onSecondary: () => Navigator.of(context).pop(false),
      destructivePrimary: true,
      topIconCentered: true,
    );
  }

  static Future<bool?> show(BuildContext context, {
    String title = 'Discard Changes?',
    String message = 'You have unsaved changes that will be lost. Are you sure you want to discard them?',
    String cancelLabel = 'Stay',
    String discardLabel = 'Leave',
  }) {
    return showDialog<bool>(
      context: context,
      builder: (ctx) => ConfirmDiscardDialog(
        title: title,
        message: message,
        cancelLabel: cancelLabel,
        discardLabel: discardLabel,
      ),
    );
  }
}
