import 'package:flutter/material.dart';
import 'package:flutter_typeahead/flutter_typeahead.dart';
import 'package:mobo_barcode/features/operations/services/operations_service.dart';
import 'package:mobo_barcode/shared/helper/helper_method.dart';
import 'package:mobo_barcode/shared/widgets/snackbars/custom_snackbar.dart';

import '../../../core/const/app_colors.dart';
import '../../../core/const/app_colors.dart' as theme;
import '../../../core/services/odoo_session_manager.dart';

/// Page for recording a scrap move, allowing the user to select a product, quantity, and destination location.
class ScrapPage extends StatefulWidget {
  final int id;
  final List<int> productid;

  const ScrapPage({super.key, required this.id,required this.productid});

  @override
  State<ScrapPage> createState() => _ScrapPageState();
}

class _ScrapPageState extends State<ScrapPage> {
  int _quantity = 1;
  bool _replenish = false;
  int? selectedProductId ;
  int? selectedFromId;
  int? selectedToId;
  @override
  void initState() {
    super.initState();

    _fromLocationController.addListener(() => setState(() {}));
    _toLocationController.addListener(() => setState(() {}));
  }
  final TextEditingController _productController = TextEditingController();
  final TextEditingController _fromLocationController = TextEditingController();
  final TextEditingController _toLocationController = TextEditingController();


  Future<List<Map<String, dynamic>>> _getLocations(String query) async {
    try{
      final location = await OperationsService().fetchLocations(query) ;
      return location;
    } catch(e){

      return [];

    }
  }
  Future<List<Map<String, dynamic>>> _getScraLocations(String query) async {
    try{
      final location = await OperationsService().fetchScrapLocations(query) ;
      return location;
    } catch(e){

      return [];

    }
  }


  Future<List<Map<String, dynamic>>> _getProducts(String query) async {

    try {
      final products = await OperationsService().fetchMOComponents(query,widget.productid);
      return products;
    } catch (e) {
      return [];
    }
  }


  @override
  void dispose() {
    _fromLocationController.dispose();
    _toLocationController.dispose();
    _productController.dispose();
    super.dispose();
  }

