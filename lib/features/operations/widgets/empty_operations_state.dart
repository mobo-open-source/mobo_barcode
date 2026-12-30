import 'package:flutter/material.dart';

import '../../../shared/widgets/empty_state.dart';

/// Empty-state placeholder shown on the operations list when no picking types
/// are configured for the current account.
class EmptyOperationsState extends StatelessWidget {
  const EmptyOperationsState({super.key});

  @override
  Widget build(BuildContext context) {
    return const EmptyState(
      lottieAsset: 'assets/lotties/empty ghost.json',
      icon: Icons.inventory_2_outlined,
      title: 'No Operations Available',
      subtitle: 'No warehouse operations are configured for your account.',
      padding: EdgeInsets.symmetric(horizontal: 48, vertical: 24),
    );
  }
}
