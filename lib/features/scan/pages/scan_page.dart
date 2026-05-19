
import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:mobo_barcode/core/services/odoo_session_manager.dart';
import 'package:mobo_barcode/features/product_listing/pages/product_listing_page.dart';
import 'package:mobo_barcode/shared/widgets/snackbars/custom_snackbar.dart';
import 'package:provider/provider.dart';
import '../../count/pages/count_inventory_page.dart';
import '../../operations/models/picking_type_model.dart';
import '../../operations/pages/operation_pickings_page.dart';
import '../../operations/providers/operation_pickings_provider.dart';
import '../widgets/scan_overlay.dart';

/// Full-screen barcode scanner page that routes a scanned code to the appropriate feature (product, picking, or inventory).
class ScanPage extends StatefulWidget {
  final bool isProduct;
  const ScanPage({super.key,this.isProduct= false});

  @override
  State<ScanPage> createState() => _ScanPageState();
}

class _ScanPageState extends State<ScanPage>
    with WidgetsBindingObserver, SingleTickerProviderStateMixin{
  final MobileScannerController controller = MobileScannerController();
  bool _isScanned = false;
  late AnimationController _animationController;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _animationController = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 2),
    )..repeat(reverse: true);
  }
  Future<void> _resetScanner() async {
    _isScanned = false;

    await Future.delayed(const Duration(milliseconds: 300));

    if (mounted) {
      await controller.start();
    }
  }

  void _allowRescan() {
    Future.delayed(const Duration(milliseconds: 800), () {
      _isScanned = false;
    });
  }
  
  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    controller.dispose();
    _animationController.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) {
      controller.stop();
    } else if (state == AppLifecycleState.resumed) {
      controller.start();
    }
  }

  void _onDetect(BarcodeCapture capture)async {
    if (_isScanned) return;
    final List<Barcode> barcodes = capture.barcodes;
    for (final barcode in barcodes) {
      if (barcode.rawValue != null) {
        _isScanned = true;
        CustomSnackbar.showInfo(context, "scanned==>${barcode.rawValue}");
     if(widget.isProduct) {Navigator.pop(context, barcode.rawValue);
     return;
     }
     else {

       try {
         final scanResponse = await OdooSessionManager.safeCallRPC(
           "/stock_barcode/scan_from_main_menu",
           "call",
           {
             "barcode": barcode.rawValue,
           },
         );

         final result = scanResponse['result'] ?? scanResponse;

         final action = result?['action'];

         if (action == null) {
           CustomSnackbar.showError(context, result["warning"]);
           _allowRescan();
           return;
         }


         if (action['type'] == 'ir.actions.client' &&
             action['tag'] == 'stock_barcode_client_action') {

           final pickingId = action['context']?['active_id'];
           final resmodel =action["res_model"];

           final dataResponse = await OdooSessionManager.safeCallRPC(
             "/stock_barcode/get_barcode_data",
             "call",
             {
               "model": "stock.picking",
               "res_id": pickingId,
             },
           );


           final data = dataResponse['data']['records']['stock.picking'][0];

           final name = data?['name'] ?? "Operation";

           CustomSnackbar.showInfo(context, " Picking ID ==> $pickingId");


           await controller.stop();

           await Navigator.of(context).push(
             MaterialPageRoute(
               builder: (context) => CountInventoryPage(
                 pickingId:pickingId,
                 pickingName: resmodel == "stock.picking.batch" ?result[0]["display_name"]:name,
               ),
             ),
           );

           _resetScanner();
           return;
           
         }


         if (action['type'] == 'ir.actions.act_window' &&
             action['res_model'] == 'stock.quant') {

           final domain = action['domain'];

           int? productId;

           for (var condition in domain) {
             if (condition[0] == 'product_id') {
               productId = condition[2];
             }
           }
           CustomSnackbar.showInfo(context, "product to stock id ==> $productId");


           await controller.stop();

           if(productId != null){
           await Navigator.of(context).push(
             MaterialPageRoute(
               builder: (context) => ProductListingPage(
                 id: productId!,
               ),
             ),
           );
           }

           _resetScanner();
           return;

         }


         CustomSnackbar.showError(context, "Unknown barcode ");
         _allowRescan();

       } catch (e) {
         CustomSnackbar.showError(context, "Scan failed ");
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
        children: [
          MobileScanner(
            controller: controller,
            onDetect: _onDetect,
            fit: BoxFit.cover,
            scanWindow: scanRect,
          ),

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
            bottom: 0,
            left: 0,
            right: 0,
            child: Container(
              padding: const EdgeInsets.fromLTRB(24, 24, 24, 32),
              decoration: BoxDecoration(
                color: Colors.white.withOpacity(0.95),
                borderRadius: const BorderRadius.vertical(
                  top: Radius.circular(32),
                ),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withOpacity(0.1),
                    blurRadius: 20,
                    offset: const Offset(0, -5),
                  ),
                ],
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _buildInstructionItem(
                    icon: Icons.inventory_2_outlined,
                    text: 'Scan A Product Or Its Packaging To Locate It',
                    boldText: 'Product',
                  ),
                  _buildInstructionItem(
                    icon: Icons.local_shipping_outlined,
                    text: 'Can A Tracking Number To Find A Transfer',
                    boldText: 'Tracking Number',
                  ),
                  _buildInstructionItem(
                    icon: Icons.settings_outlined,
                    text: 'Scan An Operation Type To Start It',
                    boldText: 'Operation Type',
                  ),
                  _buildInstructionItem(
                    icon: Icons.assignment_outlined,
                    text: 'Scan A Picking To Open It',
                    boldText: 'Picking',
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildInstructionItem({
    required IconData icon,
    required String text,
    required String boldText,
  }) {
    final parts = text.split(boldText);
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: const Color(0xFFFFEBEB),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Icon(icon, color: const Color(0xFFB71C1C), size: 20),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: RichText(
              text: TextSpan(
                style: const TextStyle(
                  color: Color(0xFF444444),
                  fontSize: 14,
                  height: 1.3,
                ),
                children: [
                  TextSpan(text: parts[0]),
                  TextSpan(
                    text: boldText,
                    style: const TextStyle(
                      fontWeight: FontWeight.bold,
                      color: Colors.black,
                    ),
                  ),
                  if (parts.length > 1) TextSpan(text: parts[1]),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
