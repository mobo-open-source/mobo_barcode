import 'package:flutter/material.dart';
import 'package:mobo_barcode/features/operations/pages/manufacturing_operation.dart';
import 'package:mobo_barcode/features/operations/services/operations_service.dart';
import 'package:provider/provider.dart';
import '../../../shared/widgets/errors/universal_error_widget.dart';
import '../../../shared/widgets/loaders/app_refresh_indicator.dart';
import '../../../shared/widgets/loaders/smooth_switcher.dart';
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

class _OperationsPageState extends State<OperationsPage>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final companyId = context.read<CompanyProvider>().selectedCompanyId;
      // The list may already be there from an earlier visit (the tab is built
      // afresh each time): it stays on screen while the counts are brought up to
      // date. Only a first visit, with nothing to show yet, is a loading state.
      await context.read<OperationsProvider>().refresh(companyId: companyId);
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  /// The counts are what the operator left them as; work done in another app or in
  /// Odoo itself moves them. Coming back to the app brings them up to date.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && mounted) _refresh();
  }

  /// Brings the cards — and the counts on them — up to date behind the rows on
  /// screen. Answers whether it could.
  Future<bool> _refresh() {
    final companyId = context.read<CompanyProvider>().selectedCompanyId;
    return context.read<OperationsProvider>().refresh(companyId: companyId);
  }

  /// Opens an operation's list. Whatever is done in there — a transfer validated,
  /// an order produced — changes the count on its card, so the counts are brought
  /// up to date as the operator comes back, with the cards staying where they are.
  Future<void> _open(Widget page) async {
    await Navigator.push(context, MaterialPageRoute(builder: (_) => page));
    if (mounted) _refresh();
  }

  /// Loading, or yet to start: until a first answer is in there is nothing to say
  /// about the list, so the first frame is not the empty state.
  bool _isLoading(OperationsProvider state) =>
      state.isLoading || !state.hasLoadedOnce;

  @override
  Widget build(BuildContext context) {
    final state = context.watch<OperationsProvider>();
    final companyId = context.watch<CompanyProvider>().selectedCompanyId;

    // Fades between the loading shimmer, the error, the empty state and the list
    // rather than snapping from one to the next.
    return SmoothSwitcher(
      stage: _isLoading(state)
          ? 'loading'
          : (state.error != null
                ? 'error'
                : (state.pickingTypes.isEmpty ? 'empty' : 'content')),
      child: _stage(context, state, companyId),
    );
  }

  Widget _stage(
    BuildContext context,
    OperationsProvider state,
    int? companyId,
  ) {
    if (_isLoading(state)) {
      return ListShimmer.buildOperationCardsShimmer(context);
    }

    if (state.error != null) {
      return UniversalErrorWidget(
        error: state.error!,
        onRetry: _refresh,
      );
    }

    if (state.pickingTypes.isEmpty) {
      return const Center(child: EmptyOperationsState());
    }

    return AppRefreshIndicator(
      onRefresh: _refresh,
      child: ListView.separated(
        // Pullable even when the cards do not fill the screen.
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.all(16),
        itemCount: state.pickingTypes.length,
        separatorBuilder: (context, index) => const SizedBox(height: 4),
        itemBuilder: (context, index) {
          final pickingType = state.pickingTypes[index];
          return OperationCard(
            pickingType: pickingType,
            onTap: () => _open(
              ChangeNotifierProvider(
                create: (_) => OperationPickingsProvider(
                  pickingTypeId: pickingType.id,
                  service: OperationsService(),
                ),
                child: pickingType.code == 'mrp_operation'
                    ? ManufacturingOperation(pickingType: pickingType)
                    : OperationPickingsPage(pickingType: pickingType),
              ),
            ),
          );
        },
      ),
    );
  }
}
