import 'dart:async';
import '../../../shared/widgets/navigation/app_back_button.dart';
import '../../../shared/widgets/forms/busy_lock.dart';

import 'package:flutter/material.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:mobile_scanner/mobile_scanner.dart'
    show
        MobileScannerController,
        MobileScannerException,
        MobileScannerErrorCode,
        BarcodeCapture,
        MobileScanner,
        DetectionSpeed;
import 'package:mobo_barcode/core/services/scanner_camera_lock.dart';
import 'package:mobo_barcode/shared/widgets/errors/scanner_error_view.dart';
import 'package:mobo_barcode/shared/widgets/errors/universal_error_widget.dart';
import 'package:mobo_barcode/features/count/model/inventory_item_model.dart';
import 'package:mobo_barcode/features/count/model/validation_choice.dart';
import 'package:mobo_barcode/features/count/widgets/validation_choice_dialog.dart';
import 'package:mobo_barcode/features/count/providers/count_provider.dart';
import 'package:mobo_barcode/features/operations/pages/scrap_page.dart';
import 'package:mobo_barcode/features/operations/widgets/producing_edit_sheet.dart';
import 'package:mobo_barcode/features/operations/widgets/manufacturing_action_bar.dart';
import 'package:mobo_barcode/features/count/widgets/quantity_stepper.dart';
import 'package:mobo_barcode/shared/widgets/loaders/smooth_switcher.dart';
import 'package:mobo_barcode/shared/widgets/loaders/shimmer_overlay.dart';
import 'package:mobo_barcode/shared/widgets/images/base64_image.dart';
import 'package:mobo_barcode/shared/widgets/flash_overlay.dart';
import 'package:provider/provider.dart';

import '../../../app/home_scaffold.dart';
import '../../../core/services/audio_feedback_service.dart';
import '../../../core/services/haptics_service.dart';
import '../../../shared/helper/barcode_capture_utils.dart';
import '../../../shared/widgets/loaders/list_shimmer.dart';
import '../../../shared/widgets/snackbars/custom_snackbar.dart';
import '../../company/providers/company_provider.dart';
import '../../count/widgets/qr_painter.dart';
import '../services/operations_service.dart';
import '../widgets/empty_manufacturing_state.dart';
import '../widgets/count_manufacturing_list_widget.dart';
import 'package:mobo_barcode/core/theme/app_surfaces.dart';
import '../../../core/exceptions/readable_error.dart';

/// Detail screen for a manufacturing order, supporting barcode scanning to record component consumption and output.
class ManufactureScreen extends StatefulWidget {
  final int? moId;

  /// The order's reference (`WH/MO/00011`), shown as the title as Odoo's own
  /// screen does. Known from the list the order was opened from, so it is there
  /// from the first frame, before the order has loaded.
  final String? moName;
  final int pickingTypeId;
  final String pickingState;
  const ManufactureScreen({
    super.key,
    this.moId,
    this.moName,
    required this.pickingTypeId,
    required this.pickingState,
  });

  @override
  State<ManufactureScreen> createState() => _ManufactureScreenState();
}

