import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:mobile_scanner/mobile_scanner.dart' show MobileScannerController, BarcodeCapture, MobileScanner, DetectionSpeed;
import 'package:mobo_barcode/features/count/model/inventory_item_model.dart';
import 'package:mobo_barcode/features/count/providers/count_provider.dart';
import 'package:mobo_barcode/features/count/widgets/count_inventory_list_widget.dart';
import 'package:mobo_barcode/features/operations/pages/scrap_page.dart';
import 'package:mobo_barcode/features/operations/widgets/manufacture_bottom_sheet.dart';
import 'package:mobo_barcode/shared/widgets/flash_overlay.dart';
import 'package:provider/provider.dart';

import '../../../app/home_scaffold.dart';
import '../../../core/services/audio_feedback_service.dart';
import '../../../core/services/haptics_service.dart';
import '../../../shared/helper/helper_method.dart';
import '../../../shared/widgets/loaders/list_shimmer.dart';
import '../../../shared/widgets/snackbars/custom_snackbar.dart';
import '../../company/providers/company_provider.dart';
import '../../count/widgets/empty_inventory_state.dart';
import '../../count/widgets/qr_painter.dart';
import '../models/manufacturingItem.dart';
import '../services/operations_service.dart';
import '../widgets/EmptyManufacturState.dart';
import '../widgets/count_manufacturing_list_widget.dart';

/// Detail screen for a manufacturing order, supporting barcode scanning to record component consumption and output.
class ManufactureScreen extends StatefulWidget {
  final int? moId;
  final int pickingTypeId;
  final String pickingState;
  const ManufactureScreen({super.key,  this.moId,required this.pickingTypeId,required this.pickingState});

  @override
  State<ManufactureScreen> createState() => _ManufactureScreenState();
}

class _ManufactureScreenState extends State<ManufactureScreen>with WidgetsBindingObserver, SingleTickerProviderStateMixin {
  MobileScannerController? _scannerController;
  bool _cameraEnabled = false;
  bool _shouldFlash = false;
  final AudioFeedbackService _audioService = AudioFeedbackService();

  late AnimationController _animationController;

