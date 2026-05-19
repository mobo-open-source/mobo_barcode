import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:mobo_barcode/app/home_scaffold.dart';
import 'package:mobo_barcode/shared/helper/helper_method.dart';
import 'package:provider/provider.dart';
import '../../../core/const/app_colors.dart' as theme;
import '../../../core/services/haptics_service.dart';
import '../../../core/services/audio_feedback_service.dart';
import '../../../shared/widgets/flash_overlay.dart';
import '../../../shared/widgets/snackbars/custom_snackbar.dart';
import '../../../shared/widgets/loaders/list_shimmer.dart';
import '../../company/providers/company_provider.dart';
import '../providers/count_provider.dart';
import '../services/count_inventory_service.dart';
import '../widgets/empty_inventory_state.dart';
import '../widgets/count_inventory_list_widget.dart';
import '../widgets/barcode_processing_overlay.dart';
import '../widgets/qr_painter.dart';
import '../widgets/rfid_count_display.dart';

/// The main inventory page, operating in either inventory-count mode (no
/// [pickingId]) or picking mode (with a [pickingId]).
///
/// Supports live barcode scanning via the device camera, quantity updates,
/// and picking validation with optional backorder creation.
class CountInventoryPage extends StatefulWidget {
  /// The stock.picking ID to load in picking mode; null for inventory-count mode.
  final int? pickingId;

  /// Display name of the picking shown in the app bar title.
  final String? pickingName;

  const CountInventoryPage({super.key, this.pickingId, this.pickingName});

  @override
  State<CountInventoryPage> createState() => _CountInventoryPageState();
}

