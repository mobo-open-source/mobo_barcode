import '../../../shared/widgets/navigation/app_back_button.dart';
import 'package:flutter/material.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:mobo_barcode/app/home_scaffold.dart';
import 'package:mobo_barcode/features/count/model/validation_choice.dart';
import 'package:mobo_barcode/features/count/widgets/validation_choice_dialog.dart';
import 'package:mobo_barcode/core/odoo/odoo_compat.dart';
import 'package:mobo_barcode/shared/helper/barcode_capture_utils.dart';
import 'package:provider/provider.dart';
import '../../../core/services/haptics_service.dart';
import '../../../core/services/scanner_camera_lock.dart';
import '../../../core/services/audio_feedback_service.dart';
import '../../../shared/widgets/errors/scanner_error_view.dart';
import '../../../shared/widgets/errors/universal_error_widget.dart';
import '../../../shared/widgets/flash_overlay.dart';
import '../../../shared/widgets/snackbars/custom_snackbar.dart';
import '../../../shared/widgets/loaders/list_shimmer.dart';
import '../../../shared/widgets/loaders/smooth_switcher.dart';
import '../../../shared/widgets/loaders/pending_cards.dart';
import '../../company/providers/company_provider.dart';
import '../providers/count_provider.dart';
import '../../../shared/widgets/forms/busy_lock.dart';
import '../services/count_inventory_service.dart';
import '../services/return_errors.dart';
import '../services/validation_errors.dart';
import '../widgets/empty_inventory_state.dart';
import '../widgets/count_inventory_list_widget.dart';
import '../model/inventory_item_model.dart';
import '../model/line_form_spec.dart';
import '../widgets/count_action_bar.dart';
import '../widgets/line_form/operation_line_sheet.dart';
import '../widgets/count_list_actions.dart';
import '../widgets/qr_painter.dart';
import '../widgets/rfid_count_display.dart';
import '../../scan/services/main_menu_scan_service.dart';
import 'package:mobo_barcode/core/exceptions/readable_error.dart';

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

  /// True when [pickingId] names a [stock.picking.batch] rather than a
  /// [stock.picking] — scanning opens the same screen either way, but move
  /// lines are scoped to every picking in the batch and Validate/Cancel act
  /// on the batch as a whole.
  final bool isBatch;

  const CountInventoryPage({
    super.key,
    this.pickingId,
    this.pickingName,
    this.isBatch = false,
  });

  @override
  State<CountInventoryPage> createState() => _CountInventoryPageState();
}

