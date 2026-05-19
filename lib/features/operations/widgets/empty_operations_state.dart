import 'package:flutter/material.dart';

/// Empty-state placeholder shown on the operations list when no picking types
/// are configured for the current account.
class EmptyOperationsState extends StatelessWidget {
  const EmptyOperationsState({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(
          Icons.inventory_2_outlined,
          size: 80,
          color: theme.textTheme.bodySmall?.color?.withOpacity(0.3),
        ),
        const SizedBox(height: 24),
        Text(
          'No Operations Available',
          style: theme.textTheme.titleLarge?.copyWith(
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 8),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 48),
          child: Text(
            'No warehouse operations are configured for your account.',
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.textTheme.bodySmall?.color?.withOpacity(0.7),
            ),
            textAlign: TextAlign.center,
          ),
        ),
      ],
    );
  }
}