class _CountInventoryPageState extends State<CountInventoryPage>
    with WidgetsBindingObserver, SingleTickerProviderStateMixin {
  bool _bootstrapping = true;
  MobileScannerController? _scannerController;
  bool _cameraEnabled = false;
  bool _shouldFlash = false;
  final AudioFeedbackService _audioService = AudioFeedbackService();

  @override
  void initState() {
    super.initState();
    _initializeAudio();

    WidgetsBinding.instance.addObserver(this);
    _animationController = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 2),
    )..repeat(reverse: true);

    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final companyProvider = context.read<CompanyProvider>();
      final companyId = companyProvider.selectedCompanyId ?? 1;
      final countProvider = context.read<CountProvider>();

      if (widget.pickingId != null) {
        await countProvider.fetchPickingItems(pickingId: widget.pickingId!);
      } else {
        await countProvider.fetchItems(companyId: companyId);
      }

      if (mounted) setState(() => _bootstrapping = false);
    });
  }

  Future<void> _initializeAudio() async {
    await _audioService.initialize();
  }

  @override
  void dispose() {
    _scannerController?.dispose();
    WidgetsBinding.instance.removeObserver(this);
    _animationController.dispose();
    super.dispose();
  }

  void _toggleCamera() {
    setState(() {
      _cameraEnabled = !_cameraEnabled;
      if (_cameraEnabled) {
        _scannerController = MobileScannerController(
          detectionSpeed: DetectionSpeed.normal,
          detectionTimeoutMs: 2000,
        );
      } else {
        _scannerController?.dispose();
        _scannerController = null;
      }
    });
  }

  Future<void> _onBarcodeDetected(BarcodeCapture capture) async {
    final barcodes = capture.barcodes;
    if (barcodes.isEmpty) return;
    final barcode = barcodes.first.rawValue;
    if (barcode == null || barcode.isEmpty) return;

    await _processScan(barcode);
  }

  Future<void> _processScan(String barcode) async {
    final companyId = context.read<CompanyProvider>().selectedCompanyId ?? 1;
    final provider = context.read<CountProvider>();
    await HapticsService.vibrateScan();
    final result = await provider.scanBarcode(
      pickingId: widget.pickingId ?? 0,
      barcode: barcode,
      companyId: companyId,
    );

    if (!mounted) return;
    if (result['success'] == true) {
      await _audioService.playSuccess();
      setState(() => _shouldFlash = true);
      Future.delayed(const Duration(milliseconds: 100), () {
        if (mounted) setState(() => _shouldFlash = false);
      });
      await HapticsService.success();

      if (result['message'] == "validation") {
        _toggleCamera();
        _handleValidation();
        return;
      }
      if (result['reason'] == "main_menu") {
        _toggleCamera();
        Navigator.pushAndRemoveUntil(
          context,
          MaterialPageRoute(builder: (context) => HomeScaffold()),
          (Route<dynamic> route) => false,
        );
        return;
      }
      if (result['reason'] == "Cancel") {
        Navigator.pop(context);
        CustomSnackbar.showSuccess(context, result['message']);
        return;
      }
      CustomSnackbar.showSuccess(context, result['message']);
      await provider.fetchPickingItems(pickingId: widget.pickingId!);
    } else {
      await _audioService.playError();
      await HapticsService.error();
      CustomSnackbar.showError(context, result['message']);
    }
  }

  void _showBarcodeScanner() {
    final tempController = MobileScannerController();
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (context) => Container(
        height: MediaQuery.of(context).size.height * 0.7,
        decoration: BoxDecoration(
          color: Theme.of(context).scaffoldBackgroundColor,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
        ),
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.all(16),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    'Scan Barcode',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                  IconButton(
                    icon: const Icon(Icons.close),
                    onPressed: () => Navigator.pop(context),
                  ),
                ],
              ),
            ),
            Expanded(
              child: MobileScanner(
                controller: tempController,
                onDetect: (capture) async {
                  final barcodes = capture.barcodes;
                  if (barcodes.isEmpty) return;
                  final barcode = barcodes.first.rawValue;
                  if (barcode == null) return;
                  Navigator.pop(context);
                  await _processScan(barcode);
                },
              ),
            ),
          ],
        ),
      ),
    ).whenComplete(() {
      tempController.dispose();
    });
  }

  Future<void> _handleValidation() async {
    final provider = context.read<CountProvider>();
    final companyId = context.read<CompanyProvider>().selectedCompanyId ?? 1;

    if (!provider.allItemsFulfilled) {
      final shouldCreateBackorder = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          backgroundColor: Colors.white,
          title: const Text('Unfulfilled Items'),
          content: Text(
            'You have ${provider.unfulfilledItemsCount} unfulfilled item(s).\n\n'
            'Do you want to create a backorder for the remaining quantities?',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Create Backorder'),
            ),
            ElevatedButton(
              onPressed: () => Navigator.pop(context, null),
              style: ElevatedButton.styleFrom(
                backgroundColor: theme.primaryColor,
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 10),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
              child: const Padding(
                padding: EdgeInsets.all(8.0),
                child: Text('Validate Anyway'),
              ),
            ),
          ],
        ),
      );

      if (shouldCreateBackorder == false) return;

      if (shouldCreateBackorder == true || shouldCreateBackorder == null) {
        try {
          await provider.validatePicking(
            pickingId: widget.pickingId!,
            companyId: companyId,
            skipBackorder: shouldCreateBackorder != true,
          );

          if (mounted) {
            await HapticsService.success();
            CustomSnackbar.showSuccess(
              context,
              shouldCreateBackorder == true
                  ? 'Picking validated. Backorder created for remaining items.'
                  : 'Picking validated successfully',
            );
            await Future.delayed(const Duration(milliseconds: 300));
            if (mounted) {
              Navigator.pop(context, true);
            }
          }
        } catch (e) {
          if (mounted) {
            await HapticsService.error();
            await _audioService.playError();
            CustomSnackbar.showError(context, 'Failed to validate picking: $e');
          }
        }
      }
    } else {
      try {
        await provider.validatePicking(
          pickingId: widget.pickingId!,
          companyId: companyId,
        );

        if (mounted) {
          await HapticsService.success();
          CustomSnackbar.showSuccess(context, 'Picking validated successfully');
          await Future.delayed(const Duration(milliseconds: 300));
          if (mounted) {
            Navigator.pop(context, true);
          }
        }
      } catch (e) {
        if (mounted) {
          await HapticsService.error();
          await _audioService.playError();
          CustomSnackbar.showError(
            context,
            'Failed to validate picking: ${cleanedError(e.toString())}',
          );
        }
      }
    }
  }

  late AnimationController _animationController;

  /// Builds the camera scanner widget with a [QrPainter] overlay.
  Widget _buildScannerWidget(double scannerHeight) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final double containerWidth = constraints.maxWidth;
        final double scanAreaWidth = containerWidth * 0.80;
        final double scanAreaHeight = scannerHeight * 0.70;
        final double left = (containerWidth - scanAreaWidth) / 2;
        final double top = (scannerHeight - scanAreaHeight) / 2;
        final Rect scanRect = Rect.fromLTWH(
          left,
          top,
          scanAreaWidth,
          scanAreaHeight,
        );

        return Container(
          height: scannerHeight,
          width: double.infinity,
          clipBehavior: Clip.hardEdge,
          decoration: BoxDecoration(
            color: Colors.black,
            borderRadius: BorderRadius.circular(12),
          ),
          margin: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          child: Stack(
            children: [
              Positioned.fill(
                child: MobileScanner(
                  controller: _scannerController!,
                  onDetect: _onBarcodeDetected,
                  fit: BoxFit.cover,
                ),
              ),
              Positioned.fill(
                child: AnimatedBuilder(
                  animation: _animationController,
                  builder: (context, child) {
                    return CustomPaint(
                      size: Size.infinite,
                      painter: QrPainter(
                        scanLinePosition: _animationController.value,
                        scanRect: scanRect,
                      ),
                    );
                  },
                ),
              ),
              const Positioned(
                top: 8,
                left: 0,
                right: 0,
                child: Center(
                  child: Text(
                    'Scan QR Code',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 16,
                      fontWeight: FontWeight.bold,
                      letterSpacing: 0.5,
                      shadows: [
                        Shadow(
                          blurRadius: 4,
                          color: Colors.black54,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<CountProvider>();
    final isEmpty = provider.items.isEmpty;
    final size = MediaQuery.of(context).size;
    final double scannerHeight = (size.height * 0.28).clamp(180.0, 320.0);
    if (provider.error != null && provider.error!.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          CustomSnackbar.showError(
            context,
            'Failed to load inventory: ${cleanedError(provider.error.toString())}',
          );
        }
      });
    }

    return FlashOverlay(
      shouldFlash: _shouldFlash,
      child: Scaffold(
        appBar: widget.pickingId == null
            ? null
            : AppBar(
                title: Text(widget.pickingName ?? 'Count Inventory'),
                leading: IconButton(
                  icon: const Icon(Icons.arrow_back_ios, size: 20),
                  onPressed: () => Navigator.pop(context),
                ),
                actions: [
                  if (provider.currentPickingState != "done" &&
                      provider.currentPickingState != "cancel")
                    IconButton(
                      icon: Icon(
                        _cameraEnabled ? Icons.videocam : Icons.videocam_off,
                        color: _cameraEnabled ? Colors.green : null,
                      ),
                      tooltip: 'Toggle Camera Scanner',
                      onPressed: _toggleCamera,
                    ),
                  if (!isEmpty &&
                      provider.currentPickingState != "done" &&
                      provider.currentPickingState != "cancel")
                    IconButton(
                      icon: const Icon(Icons.check_circle_outline),
                      tooltip: 'Validate Picking',
                      onPressed: _handleValidation,
                    ),
                ],
              ),
        body: Stack(
          children: [
            (_bootstrapping || provider.isLoading)
                ? ListShimmer.buildListShimmer(
                    context,
                    itemCount: 10,
                    type: ShimmerType.product,
                  )
                : isEmpty
                ? Column(
                    children: [
                      if (_cameraEnabled && _scannerController != null)
                        _buildScannerWidget(scannerHeight),
                      SizedBox(
                        height: _cameraEnabled && _scannerController != null
                            ? 10
                            : MediaQuery.sizeOf(context).height * 0.2,
                      ),
                      if (provider.currentPickingState != "done" &&
                          provider.currentPickingState != "cancel")
                        const Center(child: EmptyInventoryState())
                      else if (provider.currentPickingState == "done")
                        const Center(
                          child: Text("This picking is already Done "),
                        )
                      else if (provider.currentPickingState == "cancel")
                        const Center(
                          child: Text("This picking is already Cancelled "),
                        ),
                    ],
                  )
                : provider.currentPickingState != "done"
                ? Column(
                    children: [
                      if (_cameraEnabled && _scannerController != null)
                        _buildScannerWidget(scannerHeight),
                      Expanded(
                        child: CountInventoryListWidget(
                          items: provider.items,
                          onQuantityChanged: (item, val) {
                            final companyId =
                                context
                                    .read<CompanyProvider>()
                                    .selectedCompanyId ??
                                1;
                            if (provider.isPickingMode) {
                              context
                                  .read<CountProvider>()
                                  .updatePickingQuantity(
                                    item: item,
                                    quantity: val,
                                    companyId: companyId,
                                  );
                            } else {
                              context
                                  .read<CountProvider>()
                                  .updateInventoryQuantity(
                                    item: item,
                                    quantity: val,
                                    companyId: companyId,
                                  );
                            }
                          },
                        ),
                      ),
                    ],
                  )
                : Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      const Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Text(
                            "This picking is already Done ",
                            textAlign: TextAlign.center,
                          ),
                        ],
                      ),
                      Padding(
                        padding: const EdgeInsets.all(20.0),
                        child: Container(
                          width: double.infinity,
                          decoration: BoxDecoration(
                            color: Colors.black,
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: TextButton(
                            onPressed: () async {
                              try {
                                final res = await CountInventoryService()
                                    .returnOperation(widget.pickingId!);

                                CustomSnackbar.showSuccess(
                                  context,
                                  "Recovered Successfully$res",
                                );

                                final countProvider = context
                                    .read<CountProvider>();

                                await countProvider.fetchPickingItems(
                                  pickingId: res,
                                );
                              } catch (e) {
                                CustomSnackbar.showError(
                                  context,
                                  cleanedError(e.toString()),
                                );
                              }
                            },
                            child: const Text(
                              "Return",
                              style: TextStyle(color: Colors.white),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
            if (provider.isUIBlocked)
              BarcodeProcessingOverlay(
                barcodesProcessed: provider.barcodesProcessed,
                barcodesToProcess: provider.barcodesToProcess,
              ),
            RfidCountDisplay(
              count: provider.receivedRFIDs.length,
              isVisible: provider.receivedRFIDs.isNotEmpty,
              onDismiss: () {
                context.read<CountProvider>().clearRFIDCounts();
              },
            ),
          ],
        ),
      ),
    );
  }
}