  void _showInsufficientDialog(Map response) {
    showDialog(
      context: context,
      builder: (_) => AlertDialog(
        backgroundColor: Colors.white,
        title: const Text("Insufficient Quantity"),
        content: const Text(
            "You are trying to scrap more than available quantity. Do you want to continue?"),
        actions: [
          OutlinedButton(
            onPressed: () => Navigator.pop(context),
            child: const Text("Cancel",style: TextStyle(
              color: primaryColor
            ),),
            style: ElevatedButton.styleFrom(
              foregroundColor: primaryColor,
              side: BorderSide(
                color: primaryColor,
              ),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(5),
              ),

            ),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: theme.primaryColor,
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(5),
              ),
            ),
            onPressed: () async {
              Navigator.pop(context);
              await _confirmForceScrap(response);
            },
            child: const Text("Continue"),
          ),
        ],
      ),
    );
  }
  Future<void> _confirmForceScrap(Map response) async {
    try {
      await OdooSessionManager.callKwWithCompany({
        "model": response['res_model'],
        "method": "action_confirm",
        "args": [
          [response['res_id']]
        ],
      });

      CustomSnackbar.showSuccess(context, "Scrap completed");
      Navigator.pop(context);

    } catch (e) {
      CustomSnackbar.showError(context, "Failed to confirm scrap");
    }
  }


  @override
  Widget build(BuildContext context) {


    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_ios, size: 20),
          onPressed: () => Navigator.pop(context),
        ),
        title: const Text('Scrap product', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),

      ),
      body: Column(
        children: [
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(20),
              child: Column(
                children: [
                  _buildRow(Icons.local_offer_outlined,
                    TypeAheadField<Map<String, dynamic>>(
                      controller: _productController,

                      decorationBuilder: (context, child) {
                        return Material(
                          elevation: 1,
                          color: Colors.white,
                          child: child,
                        );
                      },
                      constraints: const BoxConstraints(maxHeight: 200),
                      builder: (context, controller, focusNode) => TextField(
                        controller: controller,
                        focusNode: focusNode,
                        decoration: InputDecoration(
                          hintText: "Product",
                          isDense: true,
                          contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                          enabledBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(4),
                            borderSide: BorderSide(color: Colors.grey[300]!),
                          ),
                          focusedBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(4),
                            borderSide: BorderSide(color: primaryColor, width: 1),
                          ),
                        ),
                      ),
                      suggestionsCallback: (search) => _getProducts(search),
                      itemBuilder: (context, product) {
                        return ListTile(
                          title: Text(product['name'] ?? ''),
                        );
                      },
                      onSelected: (product) {
                        _productController.text = product['name'];
                        selectedProductId = product['id'];
                      },
                    ),
                  ),
                  const SizedBox(height: 20),
                  _buildRow(Icons.inventory_2_outlined,
                      Container(
                        padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 12),
                        decoration: BoxDecoration(
                          border: Border.all(color: Colors.grey[300]!),
                          borderRadius: BorderRadius.circular(4),
                        ),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.end,
                          children: [Text("$_quantity", style: const TextStyle(fontSize: 16))],
                        ),
                      )
                  ),
                  const SizedBox(height: 10),

                  Padding(
                    padding: const EdgeInsets.only(left: 40),
                    child: Row(
                      children: [
                        _qtyButton("0", () => setState(() => _quantity = 0)),
                        const SizedBox(width: 8),
                        _qtyButton("-1", () => setState(() => _quantity--)),
                        const SizedBox(width: 8),
                        _qtyButton("+1", () => setState(() => _quantity++)),
                      ],
                    ),
                  ),
                  const SizedBox(height: 20),

                  _buildRow(Icons.location_on_outlined,
                      Row(
                        children: [
                          Expanded(
                            child: _buildLocationTypeAhead(

                              _fromLocationController,
                                  false,
                                  (id) => setState(() => selectedFromId = id),
                            ),
                          ),


                          const Padding(
                            padding: EdgeInsets.symmetric(horizontal: 8),
                            child: Icon(Icons.arrow_right_alt, color: Colors.black54),
                          ),
                          Expanded(
                            child: _buildLocationTypeAhead(
                              _toLocationController,
                                  true,
                                  (id) => setState(() => selectedToId = id),
                            ),
                          ),
                        ],
                      )
                  ),
                  const SizedBox(height: 20),

                  Row(
                    children: [
                      Checkbox(
                        value: _replenish,
                        onChanged: (v) => setState(() => _replenish = v!),
                        side: BorderSide(color: Colors.grey[300]!),
                      ),
                      const Text("Replenish Quantities", style: TextStyle(color: Colors.black87)),
                    ],
                  ),
                ],
              ),
            ),
          ),

          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(border: Border(top: BorderSide(color: Colors.grey[200]!))),
            child: Row(
              children: [
                Expanded(
                  child: ElevatedButton(
                    onPressed: () => Navigator.pop(context),
                    style: ElevatedButton.styleFrom(
                      backgroundColor:Colors.white,
                      foregroundColor: primaryColor,
                      elevation: 0,
                      padding: const EdgeInsets.symmetric(vertical: 15),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4),side: BorderSide(color: primaryColor),),
                    ),
                    child: const Text("Discard"),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: ElevatedButton(
                    onPressed: () async {

                      if (selectedProductId == null) {
                        CustomSnackbar.showWarning(context, "Please select a product");
                        return;
                      }

                      if (selectedFromId == null) {
                        CustomSnackbar.showWarning(context, "Please select source location");
                        return;
                      }

                      if (selectedToId == null) {
                        CustomSnackbar.showWarning(context, "Please select destination location");
                        return;
                      }

                      if (_quantity <= 0) {
                        CustomSnackbar.showWarning(context, "Quantity must be greater than 0");
                        return;
                      }

                      if (selectedFromId == selectedToId) {
                        CustomSnackbar.showWarning(context, "Source and destination cannot be same");
                        return;
                      }

                      try {
                        final scrapId = await OdooSessionManager.callKwWithCompany({
                          "model": "stock.scrap",
                          "method": "create",
                          "args": [
                            {
                              "product_id": selectedProductId,
                              "scrap_qty": _quantity,
                              "location_id": selectedFromId,
                              "scrap_location_id": selectedToId,
                              "production_id": widget.id,
                              "should_replenish": _replenish,
                            }
                          ],
                          "kwargs": {},
                        });


                        final response = await OdooSessionManager.callKwWithCompany({
                          "model": "stock.scrap",
                          "method": "action_validate",
                          "args": [
                            [scrapId]
                          ],
                        });


                        if (response is Map &&
                            response.containsKey('res_model') &&
                            response['res_model'] == 'stock.warn.insufficient.qty.scrap') {

                          _showInsufficientDialog(response);
                          return;
                        }

                        /// ---------------- SUCCESS ----------------
                        CustomSnackbar.showSuccess(context, 'Scrap completed');
                        Navigator.pop(context);

                      } catch (e) {
                        CustomSnackbar.showError(context, "Scrap failed: ${cleanedError(e.toString())}");
                      }
                    },

                    style: ElevatedButton.styleFrom(
                      backgroundColor: primaryColor,
                      foregroundColor: Colors.white,
                      elevation: 0,
                      padding: const EdgeInsets.symmetric(vertical: 15),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(4),
                      ),
                    ),
                    child: const Text("Scrap"),
                  ),
                )
              ],
            ),
          ),
          const SizedBox(height: 20),
        ],
      ),
    );
  }

  Widget _buildLocationTypeAhead(
      TextEditingController controller,
      bool isScrap,
      Function(int?) onSelectedId,
      ) {
    return TypeAheadField<Map<String, dynamic>>(
      controller: controller,

      decorationBuilder: (context, child) {
        return Material(
          elevation: 1,
          color: Colors.white,
          child: child,
        );
      },

      builder: (context, ctrl, focusNode) => TextField(
        controller: ctrl,
        focusNode: focusNode,
        style: const TextStyle(fontSize: 12),

        onChanged: (value) {
          onSelectedId(null);
        },

        decoration: InputDecoration(
          hintText: "Location",
          isDense: true,
          contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),


          suffixIcon: controller.text.isNotEmpty
              ? IconButton(
            icon: const Icon(Icons.clear, size: 18),
            onPressed: () {
              controller.clear();
              onSelectedId(null);
            },
          )
              : null,

          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(4),
            borderSide: BorderSide(color: Colors.grey[300]!),
          ),

          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(4),
            borderSide: BorderSide(color: primaryColor, width: 1),
          ),
        ),
      ),
      suggestionsCallback: (search) =>isScrap?_getScraLocations(search): _getLocations(search),

      itemBuilder: (context, value) => ListTile(
        title: Text(value["complete_name"]),
      ),

      onSelected: (value) {
        controller.text = value["complete_name"];
        onSelectedId(value["id"]);
      },
    );
  }

  Widget _buildRow(IconData icon, Widget child) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Icon(icon, color: Colors.black87, size: 24),
        const SizedBox(width: 15),
        Expanded(child: child),
      ],
    );
  }

  Widget _qtyButton(String label, VoidCallback onTap) {
    return Expanded(
      child: InkWell(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 12),
          decoration: BoxDecoration(
            color: Colors.black,
            borderRadius: BorderRadius.circular(4),
          ),
          child: Center(child: Text(label, style: const TextStyle(fontWeight: FontWeight.bold,color: Colors.white))),
        ),
      ),
    );
  }
}