  @override
  void initState() {
    super.initState();

    WidgetsBinding.instance.addObserver(this);

    _animationController = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 2),
    )..repeat(reverse: true);

    if (widget.moId != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        context.read<CountProvider>().load(widget.moId!);
      });
    } else {
    }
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


  Future<void> _handleValidation() async {
    final provider = context.read<CountProvider>();
    final companyId = context.read<CompanyProvider>().selectedCompanyId ?? 1;
    try{
      if(widget.moId ==null){
        CustomSnackbar.showError(context, "Please ensure the MO is created");
        return;
      }
      final result =await OperationsService().produceAction(widget.moId!);
      if(result) {
        CustomSnackbar.showSuccess(context, "Successfully validated");
        Navigator.pop(context);
      }
    }catch(e){

      CustomSnackbar.showError(context, cleanedError(e.toString()));

    }
  }


  void _scan(BarcodeCapture capture) async {
    final companyId = context.read<CompanyProvider>().selectedCompanyId ?? 1;
    final provider = context.read<CountProvider>();
    final barcodes = capture.barcodes;
    if (barcodes.isEmpty) return;
    final barcode = barcodes.first.rawValue;
    if (barcode == null || barcode.isEmpty) return;
    await HapticsService.vibrateScan();
    final result = await provider.scanBarcode(
      isManufacture: true,
      pickingId: widget.moId??0,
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

      if(result['message'] == "validation"){
        _toggleCamera();
        _handleValidation();
        return;
      }
      if(result['reason']=="main_menu"){
        _toggleCamera();
        Navigator.pushAndRemoveUntil(
          context,
          MaterialPageRoute(builder: (context) => HomeScaffold()),
              (Route<dynamic> route) => false,
        );
        return;
      }

      if(result["reason"]=="scrap"){

        if(widget.moId ==null){
          CustomSnackbar.showError(context, "No scrapping found at this stage");
          return;
        }


        final ids = provider.items
            .where((it) => it.productId != null)
            .map((it) => it.productId!)
            .toSet()
            .toList();

        
        Navigator.pushReplacement(context, MaterialPageRoute(builder: (_)=>ScrapPage(id: widget.moId!,productid: ids,)));
        return;

      }
      if(result['reason']=="Cancel"){
        Navigator.pop(context);
        CustomSnackbar.showSuccess(context, result['message']);
        return;
      }
      CustomSnackbar.showSuccess(context, result['message']);
      await provider.load(
         widget.moId!,
      );

    } else {
      await _audioService.playError();
      await HapticsService.error();
      CustomSnackbar.showError(context, result['message']);
    }
  }

  Future<void> _initializeAudio() async {
    await _audioService.initialize();
  }


  @override
  Widget build(BuildContext context) {
    final provider = context.watch<CountProvider>();
    final theme = Theme.of(context);
    final isEmpty = provider.components.isEmpty;
    final size = MediaQuery.of(context).size;
    final double scanAreaSize = size.width * 0.35;
    final double left = ((size.width - scanAreaSize) / 2)-100;
    final double top = MediaQuery.of(context).padding.top + 20;
    final Rect scanRect = Rect.fromLTWH(left, top, size.width*0.84, scanAreaSize);


    return FlashOverlay(
      shouldFlash: _shouldFlash,
      child: Scaffold(
        appBar: AppBar(title: const Text("Manufacturing"),
          leading: IconButton(
            icon: const Icon(Icons.arrow_back_ios, size: 20),
            onPressed: () => Navigator.pop(context),
          ),
          actions: [
          if(widget.pickingState !="done" && widget.moId !=null)  IconButton(
              icon: Icon(
                _cameraEnabled ? Icons.videocam : Icons.videocam_off,
                color: _cameraEnabled ? Colors.green : null,
              ),
              tooltip: 'Toggle Camera Scanner',
              onPressed: _toggleCamera,
            ),

          ],
        ),

        body: Stack(
          children: [
           provider.isLoading?ListShimmer.buildListShimmer(
             context,
             itemCount: 10,
             type: ShimmerType.product,
           ):widget.moId == null ?Column(
             mainAxisAlignment: MainAxisAlignment.center,

             children: [
               if (_cameraEnabled && _scannerController != null)
                 Container(
                   height: 200,
                   color: Colors.black,
                   child: MobileScanner(
                     controller: _scannerController!,
                     onDetect: _scan,
                   ),
                 ),


               if(provider.currentPickingState!="done"||provider.currentPickingState!="cancel")
                  Center(child: EmptyManufactureState(moid: widget.moId,pickingTypeId: widget.pickingTypeId,))else if(provider.currentPickingState=="done" ) const Center(child: Text("This picking is already Done "),)else if (widget.pickingState=="cancel" ) const Center(child: Text("This picking is already Cancelled "),)
             ],
           ):Column(
             children: [
               if (_cameraEnabled && _scannerController != null)
                 Container(
                   height: 250,
                   color: Colors.black,
                   child: Stack(
                     children: [
                       MobileScanner(
                         controller: _scannerController!,
                         onDetect: _scan,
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
                       Positioned(
                         top: 10,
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

                     ],
                   ),
                 ),
                if (provider.producingProd!=null&&widget.moId!=null)
                      _producing(provider.producingProd!,theme),
              widget.pickingState =="cancel"?Expanded(child:Center(child: Text("This picking is already Cancelled "))):
              Expanded(
                 child: CountManufacturingListWidget(
                   pickingState: widget.pickingState,
                   moid: widget.moId!,
                   pickingTypeId: widget.pickingTypeId,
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


          ],
        )
      ),
    );
  }

  Widget _producing(InventoryItem item,ThemeData theme) {
    return Padding(
      padding: const EdgeInsets.all(20.0),
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color:Colors.grey.shade100, width: 1),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.05),
               blurRadius: 10,
              offset: const Offset(0, 4),
            ),
          ],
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
                        color: Colors.grey.shade200,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: () {
                        if (item.image == null) {
                          return Icon(
                            Icons.inventory_2_outlined,
                            color: Colors.grey.shade400,
                          );
                        }
                        try {
                          return ClipRRect(
                            borderRadius: BorderRadius.circular(12),
                            child: Image.memory(
                              base64.decode(item.image!),
                              fit: BoxFit.cover,
                              errorBuilder: (context, error, stackTrace) => Icon(
                                Icons.broken_image_outlined,
                                color: Colors.grey.shade400,
                              ),
                            ),
                          );
                        } catch (e) {
                          return Icon(
                            Icons.broken_image_outlined,
                            color: Colors.grey.shade400,
                          );
                        }
                      }(),
                    ),
                    if (item.isFulfilled)
                      Positioned(
                        top: 0,
                        right: 0,
                        child: Container(
                          padding: const EdgeInsets.all(4),
                          decoration: const BoxDecoration(
                            color: Colors.green,
                            shape: BoxShape.circle,
                          ),
                          child: const Icon(
                            Icons.check,
                            color: Colors.white,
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
                                color: theme.primaryColor,
                                fontWeight: FontWeight.bold,
                                fontSize: 16,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          InkWell(
                            onTap: () async {
                              showModalBottomSheet(
                                context: context,
                                isScrollControlled: true,
                                backgroundColor: Colors.transparent,
                                builder: (ctx) => ManufactureBottomSheet(
                                  pickingTypeid: widget.pickingTypeId,
                                  editItem:context.read<CountProvider>().producingProd,
                                  pickingId:widget.moId!,
                                  isPickingMode: false,
                                ),
                              );

                            },
                            child: Icon(
                              Icons.edit_outlined,
                              size: 20,
                              color: Colors.grey.shade400,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text(
                        "Producing..",
                        style: TextStyle(
                          color: Colors.grey.shade600,
                          fontSize: 13,
                        ),
                      ),

                      if (item.lotName != null && item.lotName!.isNotEmpty) ...[
                        const SizedBox(height: 4),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: theme.primaryColor.withOpacity(0.1),
                            borderRadius: BorderRadius.circular(4),
                          ),
                          child: Text(
                            'Lot/Serial: ${item.lotName}',
                            style: TextStyle(
                              color: theme.primaryColor,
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
                                          text: '${item.scannedQuantity.toInt()}',
                                          style: TextStyle(
                                            color: Colors.black,
                                            fontWeight: FontWeight.bold,
                                            fontSize: 16,
                                          ),
                                        ),
                                        TextSpan(
                                          text: '/${item.demandQuantity.toInt()}',
                                          style: TextStyle(
                                            color: Colors.grey.shade600,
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
                                      color: Colors.green,
                                      size: 18,
                                    ),
                                ],
                              ),
                              const SizedBox(height: 4),
                            ],
                          ),

                        ],
                      ),
                      if(item.packagesName != null)...[
                        SizedBox(height: 8,),
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            HugeIcon(icon: HugeIcons.strokeRoundedDeliveryBox02,size: 15,),
                            SizedBox(width: 10,),
                            Expanded(
                              child: Text(item.packagesName!, style: TextStyle(
                                color: Colors.grey.shade600,
                                fontSize: 10,
                              ),),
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
    );
  }

  Widget _buildStepperButton({
    required IconData icon,
    required VoidCallback? onTap,
    bool disabled = false,
  }) {
    return InkWell(
      onTap: disabled ? null : onTap,
      child: Padding(
        padding: const EdgeInsets.all(8.0),
        child: Icon(
          icon,
          size: 16,
          color: disabled ? Colors.grey.shade300 : Colors.black87,
        ),
      ),
    );
  }
}