import 'package:flutter/material.dart';
import 'package:mobo_barcode/features/operations/pages/manufacturing_operation.dart';
import 'package:mobo_barcode/features/operations/services/operations_service.dart';
import 'package:provider/provider.dart';
import '../../../core/routing/app_routes.dart';
import '../../../shared/widgets/loaders/list_shimmer.dart';
import '../../company/providers/company_provider.dart';
import '../providers/operation_pickings_provider.dart';
import '../providers/operations_provider.dart';
import '../widgets/operation_card.dart';
import '../widgets/empty_operations_state.dart';
import 'operation_pickings_page.dart';

/// Displays the list of warehouse operation types (receipts, deliveries,
/// manufacturing, etc.) and navigates to the appropriate detail page on tap.
class OperationsPage extends StatefulWidget {
  const OperationsPage({super.key});

  @override
  State<OperationsPage> createState() => _OperationsPageState();
}

class _OperationsPageState extends State<OperationsPage> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final companyId = context.read<CompanyProvider>().selectedCompanyId;
      await context.read<OperationsProvider>().loadPickingTypes(
        companyId: companyId,
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<OperationsProvider>();
    final companyId = context.watch<CompanyProvider>().selectedCompanyId;
    final theme = Theme.of(context);

    if (state.isLoading) {
      return ListShimmer.buildListShimmer(
        context,
        itemCount: 6,
        type: ShimmerType.product,
      );
    }

    if (state.error != null) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.error_outline, size: 64, color: Colors.red),
            const SizedBox(height: 16),
            Text(
              'Error loading operations',
              style: theme.textTheme.titleMedium,
            ),
            const SizedBox(height: 8),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 32),
              child: Text(
                state.error!,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.textTheme.bodySmall?.color,
                ),
                textAlign: TextAlign.center,
              ),
            ),
            const SizedBox(height: 24),
            ElevatedButton.icon(
              onPressed: () {
                context.read<OperationsProvider>().refresh(
                  companyId: companyId,
                );
              },
              icon: const Icon(Icons.refresh),
              label: const Text('Retry'),
            ),
          ],
        ),
      );
    }

    if (state.pickingTypes.isEmpty) {
      return const Center(child: EmptyOperationsState());
    }

    return RefreshIndicator(
      onRefresh: () async {
        await context.read<OperationsProvider>().refresh(companyId: companyId);
      },
      child: ListView.separated(
        padding: const EdgeInsets.all(16),
        itemCount: state.pickingTypes.length,
        separatorBuilder: (context, index) => const SizedBox(height: 4),
        itemBuilder: (context, index) {
          final pickingType = state.pickingTypes[index];
          return OperationCard(
            pickingType: pickingType,
            onTap: () {
              if (pickingType.code == 'mrp_operation') {
                Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (context) => ChangeNotifierProvider(
                      create: (_) => OperationPickingsProvider(
                        pickingTypeId: pickingType.id,
                        service: OperationsService(),
                      ),
                      child: ManufacturingOperation(pickingType: pickingType),
                    ),
                  ),
                );
              } else {
                Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (context) => ChangeNotifierProvider(
                      create: (_) => OperationPickingsProvider(
                        pickingTypeId: pickingType.id,
                        service: OperationsService(),
                      ),
                      child: OperationPickingsPage(pickingType: pickingType),
                    ),
                  ),
                );
              }
            },
          );
        },
      ),
    );
  }
}
