import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:mobo_barcode/core/odoo/odoo_compat.dart';
import 'package:mobo_barcode/core/services/odoo_session_manager.dart';
import 'package:mobo_barcode/core/services/scanner_camera_lock.dart';
import 'package:mobo_barcode/features/lot_detail/pages/lot_detail_page.dart';
import 'package:mobo_barcode/features/package_detail/pages/package_detail_page.dart';
import 'package:mobo_barcode/features/product_listing/pages/product_listing_page.dart';
import 'package:mobo_barcode/shared/helper/barcode_capture_utils.dart';
import 'package:mobo_barcode/core/exceptions/readable_error.dart';
import 'package:mobo_barcode/shared/widgets/errors/scanner_error_view.dart';
import 'package:mobo_barcode/shared/widgets/snackbars/custom_snackbar.dart';
import '../../count/pages/count_inventory_page.dart';
import '../../operations/pages/manufacture_detailed.dart';
import '../services/main_menu_scan_service.dart';
import '../widgets/scan_hints.dart';
import '../widgets/scan_overlay.dart';

/// Full-screen barcode scanner page that routes a scanned code to the appropriate feature (product, picking, or inventory).
class ScanPage extends StatefulWidget {
  final bool isProduct;
  const ScanPage({super.key, this.isProduct = false});

  @override
  State<ScanPage> createState() => _ScanPageState();
}

