import 'package:flutter/material.dart';
import 'package:loading_animation_widget/loading_animation_widget.dart';

/// A full-screen overlay that blocks the UI and shows the progress of a
/// barcode batch-processing operation.
class BarcodeProcessingOverlay extends StatelessWidget {
  /// The number of barcodes processed so far in the current batch.
  final int barcodesProcessed;

  /// The total number of barcodes to process in the current batch.
  final int barcodesToProcess;

  /// Optional override for the progress label; defaults to [Processing barcode].
  final String? customMessage;

  const BarcodeProcessingOverlay({
    super.key,
    required this.barcodesProcessed,
    required this.barcodesToProcess,
    this.customMessage,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final message =
        customMessage ??
        'Processing barcode';

    return Container(
      color: Colors.black.withOpacity(0.5),
      child: Center(
        child: Card(
          elevation: 8,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
          ),
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                LoadingAnimationWidget.staggeredDotsWave(
                  color: theme.colorScheme.primary,
                  size: 48,
                ),
                const SizedBox(height: 16),
                Text(
                  message,
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                  textAlign: TextAlign.center,
                ),
                if (barcodesToProcess > 0) ...[
                  const SizedBox(height: 12),
                  LinearProgressIndicator(
                    value: barcodesProcessed / barcodesToProcess,
                    backgroundColor: theme.colorScheme.surfaceContainerHighest,
                    valueColor: AlwaysStoppedAnimation<Color>(
                      theme.colorScheme.primary,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