class _CountInventoryPageState extends State<CountInventoryPage>
    with WidgetsBindingObserver, SingleTickerProviderStateMixin {
  bool _bootstrapping = true;

  /// The transfer this screen is showing and acting on — scan, refresh, Validate
  /// and Return all use it — and the name its title shows.
  ///
  /// They start as the [CountInventoryPage.pickingId] and
  /// [CountInventoryPage.pickingName] the screen was opened with, and move to the
  /// new picking when a return is created, which this same screen then shows. The
  /// widget's own values are only ever where it started, and whether it is a
  /// transfer at all (null in inventory-count mode, which never changes).
  late int? _pickingId = widget.pickingId;
  late String? _pickingName = widget.pickingName;

  /// Whether this server supports the barcode return shortcut.
  ///
  /// Odoo 16's barcode module has no Return action, so the button is hidden
  /// there. Starts false so it is never shown before the version is known.
  bool _canReturnPicking = false;

  MobileScannerController? _scannerController;

  /// This screen's claim on the app-wide camera, renewed for every
  /// controller it creates (see [ScannerCameraLock]).
  ScannerCameraOwner? _cameraOwner;
  bool _cameraEnabled = false;
  bool _shouldFlash = false;
  final AudioFeedbackService _audioService = AudioFeedbackService();

  /// Resolves whether the connected Odoo version exposes a barcode return.
  ///
  /// Return is a [stock.picking]-only action, so it is never offered for a
  /// batch transfer regardless of what the server supports.
  Future<void> _resolveReturnSupport() async {
    if (widget.isBatch) return;
    final compat = await OdooCompat.current();
    if (!mounted) return;
    setState(() => _canReturnPicking = compat.hasBarcodeReturnPicking);
  }

  @override
  void initState() {
    super.initState();
    _initializeAudio();
    _resolveReturnSupport();

    WidgetsBinding.instance.addObserver(this);
    _animationController = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 2),
    )..repeat(reverse: true);

    WidgetsBinding.instance.addPostFrameCallback((_) async {
      await _loadItems();
      if (mounted) setState(() => _bootstrapping = false);
    });
  }

  /// Fetches this screen's list — the transfer's move lines in picking mode,
  /// the company's counts otherwise. Also what the error screen's Retry runs.
  Future<void> _loadItems() async {
    final companyId = context.read<CompanyProvider>().selectedCompanyId ?? 1;
    final countProvider = context.read<CountProvider>();

    if (_pickingId != null) {
      await countProvider.fetchPickingItems(
        pickingId: _pickingId!,
        isBatch: widget.isBatch,
        // Opening the transfer, not refreshing it: nothing scanned on an
        // earlier visit carries over.
        newVisit: true,
      );
    } else {
      await countProvider.fetchItems(companyId: companyId);
    }
  }

  Future<void> _initializeAudio() async {
    await _audioService.initialize();
  }

  @override
  void dispose() {
    // Not `_scannerController?.dispose()` directly: the lock keeps this
    // screen's claim while the native camera shuts down, so the screen that
    // scans next waits for the teardown instead of starting into it — and
    // skips it entirely once it has already taken the camera over.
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
      // Left at its default (true): the `MobileScanner` widget's own
      // `initState` calls `start()` for us whenever its State is (re)created
      // — which in debug builds happens right after the widget
      // unconditionally force-stops the shared camera first, to recover from
      // Flutter hot-restarts. That widget State gets recreated on every
      // scan here, because a successful scan flips the body between two
      // structurally different `Column`s (empty vs. has-items). Turning
      // autoStart off to drive `start()` ourselves (an earlier attempt at
      // this fix) skipped that self-heal and left the preview black after
      // every scan.
    );
    // Take the app-wide camera before the preview is built: the
    // `MobileScanner` widget starts the camera from its own `initState`, so
    // whichever screen still had one on — the scan page this screen was
    // opened from, or the tab it shares with it — must have released the
    // single native session mobile_scanner uses app-wide by then. Starting
    // into a camera another screen still holds is what surfaced the
    // package's "already running" error screen.
    final owner = ScannerCameraOwner('CountInventoryPage', _disableCamera);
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
  /// proactively ourselves (which would race the widget's own autoStart —
  /// see the note above).
  ///
  /// This is purely reactive: arriving on this screen straight from a scan
  /// on another screen can outrace that screen's own camera teardown, which
  /// briefly leaves the single native camera session mobile_scanner shares
  /// app-wide looking "already running" to this brand new controller. The
  /// listener removes itself once the camera is running, once it fails for
  /// any other reason, or after a few attempts.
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
          // Running, but with the failed start's error still attached — which
          // keeps the error view up over a working camera. `copyWith()` drops
          // the error and leaves the rest of the state alone.
          controller.value = controller.value.copyWith();
          return;
        }
        controller.start();
      });
    };
    controller.addListener(listener);
  }

  /// Stops and disposes the live scanner, and updates [_cameraEnabled] to
  /// match, waiting for the native camera to actually be released before
  /// returning.
  ///
  /// Call this — and await it — before leaving this screen while the camera
  /// is on, rather than just clearing [_scannerController]: mobile_scanner
  /// shares one native camera session across the whole app, and
  /// [MobileScannerController.dispose] cannot be awaited from a
  /// [State.dispose] override (which cannot be `async`). Leaving without
  /// awaiting the stop first hands the still-active native session to
  /// whichever screen appears next, which then fails to start its own
  /// camera with "already running".
  Future<void> _disableCamera() async {
    final old = _scannerController;
    final owner = _cameraOwner;
    if (mounted) {
      setState(() {
        _cameraEnabled = false;
        _scannerController = null;
      });
    } else {
      _cameraEnabled = false;
      _scannerController = null;
    }
    if (old == null || owner == null) return;
    // Routed through the lock (not a bare `old.stop()`/`old.dispose()`) so
    // its bookkeeping — clearing `_current`, memoising the teardown onto
    // this owner — stays correct even though this fires from a barcode
    // command rather than `State.dispose()`. Calling the controller
    // directly here left `_current` pointing at this (about to be popped)
    // screen forever: the next screen's `acquire()` would then "release" a
    // stale, already-disposed owner — a no-op that returns instantly
    // instead of actually waiting for this real teardown — so it could
    // start its own camera while this one's native session was still being
    // torn down, surfacing as a camera that never recovers on the screen
    // after this one.
    await ScannerCameraLock.disposeOwner(owner, old);
  }

  final BarcodeRepeatFilter _repeatFilter = BarcodeRepeatFilter();

  Future<void> _onBarcodeDetected(BarcodeCapture capture) async {
    // A single capture can report more than one barcode at once (several
    // items in frame, or the same label detected twice); processing only
    // `.first` silently dropped the rest. Each is scanned in turn — the
    // provider's serial queue means they still can't race each other's
    // read-then-write even though several are dispatched back to back.
    for (final barcode in _repeatFilter.accept(uniqueBarcodeValues(capture))) {
      if (!mounted) return;
      final stopped = await _processScan(barcode);
      if (stopped) return;
    }
  }

  /// Scans one [barcode] and reacts to the result.
  ///
  /// Returns true when the outcome means no further barcodes from the same
  /// capture should be processed — the screen is validating, navigating away,
  /// or has turned the camera off.
  Future<bool> _processScan(String barcode) async {
    // Validating or returning: the lines are being handed to Odoo as they are,
    // and the screen is locked. The camera keeps detecting under the lock, so a
    // scan is ignored here rather than counted on a transfer that is closing.
    if (_validating || _returning) return false;

    final companyId = context.read<CompanyProvider>().selectedCompanyId ?? 1;
    final provider = context.read<CountProvider>();
    await HapticsService.vibrateScan();
    final result = await provider.scanBarcode(
      pickingId: _pickingId ?? 0,
      barcode: barcode,
      companyId: companyId,
      isBatch: widget.isBatch,
    );

    if (!mounted) return true;
    if (result['success'] == true) {
      await _audioService.playSuccess();
      setState(() => _shouldFlash = true);
      Future.delayed(const Duration(milliseconds: 100), () {
        if (mounted) setState(() => _shouldFlash = false);
      });
      await HapticsService.success();

      if (result['message'] == "validation") {
        // Awaited in order: _handleValidation() can pop this screen (after
        // an RPC round-trip and possibly a dialog), and that must not race
        // ahead of the camera actually being torn down — see _disableCamera.
        await _toggleCamera();
        await _handleValidation();
        return true;
      }
      if (result['reason'] == "main_menu") {
        await _disableCamera();
        if (!mounted) return true;
        Navigator.pushAndRemoveUntil(
          context,
          MaterialPageRoute(builder: (context) => HomeScaffold()),
          (Route<dynamic> route) => false,
        );
        return true;
      }
      if (!mounted) return true;
      if (result['reason'] == "Cancel") {
        Navigator.pop(context);
        CustomSnackbar.showSuccess(context, result['message']);
        return true;
      }
      if (result['reason'] == 'return') {
        // Same as the Return button: stay on this screen but switch it to
        // show the newly created return picking.
        CustomSnackbar.showSuccess(context, result['message']);
        final returnId = result['newPickingId'] as int;
        await _showReturn(
          returnId,
          await MainMenuScanService.recordName('stock.picking', returnId),
        );
        return false;
      }
      CustomSnackbar.showSuccess(context, result['message']);
      if (_pickingId != null) {
        await provider.fetchPickingItems(
          pickingId: _pickingId!,
          isBatch: widget.isBatch,
          // The rows stay up with a pending card shimmering above them, rather
          // than the whole list blanking to the loading shimmer after every scan.
          silent: true,
        );
      }
      // Count mode (no picking): the provider already refreshed or patched
      // its list inside the scan itself, so there is nothing to re-fetch —
      // and no picking id to re-fetch with.
      return false;
    } else {
      await _audioService.playError();
      await HapticsService.error();
      if (mounted) CustomSnackbar.showError(context, result['message']);
      return false;
    }
  }

  /// Opens the sheet to add a product to the transfer, or to the count.
  Future<void> _showAddSheet() async {
    await HapticsService.selection();
    if (!mounted) return;
    final provider = context.read<CountProvider>();
    await OperationLineSheet.show(
      context,
      operation: provider.isPickingMode
          ? LineOperation.picking
          : LineOperation.count,
      documentId: provider.isPickingMode ? provider.currentPickingId : null,
      isBatch: provider.isPickingMode && provider.isBatch,
    );
  }

  /// True while a validation is running — the Validate button spins, and nothing
  /// can be pressed twice. Off while the unfulfilled-items question is on screen:
  /// the operator is deciding then, not waiting.
  bool _validating = false;

  /// True while a return is being created and loaded: the Return button spins
  /// and takes no second tap, so one tap makes one return.
  bool _returning = false;

  /// Moves this screen onto the return [id] that was just created, under its
  /// reference [name], and loads its lines.
  ///
  /// The screen stays open rather than closing, so everything it does from here
  /// — the title, scan, refresh, Validate, a further Return — has to be about the
  /// return and no longer the done transfer it was made from. [name] is null when
  /// it could not be read; the title then says what the screen is, never the
  /// name of the transfer it has left.
  Future<void> _showReturn(int id, String? name) async {
    if (!mounted) return;
    setState(() {
      _pickingId = id;
      _pickingName = name ?? 'Return';
    });
    await context.read<CountProvider>().fetchPickingItems(pickingId: id);
  }

  Future<void> _returnPicking() async {
    if (_returning) return;
    setState(() => _returning = true);
    try {
      final res = await CountInventoryService().returnOperation(_pickingId!);
      // The return's reference, not its id.
      final name = await MainMenuScanService.recordName('stock.picking', res);
      if (!mounted) return;
      CustomSnackbar.showSuccess(
        context,
        name == null ? 'Return created' : 'Return $name created',
      );
      await _showReturn(res, name);
    } catch (e) {
      // Worded for the operator: Odoo's refusals ("You may only return Done
      // pickings.") and network failures read the same on every version.
      if (mounted) CustomSnackbar.showError(context, returnErrorMessage(e));
    } finally {
      if (mounted) setState(() => _returning = false);
    }
  }

  /// Whether a validation has finished and the screen is on its way out. Validate
  /// keeps spinning until it is gone, rather than turning back into a button for
  /// the length of the slide.
  bool _leaving = false;

  void _setValidating(bool value) {
    if (mounted && _validating != value) setState(() => _validating = value);
  }

  /// Writes a stepper tap. The returned future is what the stepper waits on to
  /// show its spinner; a failure is worded here, so the card is told and the
  /// count on it stays what the server holds.
  Future<void> _saveQuantity(
    CountProvider provider,
    InventoryItem item,
    double quantity,
  ) async {
    final companyId = context.read<CompanyProvider>().selectedCompanyId ?? 1;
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
    }
  }

  /// Validates what is on screen: the transfer, or — with no transfer, on the
  /// inventory count — the whole count.
  Future<void> _handleValidation() async {
    if (_validating) return;
    if (widget.pickingId == null) return _validateCount();

    final provider = context.read<CountProvider>();
    bool? skipBackorder;

    if (!provider.allItemsFulfilled) {
      skipBackorder = await _askBackorder(
        'You have ${provider.unfulfilledItemsCount} unfulfilled item(s).',
      );
      if (skipBackorder == null) return;
    }
    if (!mounted) return;
    await _validateTransfer(skipBackorder: skipBackorder);
  }

  /// Asks what should happen to the missing quantities [reason] names: true to
  /// drop them, false to leave them on a backorder, null to not validate.
  ///
  /// The dialog's outcomes are distinct values: dismissing it with the back
  /// button or a tap outside must mean "go back", never "Validate Anyway".
  Future<bool?> _askBackorder(String reason) async {
    final choice = await showValidationChoiceDialog(
      context,
      title: 'Unfulfilled Items',
      message:
          '$reason\n\n'
          'Do you want to create a backorder for the remaining quantities?',
    );
    if (choice == null || choice == ValidationChoice.cancel) return null;
    return choice != ValidationChoice.createBackorder;
  }

  /// Validates the transfer and closes the screen. [skipBackorder] is the answer
  /// of [_askBackorder], or null when the list showed nothing missing; if Odoo
  /// disagrees, the operator is asked then.
  Future<void> _validateTransfer({required bool? skipBackorder}) async {
    final provider = context.read<CountProvider>();
    final companyId = context.read<CompanyProvider>().selectedCompanyId ?? 1;
    var askAgain = false;

    _setValidating(true);
    try {
      await provider.validatePicking(
        pickingId: _pickingId!,
        companyId: companyId,
        skipBackorder: skipBackorder,
        isBatch: widget.isBatch,
      );

      if (mounted) {
        await HapticsService.success();
        if (!mounted) return;
        CustomSnackbar.showSuccess(
          context,
          skipBackorder == false
              ? 'Picking validated. Backorder created for remaining items.'
              : 'Picking validated successfully',
        );
        await Future.delayed(const Duration(milliseconds: 300));
        if (mounted) {
          _leaving = true;
          Navigator.pop(context, true);
        }
      }
    } on BackorderChoiceNeeded {
      askAgain = true;
    } catch (e) {
      if (mounted) {
        await HapticsService.error();
        await _audioService.playError();
        if (!mounted) return;
        CustomSnackbar.showError(context, validationErrorMessage(e));
      }
    } finally {
      if (!_leaving) _setValidating(false);
    }

    if (!askAgain || !mounted) return;
    final answer = await _askBackorder(
      'Odoo reports quantities that are still missing on this transfer.',
    );
    if (answer == null || !mounted) return;
    await _validateTransfer(skipBackorder: answer);
  }

  /// Validates the inventory count: applies every counted quantity.
  Future<void> _validateCount() async {
    final provider = context.read<CountProvider>();
    final companyId = context.read<CompanyProvider>().selectedCompanyId ?? 1;

    _setValidating(true);
    try {
      await provider.validateAll(companyId: companyId);
      await HapticsService.success();
      if (mounted) {
        CustomSnackbar.showSuccess(context, 'Inventory validated successfully');
      }
    } catch (e) {
      await HapticsService.error();
      if (mounted) {
        CustomSnackbar.showError(
          context,
          validationErrorMessage(e, inventoryCount: true),
        );
      }
    } finally {
      _setValidating(false);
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
              // Covers the black frame while the native camera session starts.
              // Fades away the moment the first frame arrives (isRunning → true).
              ValueListenableBuilder<MobileScannerState>(
                valueListenable: _scannerController!,
                builder: (context, state, child) {
                  if (state.isRunning || state.error != null) {
                    return const SizedBox.shrink();
                  }
                  return const Positioned.fill(
                    child: ColoredBox(
                      color: Colors.black,
                      child: Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            CircularProgressIndicator(color: Colors.white),
                            SizedBox(height: 12),
                            Text(
                              'Starting camera…',
                              style: TextStyle(
                                color: Colors.white70,
                                fontSize: 14,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  );
                },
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
    // Captured here, not re-read inside the callback: every fetch/validate in
    // CountProvider clears `error` on entry, so a re-read after the frame can
    // land on a cleared value and render the message as "null".
    final errorMessage = provider.error;
    // A failed load with nothing to show gets the full error screen, which
    // says the same thing better than a snackbar over a blank list.
    final loadFailed = provider.loadError != null && isEmpty;
    if (errorMessage != null && errorMessage.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        // Consumed on display: the provider is app-wide, so an error left set
        // resurfaces on the next screen that reads it — including after an
        // account switch, under this screen's unrelated "load" wording.
        provider.clearError();
        if (mounted && !loadFailed) {
          CustomSnackbar.showError(
            context,
            readableOdooError(
              errorMessage,
              generic: "Couldn't load the inventory. Please try again.",
            ),
          );
        }
      });
    }

    return PopScope<Object?>(
      // Leaving while the live scanner is on must release the camera before
      // the route actually goes away — see `_disableCamera` — so the pop is
      // held here while the camera is on and re-issued once the camera
      // finishes releasing. This catches every way off this screen: the back
      // arrow, a swipe/hardware back gesture, and the in-code
      // `Navigator.pop` after a "Cancel" scan.
      canPop: !_cameraEnabled,
      onPopInvokedWithResult: (didPop, result) async {
        if (didPop) return;
        await _disableCamera();
        if (context.mounted) Navigator.of(context).pop(result);
      },
      child: FlashOverlay(
        shouldFlash: _shouldFlash,
        child: Scaffold(
          appBar: widget.pickingId == null
              ? null
              : AppBar(
                  title: Text(_pickingName ?? 'Count Inventory'),
                  leading: const AppBackButton(),
                  // Nothing to act on while the page is still loading (shimmer)
                  // or has failed to load — no scan or add button until then.
                  actions:
                      (_bootstrapping ||
                          loadFailed ||
                          (provider.isLoading && isEmpty))
                      ? const <Widget>[]
                      : [
                          if (provider.currentPickingState != "done" &&
                              provider.currentPickingState != "cancel")
                            IconButton(
                              icon: Icon(
                                Icons.qr_code_scanner,
                                size: 24,
                                color:
                                    Theme.of(context).iconTheme.color ??
                                    Colors.black87,
                              ),
                              tooltip: 'Toggle Camera Scanner',
                              onPressed: _toggleCamera,
                            ),
                          // Empty list: the screen's own Add Product button does
                          // this.
                          if (!isEmpty &&
                              provider.currentPickingState != "done" &&
                              provider.currentPickingState != "cancel")
                            IconButton(
                              key: const Key('add-product'),
                              icon: HugeIcon(
                                icon: HugeIcons.strokeRoundedAdd01,
                                size: 24,
                                color:
                                    Theme.of(context).iconTheme.color ??
                                    Colors.black87,
                              ),
                              tooltip: 'Add product',
                              onPressed: (provider.isLoading || _validating)
                                  ? null
                                  : _showAddSheet,
                            ),
                        ],
                ),
          // A transfer: Put in Pack and Validate side by side, fixed to the foot of the
          // screen, staying put while the list scrolls. Only where the list is
          // showing, on an order that can still be validated. (The inventory count
          // has no fixed bar: its Add and Validate end its list.)
          bottomNavigationBar:
              (widget.pickingId != null &&
                  !_bootstrapping &&
                  !loadFailed &&
                  !isEmpty &&
                  provider.currentPickingState != 'done' &&
                  provider.currentPickingState != 'cancel')
              ? CountActionBar(
                  showPutInPack:
                      provider.isPickingMode && provider.isPackingEnabled,
                  canValidate: !provider.isLoading,
                  isValidating: _validating,
                  onValidate: _handleValidation,
                )
              : null,
          // Locked while Validate or Return is running: the transfer is being closed
          // or turned into a return as it stands, and nothing on the screen may
          // change under it.
          body: BusyLock(
            busy: _validating || _returning,
            child: Stack(
              children: [
                Column(
                  children: [
                    // Single scanner instance outside SmoothSwitcher — prevents the
                    // crossfade between empty↔content from briefly putting two
                    // MobileScanner widgets sharing the same controller in the tree,
                    // which would close and reopen the native camera session (the
                    // black flash after the first scan).
                    if (_cameraEnabled &&
                        _scannerController != null &&
                        !(_bootstrapping || provider.isLoading) &&
                        !loadFailed &&
                        provider.currentPickingState != 'done' &&
                        provider.currentPickingState != 'cancel') ...[
                      _buildScannerWidget(scannerHeight),
                      const SizedBox(height: 4),
                    ],
                    Expanded(
                      child: SmoothSwitcher(
                        // Fades between the stages instead of snapping.
                        stage: (_bootstrapping || provider.isLoading)
                            ? 'loading'
                            : (loadFailed
                                  ? 'error'
                                  : (isEmpty ? 'empty' : 'content')),
                        child: (_bootstrapping || provider.isLoading)
                            ? ListShimmer.buildListShimmer(
                                context,
                                itemCount: 10,
                                type: ShimmerType.product,
                              )
                            : loadFailed
                            ? UniversalErrorWidget(
                                error: provider.loadError!,
                                onRetry: _loadItems,
                              )
                            : isEmpty
                            ? provider.currentPickingState == "done"
                                  ? const Center(
                                      child: Text(
                                        "This picking is already Done ",
                                      ),
                                    )
                                  : provider.currentPickingState == "cancel"
                                  ? const Center(
                                      child: Text(
                                        "This picking is already Cancelled ",
                                      ),
                                    )
                                  : provider.isWorking
                                  // The first scan into an empty list: shimmer cards appear
                                  // where products are about to arrive, with a label so it's
                                  // clear something is happening. At least 2 cards are shown
                                  // so it reads as a list being built, not a lone block.
                                  ? ListView(
                                      padding: const EdgeInsets.fromLTRB(
                                        16,
                                        12,
                                        16,
                                        16,
                                      ),
                                      children: [
                                        Row(
                                          children: [
                                            SizedBox(
                                              width: 14,
                                              height: 14,
                                              child: CircularProgressIndicator(
                                                strokeWidth: 2,
                                                valueColor:
                                                    AlwaysStoppedAnimation<
                                                      Color
                                                    >(
                                                      Theme.of(
                                                        context,
                                                      ).colorScheme.primary,
                                                    ),
                                              ),
                                            ),
                                            const SizedBox(width: 8),
                                            Text(
                                              'Processing scan…',
                                              style: Theme.of(context)
                                                  .textTheme
                                                  .bodySmall
                                                  ?.copyWith(
                                                    color: Theme.of(context)
                                                        .colorScheme
                                                        .onSurfaceVariant,
                                                  ),
                                            ),
                                          ],
                                        ),
                                        const SizedBox(height: 12),
                                        PendingCards(
                                          count: provider.pendingCards.clamp(
                                            2,
                                            3,
                                          ),
                                        ),
                                      ],
                                    )
                                  : EmptyInventoryState(
                                      // With the camera on, sit right under it
                                      // rather than floating in the free space.
                                      topAligned:
                                          _cameraEnabled &&
                                          _scannerController != null,
                                    )
                            : provider.currentPickingState != "done"
                            ? CountInventoryListWidget(
                                items: provider.items,
                                pendingCards: provider.pendingCards,
                                // The inventory count: Add above the products, at the
                                // right; Validate after them, full width.
                                header: widget.pickingId == null
                                    ? CountAddButton(
                                        onAdd: _validating
                                            ? null
                                            : _showAddSheet,
                                      )
                                    : null,
                                footer: widget.pickingId == null
                                    ? CountValidateButton(
                                        canValidate: !provider.isLoading,
                                        isValidating: _validating,
                                        onValidate: _handleValidation,
                                      )
                                    : null,
                                onQuantityChanged: (item, val) =>
                                    _saveQuantity(provider, item, val),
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
                                  if (_canReturnPicking)
                                    Padding(
                                      padding: const EdgeInsets.all(20.0),
                                      child: Container(
                                        width: double.infinity,
                                        decoration: BoxDecoration(
                                          color: _returning
                                              ? Colors.black54
                                              : Colors.black,
                                          borderRadius: BorderRadius.circular(
                                            10,
                                          ),
                                        ),
                                        child: TextButton(
                                          key: const Key('return-picking'),
                                          // One return per tap: off while it runs.
                                          onPressed: _returning
                                              ? null
                                              : _returnPicking,
                                          child: _returning
                                              ? const Row(
                                                  mainAxisSize:
                                                      MainAxisSize.min,
                                                  children: [
                                                    SizedBox(
                                                      width: 16,
                                                      height: 16,
                                                      child:
                                                          CircularProgressIndicator(
                                                            strokeWidth: 2,
                                                            color: Colors.white,
                                                          ),
                                                    ),
                                                    SizedBox(width: 10),
                                                    Text(
                                                      'Creating return…',
                                                      style: TextStyle(
                                                        color: Colors.white,
                                                      ),
                                                    ),
                                                  ],
                                                )
                                              : const Text(
                                                  "Return Products",
                                                  style: TextStyle(
                                                    color: Colors.white,
                                                  ),
                                                ),
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                      ),
                    ),
                  ],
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
        ),
      ),
    );
  }
}