class _ScanPageState extends State<ScanPage>
    with WidgetsBindingObserver, SingleTickerProviderStateMixin {
  /// A platform-level cooldown so the camera does not fire onDetect again for
  /// the same barcode while the async scan is in flight. The Dart-level
  /// _isScanned flag is still the primary guard; this is defence-in-depth
  /// and prevents unnecessary processing when the flag resets between frames.
  final MobileScannerController controller = MobileScannerController(
    detectionSpeed: DetectionSpeed.normal,
    detectionTimeoutMs: 1000,
  );
  bool _isScanned = false;
  late AnimationController _animationController;

  /// This page's claim on the app-wide camera (see [ScannerCameraLock]).
  late final ScannerCameraOwner _cameraOwner = ScannerCameraOwner(
    'ScanPage',
    _releaseCamera,
  );

  /// Whether the camera preview is in the widget tree.
  ///
  /// Held back until the lock is taken, and dropped again while another
  /// screen holds the camera, because the `MobileScanner` widget starts the
  /// camera from its own `initState` — building it *is* the start.
  bool _cameraReady = false;
  bool _disposed = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _animationController = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 2),
    )..repeat(reverse: true);
    _armAlreadyRunningRetry();
    /// After the first frame, so [_isCurrentRoute] has a route to look up.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _safeSetCamera(true);
    });
  }

  /// Whether this page is the route on screen right now.
  ///
  /// `ScanPage` stays mounted (and keeps observing app lifecycle events)
  /// while it sits hidden underneath a pushed route such as
  /// [CountInventoryPage]. Without this check, backgrounding and
  /// foregrounding the app while that page's own camera is active makes this
  /// page's `didChangeAppLifecycleState` restart its camera too, and the two
  /// controllers then fight over the single native camera session mobile_scanner
  /// shares across the whole app — surfacing as an intermittent "already
  /// running" exception with no visible camera to blame it on.
  bool get _isCurrentRoute => ModalRoute.of(context)?.isCurrent ?? true;

  /// Starts or stops [controller].
  ///
  /// Starting always goes through [ScannerCameraLock] first, so a screen that
  /// left its own camera on — the count or manufacture screen, whose Add
  /// Product sheet pushes this page while their scanner is still live, or the
  /// tab this page shares with them — has actually released the single native
  /// camera session mobile_scanner uses app-wide before anything starts here.
  /// Starting into a camera that another screen still holds is what produced
  /// the package's own red error screen ("The MobileScannerController is
  /// already running...").
  ///
  /// `stop()` genuinely can throw when it races another stop, which the
  /// try/catch below absorbs.
  Future<void> _safeSetCamera(bool running) async {
    if (!running) {
      try {
        await controller.stop();
      } on MobileScannerException {
        /// Already stopped by another call — nothing left to do.
      }
      return;
    }

    await ScannerCameraLock.acquire(_cameraOwner);
    if (!mounted || !_isCurrentRoute) return;

    if (!_cameraReady) {
      /// The preview is out of the tree (first build, or it was taken down
      /// while another screen held the camera). Putting it back starts the
      /// camera through the widget's own `initState`; calling `start()` here
      /// as well would race that, and the loser's "already running" error
      /// would then sit on screen over a camera that is actually running.
      setState(() => _cameraReady = true);
      return;
    }

    await controller.start();
  }

  /// Hands the camera to another screen that is taking the lock.
  Future<void> _releaseCamera() async {
    await _safeSetCamera(false);
    if (!_disposed && mounted) {
      setState(() => _cameraReady = false);
    }
  }

  /// Retries `start()` when the camera reports "already running".
  ///
  /// `MobileScannerController.start()` does not throw that — it catches it
  /// internally and stores it as `controller.value.error`, which the preview
  /// renders instead of the camera. The lock above waits for the previous
  /// screen's `stop()`, but the native session can take slightly longer to
  /// actually release than that call's Future does, so a start can still lose
  /// the race; retrying a few times rides out that gap.
  void _armAlreadyRunningRetry() {
    var attempts = 0;
    controller.addListener(() {
      final error = controller.value.error;
      if (error == null) {
        attempts = 0;
        return;
      }
      if (error.errorCode !=
              MobileScannerErrorCode.controllerAlreadyInitialized ||
          attempts >= 4) {
        return;
      }
      attempts++;
      Future.delayed(Duration(milliseconds: 250 * attempts), () {
        if (!mounted || !_isCurrentRoute || !_cameraReady) return;
        if (controller.value.isRunning) {
          /// Running, but with the failed start's error still attached — which
          /// keeps the error view up over a working camera. `copyWith()` drops
          /// the error and leaves the rest of the state alone.
          controller.value = controller.value.copyWith();
          return;
        }
        controller.start();
      });
    });
  }

  Future<void> _resetScanner() async {
    _isScanned = false;

    await Future.delayed(const Duration(milliseconds: 300));

    if (mounted && _isCurrentRoute) {
      await _safeSetCamera(true);
    }
  }

  void _allowRescan() {
    Future.delayed(const Duration(milliseconds: 800), () {
      _isScanned = false;
    });
  }

  @override
  void dispose() {
    _disposed = true;
    WidgetsBinding.instance.removeObserver(this);
    /// Not `controller.dispose()` directly: the lock holds this page's claim
    /// until the native camera is really gone, so whichever screen scans next
    /// waits for the teardown instead of starting into it — and the teardown
    /// is skipped altogether once another screen has already taken over, since
    /// disposing reaches the same shared native session it is now using.
    ScannerCameraLock.disposeOwner(_cameraOwner, controller);
    _animationController.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!_isCurrentRoute) return;
    if (state == AppLifecycleState.paused) {
      _safeSetCamera(false);
    } else if (state == AppLifecycleState.resumed) {
      _safeSetCamera(true);
    }
  }

  final BarcodeRepeatFilter _repeatFilter = BarcodeRepeatFilter();

  void _onDetect(BarcodeCapture capture) async {
    /// Run the filter before the in-flight guard so a code held in front of the
    /// camera keeps refreshing its "last seen" time while a scan is processing.
    final List<String> values = _repeatFilter.accept(
      uniqueBarcodeValues(capture),
    );
    if (_isScanned) return;

    for (final value in values) {
      if (value.isEmpty) continue;
      {
        _isScanned = true;
        if (widget.isProduct) {
          Navigator.pop(context, value);
          return;
        } else {
          try {
            /// Enterprise `stock_barcode` decides what a main-menu scan opens
            /// on the server; without it the same decision is made here, and
            /// comes back in the same shape.
            final compat = await OdooCompat.current();

            var scanResponse = compat.hasStockBarcode
                ? await OdooSessionManager.safeCallRPC(
                    "/stock_barcode/scan_from_main_menu",
                    "call",
                    {"barcode": value},
                  )
                : await MainMenuScanService.resolve(value);
            /// Whether this app, not the server, decided what the scan opens.
            var answeredLocally = !compat.hasStockBarcode;

            if (!mounted) return;

            var result = scanResponse is Map
                ? (scanResponse['result'] ?? scanResponse)
                : scanResponse;

            var action = result is Map ? result['action'] : null;

            /// The server found nothing. Its answer is only as good as what it
            /// can see: `/stock_barcode/scan_from_main_menu` searches under the
            /// user's default company rather than the one selected in the app,
            /// and opens a batch transfer only when the batch barcode module is
            /// installed (Odoo 16 to 19). The same search made here, in the
            /// selected company, is asked before giving up — and when it finds
            /// nothing either, the server's own warning (which can be a
            /// specific one, such as a contact with no pending transfer) is
            /// what the operator sees.
            if (action == null && compat.hasStockBarcode) {
              try {
                final local = await MainMenuScanService.resolve(value);
                if (local['action'] != null) {
                  scanResponse = local;
                  result = local;
                  action = local['action'];
                  answeredLocally = true;
                }
              } catch (_) {
                /// Keeps the server's answer.
              }
              if (!mounted) return;
            }

            if (action == null) {
              final warningMsg =
                  (result is Map ? result["warning"] : null)?.toString() ??
                  "Barcode not found";
              CustomSnackbar.showError(context, warningMsg);
              _allowRescan();
              return;
            }

            /// A manufacturing order, or the barcode of a manufacturing operation
            /// (which starts a new one). Odoo answers with the same client action
            /// as for a transfer, only naming `mrp.production`, so it is told
            /// apart here: read as a transfer, the order's id opened whichever
            /// transfer has that number, and the operation — which carries no id —
            /// opened the inventory count.
            if (action['type'] == 'ir.actions.client' &&
                action['tag'] == 'stock_barcode_client_action' &&
                action['res_model'] == 'mrp.production') {
              final target = MainMenuScanService.productionTarget(
                Map<dynamic, dynamic>.from(action as Map),
              );
              final order = target.orderId == null
                  ? null
                  : await MainMenuScanService.productionOf(target.orderId!);
              if (!mounted) return;

              final pickingTypeId =
                  order?.pickingTypeId ?? target.pickingTypeId;
              if (pickingTypeId == null ||
                  (target.orderId != null && order == null)) {
                CustomSnackbar.showError(
                  context,
                  "This manufacturing order could not be opened",
                );
                _allowRescan();
                return;
              }

              await _safeSetCamera(false);

              if (mounted) {
                await Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (context) => ManufactureScreen(
                      moId: target.orderId,
                      moName: order?.name,
                      pickingTypeId: pickingTypeId,
                      pickingState: order?.state ?? '',
                    ),
                  ),
                );
              }

              _resetScanner();
              return;
            }

            if (action['type'] == 'ir.actions.client' &&
                action['tag'] == 'stock_barcode_client_action') {
              final pickingIdRaw = action['context']?['active_id'];
              final pickingId = pickingIdRaw is int
                  ? pickingIdRaw
                  : int.tryParse(pickingIdRaw?.toString() ?? '');
              final resmodel = action["res_model"];
              /// A batch transfer barcode reaches this same action shape —
              /// `stock_barcode_picking_batch` returns
              /// res_model: 'stock.picking.batch' instead of 'stock.picking'.
              final isBatch = resmodel == 'stock.picking.batch';

              String name = "Operation";

              try {
                final modelToQuery = (resmodel is String && resmodel.isNotEmpty)
                    ? resmodel
                    : "stock.picking";

                if (answeredLocally) {
                  if (pickingId != null) {
                    name =
                        await MainMenuScanService.recordName(
                          modelToQuery,
                          pickingId,
                        ) ??
                        name;
                  }
                } else {
                  final dataResponse = await OdooSessionManager.safeCallRPC(
                    "/stock_barcode/get_barcode_data",
                    "call",
                    {"model": modelToQuery, "res_id": pickingId},
                  );

                  final records = dataResponse?['data']?['records'];
                  if (records is Map) {
                    final list =
                        records[modelToQuery] ?? records['stock.picking'];
                    if (list is List && list.isNotEmpty && list[0] is Map) {
                      final rec = list[0] as Map;
                      name =
                          rec['display_name']?.toString() ??
                          rec['name']?.toString() ??
                          "Operation";
                    }
                  }
                }
              } catch (_) {
                /// fallback to default name if fetching details fails
              }

              if (name == "Operation" &&
                  result is List &&
                  result.isNotEmpty &&
                  result[0] is Map) {
                name =
                    result[0]['display_name']?.toString() ??
                    result[0]['name']?.toString() ??
                    "Operation";
              } else if (name == "Operation" &&
                  result is Map &&
                  result.containsKey('display_name')) {
                name = result['display_name']?.toString() ?? "Operation";
              }

              await _safeSetCamera(false);

              if (mounted) {
                await Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (context) => CountInventoryPage(
                      pickingId: pickingId,
                      pickingName: name,
                      isBatch: isBatch,
                    ),
                  ),
                );
              }

              _resetScanner();
              return;
            }

            if (action['type'] == 'ir.actions.act_window' &&
                action['res_model'] == 'stock.quant') {
              final domain = action['domain'];

              int? productId;

              if (domain is List) {
                for (var condition in domain) {
                  if (condition is List &&
                      condition.length >= 3 &&
                      condition[0] == 'product_id') {
                    final val = condition[2];
                    if (val is int) {
                      productId = val;
                    } else if (val is List && val.isNotEmpty && val[0] is int) {
                      productId = val[0];
                    }
                  }
                }
              }

              /// Odoo 17's `stock_barcode` answers a lot scan with the lot's
              /// stock lines: a quant list filtered by `lot_id`, not by product.
              LotScope? lot;
              if (productId == null) {
                lot = await MainMenuScanService.lotScopeOfAction(
                  Map<dynamic, dynamic>.from(action as Map),
                );
                productId = lot?.productId;
                if (!mounted) return;
              }

              if (productId == null) {
                if (mounted) {
                  CustomSnackbar.showError(
                    context,
                    "Product barcode found but could not identify the product",
                  );
                }
                _allowRescan();
                return;
              }

              await _safeSetCamera(false);

              if (mounted) {
                await Navigator.of(context).push(
                  MaterialPageRoute(
                    /// A lot scan is the lot's details, as in Odoo 18 and later;
                    /// its stock lines are one tap away from there.
                    builder: (context) => lot != null
                        ? LotDetailPage(lotId: lot.lotId, lotName: lot.name)
                        : ProductListingPage(id: productId!),
                  ),
                );
              }

              _resetScanner();
              return;
            }

            /// A lot (batch) barcode: Odoo opens the lot's own form, so this
            /// opens the lot's details — the lot, its product, quantity,
            /// location and transfers.
            if (action['type'] == 'ir.actions.act_window' &&
                action['res_model'] == 'stock.lot') {
              final lot = await MainMenuScanService.lotScopeOfAction(
                Map<dynamic, dynamic>.from(action as Map),
              );

              if (!mounted) return;
              if (lot == null) {
                CustomSnackbar.showError(
                  context,
                  "This lot could not be opened",
                );
                _allowRescan();
                return;
              }

              await _safeSetCamera(false);

              if (mounted) {
                await Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (context) =>
                        LotDetailPage(lotId: lot.lotId, lotName: lot.name),
                  ),
                );
              }

              _resetScanner();
              return;
            }

            /// A package barcode: Odoo opens the package's own form, so this
            /// opens the package's details — its type, location, content and
            /// transfers.
            if (action['type'] == 'ir.actions.act_window' &&
                MainMenuScanService.isPackageModel(action['res_model'])) {
              final packageId = MainMenuScanService.packageIdOfAction(
                Map<dynamic, dynamic>.from(action as Map),
              );
              if (packageId != null) {
                await _safeSetCamera(false);

                if (mounted) {
                  await Navigator.of(context).push(
                    MaterialPageRoute(
                      /// No name passed: the action does not carry it, and the
                      /// scan may be a GS1 label rather than the package's name.
                      builder: (context) =>
                          PackageDetailPage(packageId: packageId),
                    ),
                  );
                }

                _resetScanner();
                return;
              }
            }

            /// The server knew the barcode but answered with something this app
            /// has no screen for (an Odoo 20 contact): say what.
            if (mounted) {
              CustomSnackbar.showError(
                context,
                MainMenuScanService.unsupportedActionMessage(
                  Map<dynamic, dynamic>.from(action as Map),
                  value,
                ),
              );
            }
            _allowRescan();
          } catch (e) {
            /// The server's own sentence, whole, when it wrote one for people
            /// (an access refusal, a UserError); plain words otherwise — never
            /// the raw error map.
            if (mounted) {
              CustomSnackbar.showError(
                context,
                readableOdooError(
                  e,
                  generic: "Couldn't read this barcode. Please try again.",
                  noPermission:
                      "You don't have permission to scan this. Ask your "
                      'administrator to give you access to Inventory.',
                ),
              );
            }
            _allowRescan();
          }

          break;
        }
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.of(context).size;
    final double scanAreaSize = size.width * 0.65;
    final double left = (size.width - scanAreaSize) / 2;
    final double top = MediaQuery.of(context).padding.top + 80;
    final Rect scanRect = Rect.fromLTWH(left, top, scanAreaSize, scanAreaSize);

    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        clipBehavior: Clip.none,
        children: [
          /// Positioned.fill so the screen sizes the Stack, not the scanner:
          /// until the camera is allowed the scanner lays out at zero size,
          /// which collapsed the Stack and squeezed the title and hints panel.
          if (_cameraReady)
            Positioned.fill(
              child: MobileScanner(
                controller: controller,
                onDetect: _onDetect,
                fit: BoxFit.cover,
                scanWindow: scanRect,
                errorBuilder: (context, error) => ScannerErrorView(
                  error: error,
                  window: scanRect,
                  onRetry: () => _safeSetCamera(true),
                ),
              ),
            )
          else
            const Positioned.fill(child: ColoredBox(color: Colors.black)),

          Positioned.fill(
            child: AnimatedBuilder(
              animation: _animationController,
              builder: (context, child) {
                return CustomPaint(
                  size: Size.infinite,
                  painter: ScannerOverlayPainter(
                    scanLinePosition: _animationController.value,
                    scanRect: scanRect,
                  ),
                );
              },
            ),
          ),

          Positioned(
            top: MediaQuery.of(context).padding.top + 20,
            left: 0,
            right: 0,
            child: const Center(
              child: Text(
                'Scan QR Code',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 18,
                  fontWeight: FontWeight.bold,
                  letterSpacing: 0.5,
                ),
              ),
            ),
          ),

          Positioned(
            /// Runs 32px under the bottom bar so its rounded top corners sit on
            /// the panel, not on the page background — otherwise the panel's
            /// bottom edge shows as a line across the corners.
            bottom: -32,
            left: 0,
            right: 0,
            /// Opened only to pick a product (the transfer line sheet, scrap):
            /// the other kinds of barcode do nothing there, so they are not listed.
            child: ScanHints(productOnly: widget.isProduct),
          ),
        ],
      ),
    );
  }
}