class _ManufactureScreenState extends State<ManufactureScreen>
    with WidgetsBindingObserver, SingleTickerProviderStateMixin {
  MobileScannerController? _scannerController;

  /// This screen's claim on the app-wide camera, renewed for every
  /// controller it creates (see [ScannerCameraLock]).
  ScannerCameraOwner? _cameraOwner;
  bool _cameraEnabled = false;
  bool _shouldFlash = false;
  final AudioFeedbackService _audioService = AudioFeedbackService();

  late AnimationController _animationController;

  /// True until this screen's own first load has finished. [CountProvider] is
  /// app-wide, so before then its `loadError` may still belong to another
  /// screen and must not be shown here.
  bool _bootstrapping = true;

  /// The order this screen shows. Null on a new order until its first product —
  /// the one to produce — creates it, as in Odoo's barcode app; every product
  /// added after that is a component.
  late int? _moId = widget.moId;
  late String? _moName = widget.moName;

  /// The first product created and confirmed the order: from here on the
  /// screen is that order's, with Add Component, Produce and the scanner.
  Future<void> _onOrderCreated(int moId) async {
    setState(() {
      _moId = moId;
      _bootstrapping = false;
    });
    final name = await OperationsService().productionName(moId);
    if (mounted && name != null) setState(() => _moName = name);
  }

  /// Loads the order's move lines; also what the error screen's Retry runs.
  Future<void> _loadOrder() async {
    await context.read<CountProvider>().load(_moId!);
    if (mounted && _bootstrapping) setState(() => _bootstrapping = false);
  }

  @override
  void initState() {
    super.initState();

    WidgetsBinding.instance.addObserver(this);

    _animationController = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 2),
    )..repeat(reverse: true);

    if (_moId != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _loadOrder());
    } else {}
  }

  @override
  void dispose() {
    // Not `_scannerController?.dispose()` directly: the lock keeps this
    // screen's claim while the native camera shuts down, so the screen that
    // scans next waits for the teardown instead of starting into it.
    final owner = _cameraOwner;
    final controller = _scannerController;
    if (owner != null && controller != null) {
      ScannerCameraLock.disposeOwner(owner, controller);
    }
    WidgetsBinding.instance.removeObserver(this);
    _animationController.dispose();
    super.dispose();
  }

  Future<void> _toggleCamera() async {
    if (_cameraEnabled) {
      await _disableCamera();
      return;
    }

    final fresh = MobileScannerController(
      detectionSpeed: DetectionSpeed.normal,
      detectionTimeoutMs: 500,
    );
    // Take the app-wide camera before the preview is built: the
    // `MobileScanner` widget starts the camera from its own `initState`, so
    // whichever screen still had one on — the scan page this screen's Add
    // Product sheet opens, for instance — must have released the single
    // native session mobile_scanner uses app-wide by then. Starting into a
    // camera another screen still holds is what surfaced the package's
    // "already running" error screen.
    final owner = ScannerCameraOwner('ManufactureScreen', _disableCamera);
    _cameraOwner = owner;
    await ScannerCameraLock.acquire(owner);
    if (!mounted) {
      await fresh.dispose();
      return;
    }

    setState(() {
      _cameraEnabled = true;
      _scannerController = fresh;
    });
    _retryOnAlreadyRunning(fresh);
  }

  /// Watches [controller] for the "already running" error and retries
  /// `start()` a few times when it happens, instead of starting the camera
  /// proactively ourselves (which would race the widget's own autoStart).
  ///
  /// This is purely reactive: arriving on this screen straight from a scan
  /// on another screen (or from the Add Component sheet's own scanner) can
  /// outrace that screen's own camera teardown, which briefly leaves the
  /// single native camera session mobile_scanner shares app-wide looking
  /// "already running" to this brand new controller. Ported from
  /// `count_inventory_page.dart`, which had this and left this screen
  /// without it — meaning arriving here the same way just showed the
  /// package's stuck error view until the user tapped its manual Retry
  /// button. The listener removes itself once the camera is running, once
  /// it fails for any other reason, or after a few attempts.
  void _retryOnAlreadyRunning(MobileScannerController controller) {
    var attempts = 0;
    late final VoidCallback listener;
    listener = () {
      final error = controller.value.error;
      final stillWanted = mounted && _scannerController == controller;
      if (!stillWanted ||
          error?.errorCode !=
              MobileScannerErrorCode.controllerAlreadyInitialized ||
          attempts >= 3) {
        controller.removeListener(listener);
        return;
      }
      attempts++;
      Future.delayed(Duration(milliseconds: 300 * attempts), () {
        if (!mounted || _scannerController != controller) return;
        if (controller.value.isRunning) {
          // Running, but with the failed start's error still attached —
          // which keeps the error view up over a working camera.
          // `copyWith()` drops the error and leaves the rest of the state
          // alone.
          controller.value = controller.value.copyWith();
          return;
        }
        controller.start();
      });
    };
    controller.addListener(listener);
  }

  /// Stops and disposes the live scanner, waiting for the native camera to
  /// actually be released before returning.
  ///
  /// Also serves as this screen's release callback for [ScannerCameraLock]:
  /// leaving the camera running hands the still-active native session to
  /// whichever screen appears next, which then fails to start its own camera
  /// with "already running".
  Future<void> _disableCamera() async {
    final old = _scannerController;
    if (mounted) {
      setState(() {
        _cameraEnabled = false;
        _scannerController = null;
      });
    } else {
      _cameraEnabled = false;
      _scannerController = null;
    }
    if (old == null) return;
    try {
      await old.stop();
    } on MobileScannerException {
      // Already stopped, or never finished starting — nothing to release.
    }
    await old.dispose();
  }

  Future<void> _handleValidation() async {
    if (_moId == null) {
      CustomSnackbar.showError(context, "Please ensure the MO is created");
      return;
    }
    if (_validating) return;
    final moId = _moId!;
    final service = OperationsService();

    // Odoo's barcode screen offers Validate only on a confirmed order
    // (`canBeValidate`); `button_mark_done` on a draft one just raises.
    if (context.read<CountProvider>().isManufacturingDraft) {
      CustomSnackbar.showError(
        context,
        'Confirm the order before producing it',
      );
      return;
    }

    // Producing less than what was ordered is exactly what raises Odoo's
    // backorder wizard server-side; asking up front — the same way the
    // picking screen asks about unfulfilled items — means the operator
    // decides once instead of reacting to a wizard the app answers for them.
    _setValidating(true);
    try {
      final underProduced = await service.isProductionUnderProduced(moId);
      var skipBackorder = true;

      if (underProduced) {
        // The operator is deciding, not waiting: the button is released while
        // the question is up.
        _setValidating(false);
        if (!mounted) return;
        final choice = await showValidationChoiceDialog(
          context,
          title: 'Order Not Fully Produced',
          message:
              'The produced quantity is less than what was ordered.\n\n'
              'Do you want to create a backorder for the remaining quantity?',
        );

        // null means dismissed: do nothing, same as the picking screen.
        if (choice == null || choice == ValidationChoice.cancel) return;
        skipBackorder = choice != ValidationChoice.createBackorder;
        _setValidating(true);
      }

      await service.validateProduction(
        moId: moId,
        skipBackorder: skipBackorder,
      );
      if (mounted) {
        CustomSnackbar.showSuccess(context, "Successfully validated");
        Navigator.pop(context);
      }
    } catch (e) {
      if (mounted) {
        CustomSnackbar.showError(
          context,
          readableOdooError(
            e,
            generic: "Couldn't validate this order. Please try again.",
          ),
        );
      }
    } finally {
      _setValidating(false);
    }
  }

  final BarcodeRepeatFilter _repeatFilter = BarcodeRepeatFilter();

  void _scan(BarcodeCapture capture) async {
    // Producing: the order is being handed to Odoo as it stands, so a scan now
    // would change a screen that is locked. The camera keeps detecting under
    // the lock, so it is ignored here rather than queued.
    if (_validating) return;

    // A single capture can report more than one barcode (several items in
    // frame, or the same label detected twice); processing only `.first`
    // silently dropped the rest. Each is scanned in turn — the provider's
    // serial queue means they still can't race each other's read-then-write
    // even though several are dispatched back to back.
    for (final barcode in _repeatFilter.accept(uniqueBarcodeValues(capture))) {
      if (!mounted) return;
      final stopped = await _processManufactureScan(barcode);
      if (stopped) return;
    }
  }

  /// Scans one [barcode] against the current manufacturing order and reacts
  /// to the result.
  ///
  /// Returns true when the outcome means no further barcodes from the same
  /// capture should be processed — the screen is validating, navigating away,
  /// or has turned the camera off.
  Future<bool> _processManufactureScan(String barcode) async {
    final companyId = context.read<CompanyProvider>().selectedCompanyId ?? 1;
    final provider = context.read<CountProvider>();
    await HapticsService.vibrateScan();
    final result = await provider.scanBarcode(
      isManufacture: true,
      pickingId: _moId ?? 0,
      barcode: barcode,
      companyId: companyId,
    );

    if (!mounted) return true;

    if (result['success'] == true) {
      await _audioService.playSuccess();
      if (!mounted) return true;
      setState(() => _shouldFlash = true);
      Future.delayed(const Duration(milliseconds: 100), () {
        if (mounted) setState(() => _shouldFlash = false);
      });
      await HapticsService.success();
      if (!mounted) return true;

      if (result['message'] == "validation") {
        _toggleCamera();
        _handleValidation();
        return true;
      }
      if (result['reason'] == "main_menu") {
        _toggleCamera();
        Navigator.pushAndRemoveUntil(
          context,
          MaterialPageRoute(builder: (context) => HomeScaffold()),
          (Route<dynamic> route) => false,
        );
        return true;
      }

      if (result["reason"] == "scrap") {
        // Scrap is opened by its command barcode only; the screen has no button
        // for it.
        unawaited(_openScrap(provider));
        return true;
      }
      if (result['reason'] == "Cancel") {
        Navigator.pop(context);
        CustomSnackbar.showSuccess(context, result['message']);
        return true;
      }
      CustomSnackbar.showSuccess(context, result['message']);
      await provider.load(
        _moId!,
        // The scan just applied is what the next one is read against.
        keepScanState: true,
        // Without the loading shimmer: the list updates in place under the
        // operator's eyes instead of blinking out after every scan.
        silent: true,
      );
      return false;
    } else {
      await _audioService.playError();
      await HapticsService.error();
      if (mounted) CustomSnackbar.showError(context, result['message']);
      return false;
    }
  }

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
                  onDetect: _scan,
                  fit: BoxFit.cover,
                  scanWindow: scanRect,
                  errorBuilder: (context, error) => ScannerErrorView(
                    error: error,
                    window: scanRect,
                    onRetry: () => _scannerController?.start(),
                  ),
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
                      shadows: [Shadow(blurRadius: 4, color: Colors.black54)],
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

  /// Whether the order's data is still on its way: loading, or not yet asked for.
  ///
  /// The provider is shared across screens and only starts this order's load after
  /// the first frame, so for that frame it still holds whatever it held before —
  /// nothing, or another order's rows. Showing that, and then the shimmer, and then
  /// the data, is a flash of wrong content; until this screen's own first load has
  /// finished it shows the loading state instead.
  /// Whether the order can be scrapped from: Odoo's barcode screen offers Scrap
  /// for any order that is not a draft or cancelled (`canScrap`) — one that is
  /// done too, to scrap what it made.
  bool _canScrap(CountProvider provider) {
    if (_moId == null) return false;
    final state = _orderState(provider);
    return state != 'draft' && state != 'cancel';
  }

  /// Opens the Scrap screen for this order and, when something was scrapped,
  /// brings the order up to date as the operator comes back — the way Odoo's own
  /// barcode screen refreshes after its Scrap form closes.
  Future<void> _openScrap(CountProvider provider) async {
    if (_moId == null) {
      CustomSnackbar.showError(context, "No scrapping found at this stage");
      return;
    }
    // Odoo's barcode screen cannot scrap on a draft order (`canScrap`).
    if (provider.isManufacturingDraft || _orderState(provider) == 'draft') {
      CustomSnackbar.showError(context, 'Confirm the order before scrapping');
      return;
    }
    if (!_canScrap(provider)) {
      CustomSnackbar.showError(
        context,
        "You can't register scrap at this state of the operation",
      );
      return;
    }

    // What can be scrapped, as `barcode_mrp_model.js::scrapContext` has it:
    // the components while the order is open; once it is done, what it
    // made — the by-products and the finished product.
    final isDone = provider.currentPickingState == 'done';
    final ids = <int>{
      for (final it in provider.items)
        if (isDone == it.isByProduct) it.productId,
      if (isDone && provider.producingProd != null)
        provider.producingProd!.productId,
    }.toList();

    // The Scrap screen has its own scanner; this screen's camera is released first.
    if (_cameraEnabled) await _disableCamera();
    if (!mounted) return;

    final scrapped = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => ScrapPage(id: _moId!, productid: ids, moName: _moName),
      ),
    );
    if (scrapped == true && mounted) {
      await provider.load(_moId!, keepScanState: true, silent: true);
    }
  }

  bool _isLoadingOrder(CountProvider provider) =>
      _moId != null && (_bootstrapping || provider.isLoading);

  /// The order's state: the one the list opened it with until its own load has
  /// answered (the provider's may be another order's), the loaded one after.
  String _orderState(CountProvider provider) => _bootstrapping
      ? widget.pickingState
      : (provider.currentPickingState ?? widget.pickingState);

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<CountProvider>();
    final loadFailed =
        !_bootstrapping &&
        _moId != null &&
        provider.loadError != null &&
        provider.items.isEmpty &&
        provider.producingProd == null;
    final theme = Theme.of(context);
    final size = MediaQuery.of(context).size;
    // Same scanner UI as `count_inventory_page.dart`'s
    // `_buildScannerWidget` — same height formula, same rounded black
    // container, same scan-frame overlay — so the live-scanning experience
    // reads identically across every screen in the app instead of each one
    // having its own ad-hoc camera layout.
    final double scannerHeight = (size.height * 0.28).clamp(180.0, 320.0);

    return PopScope<Object?>(
      // Leaving while the live scanner is on must release the camera before
      // the route actually goes away — see `_disableCamera` — so the pop is
      // held here while the camera is on and re-issued once the camera
      // finishes releasing. This catches every way off this screen: the back
      // arrow below, and a swipe/hardware back gesture.
      // Held too while Produce runs: Odoo is closing the order, and leaving would
      // hide whether it did.
      canPop: !_cameraEnabled && !_validating,
      onPopInvokedWithResult: (didPop, result) async {
        if (didPop || _validating) return;
        await _disableCamera();
        if (context.mounted) Navigator.of(context).pop(result);
      },
      child: FlashOverlay(
        shouldFlash: _shouldFlash,
        child: Scaffold(
          appBar: AppBar(
            title: Text(
              _moName ?? "Manufacturing",
              style: Theme.of(
                context,
              ).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w600),
            ),
            leading: const AppBackButton(),
            actions: [
              if (widget.pickingState != "done" && _moId != null)
                IconButton(
                  icon: Icon(
                    _cameraEnabled ? Icons.videocam : Icons.videocam_off,
                    color: _cameraEnabled ? Colors.green : null,
                  ),
                  tooltip: 'Toggle Camera Scanner',
                  onPressed: _toggleCamera,
                ),
            ],
          ),

          // Fixed to the foot of the screen, as in Odoo's own: Add Component and
          // Produce stay put while the list scrolls. Not on a finished or
          // cancelled order, nor while the order could not be loaded.
          bottomNavigationBar: _showActionBar(provider, loadFailed)
              ? ManufacturingActionBar(
                  moId: _moId!,
                  pickingTypeId: widget.pickingTypeId,
                  canProduce: _orderState(provider) != 'draft',
                  // A scan or a typed quantity still on its way must reach the
                  // order before it is produced.
                  isBusy:
                      _isLoadingOrder(provider) ||
                      provider.isSavingProducing ||
                      provider.isWorking ||
                      _savingLines > 0,
                  isProducing: _validating,
                  onProduce: _handleValidation,
                )
              : null,

          // Locked while Produce runs: the order is being checked and validated
          // as it stands, and nothing on the screen may change under it.
          body: BusyLock(
            busy: _validating,
            child: Stack(
              children: [
                SmoothSwitcher(
                  stage: _isLoadingOrder(provider)
                      ? 'loading'
                      : (loadFailed ? 'error' : 'content'),
                  child: _isLoadingOrder(provider)
                      ? ListShimmer.buildManufacturingShimmer(context)
                      : loadFailed
                      ? UniversalErrorWidget(
                          error: provider.loadError!,
                          onRetry: _loadOrder,
                        )
                      : _moId == null
                      ? Column(
                          mainAxisAlignment: MainAxisAlignment.center,

                          children: [
                            if (_cameraEnabled &&
                                _scannerController != null) ...[
                              _buildScannerWidget(scannerHeight),
                              const SizedBox(height: 10),
                            ],

                            if (provider.currentPickingState != "done" ||
                                provider.currentPickingState != "cancel")
                              Center(
                                child: EmptyManufactureState(
                                  moid: _moId,
                                  pickingTypeId: widget.pickingTypeId,
                                  onCreated: _onOrderCreated,
                                ),
                              )
                            else if (provider.currentPickingState == "done")
                              const Center(
                                child: Text("This picking is already Done "),
                              )
                            else if (widget.pickingState == "cancel")
                              const Center(
                                child: Text(
                                  "This picking is already Cancelled ",
                                ),
                              ),
                          ],
                        )
                      : Column(
                          children: [
                            if (_cameraEnabled &&
                                _scannerController != null) ...[
                              _buildScannerWidget(scannerHeight),
                              const SizedBox(height: 10),
                            ],
                            if (provider.producingProd != null && _moId != null)
                              _producing(provider.producingProd!, theme),
                            widget.pickingState == "cancel"
                                ? Expanded(
                                    child: Center(
                                      child: Text(
                                        "This picking is already Cancelled ",
                                      ),
                                    ),
                                  )
                                : Expanded(
                                    child: CountManufacturingListWidget(
                                      // The order's own state, read with its rows — the one the
                                      // list was opened with is stale once it has been confirmed.
                                      pickingState: _orderState(provider),
                                      pendingCards: provider.pendingCards,
                                      items: [
                                        for (final it in provider.items)
                                          if (!it.isByProduct) it,
                                      ],
                                      byProducts: [
                                        for (final it in provider.items)
                                          if (it.isByProduct) it,
                                      ],
                                      onQuantityChanged: (item, val) =>
                                          _saveQuantity(provider, item, val),
                                    ),
                                  ),
                          ],
                        ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// True while Produce is running — checking the order and validating it. The
  /// Produce button spins, the Producing card shows its sheen, and nothing can be
  /// pressed twice. Off while the backorder question is on screen: the operator
  /// is thinking then, not waiting.
  bool _validating = false;

  void _setValidating(bool value) {
    if (mounted && _validating != value) setState(() => _validating = value);
  }

  /// How many stepper taps are still being written.
  int _savingLines = 0;

  /// Writes a stepper tap. The returned future is what the stepper waits on to
  /// show its spinner; a failure is worded here.
  Future<void> _saveQuantity(
    CountProvider provider,
    InventoryItem item,
    double quantity,
  ) async {
    final companyId = context.read<CompanyProvider>().selectedCompanyId ?? 1;
    setState(() => _savingLines++);
    try {
      if (provider.isPickingMode) {
        await provider.updatePickingQuantity(
          item: item,
          quantity: quantity,
          companyId: companyId,
        );
      } else {
        await provider.updateInventoryQuantity(
          item: item,
          quantity: quantity,
          companyId: companyId,
        );
      }
    } catch (e) {
      if (!mounted) return;
      await HapticsService.error();
      if (!mounted) return;
      CustomSnackbar.showError(
        context,
        readableOdooError(
          e,
          generic: "Couldn't update the quantity. Please try again.",
        ),
      );
    } finally {
      _savingLines--;
      if (mounted) setState(() {});
    }
  }

  /// A tap on the Producing card's stepper. A second tap while the first is
  /// still being saved is ignored: each one confirms a draft order, writes,
  /// carries the quantity over to the components and reloads.
  Future<void> _stepProducing(double quantity) async {
    final provider = context.read<CountProvider>();
    if (_moId == null || provider.isSavingProducing || _validating) return;
    try {
      await provider.updateProduction(moid: _moId!, quantity: quantity);
    } catch (e) {
      if (mounted) {
        await HapticsService.error();
        if (mounted) {
          CustomSnackbar.showError(
            context,
            readableOdooError(
              e,
              generic:
                  "Couldn't update the produced quantity. Please try again.",
            ),
          );
        }
      }
    }
  }

  /// Whether the Add Component / Produce bar is shown: on an open order that
  /// loaded.
  bool _showActionBar(CountProvider provider, bool loadFailed) {
    if (_moId == null || loadFailed) return false;
    final state = _orderState(provider);
    return state != 'done' && state != 'cancel';
  }

  Widget _producing(InventoryItem item, ThemeData theme) {
    final surfaces = context.surfaces;
    final isDark = theme.brightness == Brightness.dark;
    final provider = context.watch<CountProvider>();
    final state = _orderState(provider);
    final isDone = state == 'done';
    final isCancelled = state == 'cancel';
    // The stepper adds or takes off one unit, on a draft order too — saving
    // confirms it. A finished order is changed from the pencil, which says what
    // that does, not by a stray tap.
    final canEdit = const {
      'draft',
      'confirmed',
      'progress',
      'to_close',
    }.contains(state);
    return Padding(
      padding: const EdgeInsets.all(20.0),
      // The card stays where it is while it is saved or the order is produced; a
      // sheen sweeps over it and taps wait, rather than the card blinking out.
      child: ShimmerOverlay(
        key: const Key('producing-card'),
        active: provider.isSavingProducing || _validating,
        baseColor: surfaces.shimmerBase,
        highlightColor: surfaces.shimmerHighlight,
        borderRadius: BorderRadius.circular(16),
        child: Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: surfaces.card,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: surfaces.border, width: 1),
            boxShadow: surfaces.cardShadow,
          ),
          width: double.infinity,
          child: Column(
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Stack(
                    children: [
                      Container(
                        width: 80,
                        height: 80,
                        decoration: BoxDecoration(
                          color: surfaces.cardMuted,
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: item.image == null
                            ? Icon(
                                Icons.inventory_2_outlined,
                                color: surfaces.iconMuted,
                              )
                            : ClipRRect(
                                borderRadius: BorderRadius.circular(12),
                                // Decoded once and kept: a tap on the stepper
                                // rebuilds the card without reloading the picture.
                                child: Base64Image(
                                  data: item.image!,
                                  width: 80,
                                  height: 80,
                                  errorBuilder: (context) => Icon(
                                    Icons.broken_image_outlined,
                                    color: surfaces.iconMuted,
                                  ),
                                ),
                              ),
                      ),
                      if (item.isFulfilled)
                        Positioned(
                          top: 0,
                          right: 0,
                          child: Container(
                            padding: const EdgeInsets.all(4),
                            decoration: BoxDecoration(
                              color: surfaces.success,
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: surfaces.card,
                                width: 2,
                              ),
                            ),
                            child: Icon(
                              Icons.check,
                              color: isDark ? Colors.black87 : Colors.white,
                              size: 16,
                            ),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Expanded(
                              child: Text(
                                item.name,
                                style: TextStyle(
                                  color: surfaces.accent,
                                  fontWeight: FontWeight.bold,
                                  fontSize: 16,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            if (!isCancelled)
                              InkWell(
                                key: const Key('producing-edit'),
                                onTap: () => ProducingEditSheet.show(
                                  context,
                                  moId: _moId!,
                                  item: item,
                                  state: state,
                                ),
                                child: Icon(
                                  Icons.edit_outlined,
                                  size: 20,
                                  color: surfaces.iconMuted,
                                ),
                              ),
                          ],
                        ),
                        const SizedBox(height: 4),
                        Text(
                          isDone ? 'Produced' : 'Producing',
                          style: TextStyle(
                            color: surfaces.textSecondary,
                            fontSize: 13,
                          ),
                        ),

                        if (item.lotName != null &&
                            item.lotName!.isNotEmpty) ...[
                          const SizedBox(height: 4),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: theme.primaryColor.withValues(
                                alpha: isDark ? 0.22 : 0.1,
                              ),
                              borderRadius: BorderRadius.circular(4),
                            ),
                            child: Text(
                              'Lot/Serial: ${item.lotName}',
                              style: TextStyle(
                                color: surfaces.accent,
                                fontSize: 12,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ),
                        ],

                        const SizedBox(height: 12),

                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    RichText(
                                      text: TextSpan(
                                        children: [
                                          TextSpan(
                                            text:
                                                '${item.scannedQuantity.toInt()}',
                                            style: TextStyle(
                                              color: surfaces.textPrimary,
                                              fontWeight: FontWeight.bold,
                                              fontSize: 16,
                                            ),
                                          ),
                                          TextSpan(
                                            text:
                                                '/${item.demandQuantity.toInt()}',
                                            style: TextStyle(
                                              color: surfaces.textSecondary,
                                              fontSize: 14,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    if (item.isFulfilled)
                                      Icon(
                                        Icons.check_circle,
                                        color: surfaces.success,
                                        size: 18,
                                      ),
                                  ],
                                ),
                                const SizedBox(height: 4),
                              ],
                            ),
                            if (canEdit)
                              QuantityStepper(
                                keyPrefix: 'producing',
                                value: item.quantity,
                                enabled:
                                    !provider.isSavingProducing && !_validating,
                                // No cap at what was ordered. A serial-tracked
                                // order on 17 and 18 is one unit: Odoo rejects more.
                                canIncrement:
                                    !(provider.producingLimitedToOneUnit &&
                                        item.quantity >= 1),
                                onChanged: _stepProducing,
                              ),
                          ],
                        ),
                        if (item.packagesName != null) ...[
                          SizedBox(height: 8),
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              HugeIcon(
                                icon: HugeIcons.strokeRoundedDeliveryBox02,
                                size: 15,
                                color: surfaces.iconMuted,
                              ),
                              SizedBox(width: 10),
                              Expanded(
                                child: Text(
                                  item.packagesName!,
                                  style: TextStyle(
                                    color: surfaces.textTertiary,
                                    fontSize: 10,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
