import 'dart:async';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../../core/services/haptics_service.dart';
import '../../../shared/services/location_services.dart';
import '../../../shared/services/warehouse_services.dart';
import '../../../shared/widgets/forms/custom_dropdown.dart';
import '../../../shared/widgets/forms/loaction_typeahead.dart';
import '../../../shared/widgets/snackbars/custom_snackbar.dart';

import '../../operations/services/operations_service.dart';
import '../providers/count_provider.dart';
import '../../company/providers/company_provider.dart';
import '../services/count_inventory_service.dart';
import '../../scan/pages/scan_page.dart';
import '../model/inventory_item_model.dart';

/// A bottom sheet that allows the user to add a new inventory count or edit the
/// quantity of an existing [InventoryItem], supporting both inventory-count and
/// picking mode.
class AddInventoryBottomSheet extends StatefulWidget {
  final InventoryItem? editItem;
  final bool isPickingMode;
  const AddInventoryBottomSheet({
    super.key,
    this.editItem,
    this.isPickingMode = false,
  });

  @override
  State<AddInventoryBottomSheet> createState() =>
      _AddInventoryBottomSheetState();
}

class _AddInventoryBottomSheetState extends State<AddInventoryBottomSheet> {
  int _units = 1;
  final TextEditingController _serialController = TextEditingController();
  Map<String, dynamic>? _selectedProduct;
  List<Map<String, dynamic>> _products = [];
  final CountInventoryService _inventoryService = CountInventoryService();
  Timer? _debounce;
  double? _onHandQuantity;
  String? _tracking;
  int? _selectedLocationId;
  String? _selectedLocationName;
  List<Map<String, dynamic>> _locations = [];
  bool _showLocationPicker = false;

  bool get _isEditMode => widget.editItem != null;
  bool _isSubmitting = false;
  bool _isScanningBarcode = false;
  final TextEditingController _productSearchController =
      TextEditingController();
  final TextEditingController _locationController = TextEditingController();

  Future<void> _scanBarcode() async {
    final result = await Navigator.push(
      context,
      MaterialPageRoute(builder: (context) => const ScanPage(isProduct: true,)),
    );

    if (result != null && result is String) {
      if (mounted) {
        setState(() {
          _isScanningBarcode = true;
        });
      }

      try {
        final results = await _inventoryService.searchProducts(
          result,
          isPickingMode: widget.isPickingMode,
        );

        if (mounted && results.isNotEmpty) {
          await HapticsService.success();
          await _selectProduct(results.first);
        } else if (mounted) {
          await HapticsService.warning();
          CustomSnackbar.showInfo(context, 'No product found for scanned code');
        }
      } catch (e) {
        if (mounted) {
          await HapticsService.error();
          CustomSnackbar.showError(context, 'Scan failed: $e');
        }
      } finally {
        if (mounted) {
          setState(() {
            _isScanningBarcode = false;
          });
        }
      }
    }
  }

  Future<void> _loadLocations({required int companyId}) async {
    try {
      final data = await LocationService.fetchInternalLocations(
        companyId: companyId,
      );
      if (!mounted) return;
      setState(() {
        _locations = data;
      });

      if (_selectedLocationId == null) {
        final def = await WarehouseService.getDefaultWarehouseMainLocation(
          companyId: companyId,
        );
        if (!mounted) return;

        if (def != null && def['location_id'] != null) {
          final locId = def['location_id'] as int;
          final locName = def['location_name']?.toString();
          setState(() {
            _selectedLocationId = locId;
            _selectedLocationName =
                locName ??
                _locations
                    .firstWhere(
                      (e) => e['id'] == locId,
                      orElse: () => const {},
                    )['complete_name']
                    ?.toString();
            _locationController.text =
                _selectedLocationName ??
                (_selectedLocationId?.toString() ?? '');
          });

          if (_selectedProduct != null) {}
        }
      }
    } catch (e) {
      if (!mounted) return;
      CustomSnackbar.showError(context, 'Failed to load locations');
    } finally {}
  }

  Future<void> _checkInternalPickingSupport() async {
    try {
      final types = await OperationsService().fetchPickingTypes();
      final hasInternal = types.any((t) => t.code.toLowerCase() == 'internal');
      if (mounted) setState(() => _showLocationPicker = hasInternal);
    } catch (_) {
      if (mounted) setState(() => _showLocationPicker = false);
    }
  }

  Future<void> _applyDefaultLocation({required int companyId}) async {
    try {
      final def = await WarehouseService.getDefaultWarehouseMainLocation(
        companyId: companyId,
      );
      if (def != null && def['location_id'] != null) {
        final locId = def['location_id'] as int;
        final locName = def['location_name']?.toString();
        if (!mounted) return;
        setState(() {
          _selectedLocationId = locId;
          _selectedLocationName = locName;
          _locationController.text =
              _selectedLocationName ?? (_selectedLocationId?.toString() ?? '');
        });

      }
    } catch (_) {
    }
  }

  Future<void> _selectProduct(Map<String, dynamic>? value) async {
    setState(() {
      _selectedProduct = value;

      _onHandQuantity = null;
      _tracking = null;

      if (value != null) {
        final name =
            value['display_name']?.toString() ??
            value['name']?.toString() ??
            '';
        _productSearchController.text = name.replaceFirst(
          RegExp(r'^\[.*?\]\s*'),
          '',
        );
      } else {
        _productSearchController.clear();
      }
    });
    if (value != null) {
      final exists = _products.any((e) => e['id'] == value['id']);
      if (!exists) {
        setState(() {
          _products = [value, ..._products];
        });
      }
      if (mounted) setState(() {});
      try {
        final provider = context.read<CountProvider>();
        final companyId =
            context.read<CompanyProvider>().selectedCompanyId ?? 1;
        final details = await provider.getQuantDetails(
          productId: value['id'],
          locationId: _selectedLocationId,
          companyId: companyId,
        );
        if (!mounted) return;
        if (mounted) {
          setState(() {
            _onHandQuantity = details['quantity']?.toDouble();
            _tracking = details['tracking'];
            final loc = details['location_id'];
            int? parsedLoc;
            String? parsedName;
            if (loc is List && loc.isNotEmpty) {
              parsedLoc = loc[0] as int?;
              if (loc.length > 1) parsedName = loc[1]?.toString();
            } else if (loc is Map && loc.containsKey('id')) {
              parsedLoc = loc['id'] as int?;
              parsedName = (loc['display_name'] ?? loc['name'])?.toString();
            } else if (loc is int) {
              parsedLoc = loc;
            }
            _selectedLocationId = parsedLoc ?? _selectedLocationId;
            _selectedLocationName = parsedName ?? _selectedLocationName;
            _locationController.text = _selectedLocationName ?? '';
            if (_selectedProduct != null && parsedLoc != null) {
              _selectedProduct = {
                ..._selectedProduct!,
                'location_id': parsedLoc,
              };
            }
          });
        }
      } catch (e) {
        if (mounted) {
          CustomSnackbar.showError(
            context,
            'Failed to load product details. Please try again.',
          );
        }
      }
    }
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final companyId = context.read<CompanyProvider>().selectedCompanyId ?? 1;
      await _checkInternalPickingSupport();
      if (!mounted) return;
      if (_showLocationPicker) {
        await _loadLocations(companyId: companyId);
      } else {
        await _applyDefaultLocation(companyId: companyId);
      }
    });
    if (_isEditMode) {
      final item = widget.editItem!;
      _units = item.quantity.toInt();
      final displayName =
          '${item.productCode.isNotEmpty ? item.productCode + ' ' : ''}${item.name}';
      _selectedProduct = {'id': item.productId, 'display_name': displayName};
      _productSearchController.text = displayName.replaceFirst(
        RegExp(r'^\[.*?\]\s*'),
        '',
      );
      _products = [_selectedProduct!];
      _onHandQuantity = item.theoreticalQuantity;
      _tracking = item.tracking;
      _selectedLocationId = item.locationId;
      _selectedLocationName = item.locationName;
      _locationController.text = _selectedLocationName ?? '';

      if (item.lotName != null) {
        _serialController.text = item.lotName!;
      }
    } else {
      _searchProducts('');
    }
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _serialController.dispose();
    super.dispose();
  }

  void _incrementUnits() async {
    await HapticsService.light();
    setState(() {
      _units++;
    });
  }

  void _decrementUnits() async {
    if (_units > 0) {
      await HapticsService.light();
      setState(() {
        _units--;
      });
    }
  }
  void _setUnits(int value) async {
    await HapticsService.selection();
    setState(() {
      _units = value;
    });
  }

  Future<void> _searchProducts(String query) async {
    if (_debounce?.isActive ?? false) _debounce!.cancel();
    _debounce = Timer(const Duration(milliseconds: 400), () async {
      try {
        final results = await _inventoryService.searchProducts(
          query,
          isPickingMode: widget.isPickingMode,
        );
        if (mounted) {
          setState(() {
            _products = results;
          });
        }
      } catch (e) {
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    final media = MediaQuery.of(context);
    final size = media.size;
    final isTablet = size.width >= 600;

    final horizontalPadding = isTablet ? 32.0 : 20.0;
    final verticalPadding = isTablet ? 28.0 : 20.0;

    final titleFontSize = isTablet ? 22.0 : 20.0;
    final labelFontSize = isTablet ? 16.0 : 15.0;
    final inputHeight = isTablet ? 56.0 : 50.0;
    final primaryColor = theme.primaryColor;

    return SafeArea(
      child: Container(
        padding: EdgeInsets.only(
          left: horizontalPadding,
          right: horizontalPadding,
          top: verticalPadding,
          bottom:
              MediaQuery.of(context).viewInsets.bottom + verticalPadding + 12,
        ),
        decoration: BoxDecoration(
          color: theme.scaffoldBackgroundColor,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        ),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    'Physical Inventory',
                    style: theme.textTheme.titleLarge?.copyWith(
                      fontWeight: FontWeight.bold,
                      fontSize: titleFontSize,
                    ),
                  ),
                  GestureDetector(
                    onTap: () => Navigator.pop(context),
                    child: Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: isDark ? Colors.white10 : Colors.grey.shade100,
                        shape: BoxShape.circle,
                      ),
                      child: const Icon(Icons.close, size: 20),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 32),

              _buildLabel(
                theme,
                'Product',
                isRequired: !_isEditMode,
                fontSize: labelFontSize,
              ),
              const SizedBox(height: 8),
              if (_isEditMode)
                Container(
                  height: inputHeight,
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  decoration: BoxDecoration(
                    color: isDark
                        ? Colors.white.withOpacity(0.05)
                        : Colors.grey.shade100,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: isDark ? Colors.white10 : Colors.grey.shade200,
                    ),
                  ),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      _productSearchController.text,
                      style: TextStyle(
                        color: isDark ? Colors.white70 : Colors.black54,
                        fontSize: labelFontSize,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                )
              else
                Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    Expanded(
                      child: SizedBox(
                        height: inputHeight,
                        child: AbsorbPointer(
                          absorbing: _isScanningBarcode,
                          child: AnimatedOpacity(
                            duration: const Duration(milliseconds: 150),
                            opacity: _isScanningBarcode ? 0.6 : 1.0,
                            child: ProductTypeAhead(
                              controller: _productSearchController,
                              labelText: 'Search Product to Add',
                              isDark: isDark,
                              onProductSelected: (product) {
                                final productMap = {
                                  'id': product.id,
                                  'display_name': product.name,
                                  'default_code': product.defaultCode,
                                  'barcode': product.barcode,
                                  'location_id': product.location_id,
                                };
                                _selectProduct(productMap);
                              },
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    InkWell(
                      onTap: _isScanningBarcode ? null : _scanBarcode,
                      borderRadius: BorderRadius.circular(12),
                      child: SizedBox(
                        width: inputHeight,
                        height: inputHeight,
                        child: Container(
                          decoration: BoxDecoration(
                            color: primaryColor.withOpacity(0.1),
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(
                              color: primaryColor.withOpacity(0.5),
                            ),
                          ),
                          child: Center(
                            child: _isScanningBarcode
                                ? SizedBox(
                                    width: 22,
                                    height: 22,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                      valueColor: AlwaysStoppedAnimation(
                                        primaryColor,
                                      ),
                                    ),
                                  )
                                : Icon(
                                    Icons.qr_code_scanner,
                                    color: primaryColor,
                                  ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              if (_isScanningBarcode)
                const Padding(
                  padding: EdgeInsets.only(top: 8.0),
                  child: LinearProgressIndicator(minHeight: 2),
                ),
              if (_onHandQuantity != null)
                Padding(
                  padding: const EdgeInsets.only(top: 8.0),
                  child: Text(
                    'On Hand: ${_onHandQuantity!.toStringAsFixed(2)}',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: primaryColor,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
              const SizedBox(height: 24),

              if (_showLocationPicker || _isEditMode) ...[
                _buildLabel(
                  theme,
                  'Location',
                  isRequired: !_isEditMode,
                  fontSize: labelFontSize,
                ),
                const SizedBox(height: 8),
                if (_isEditMode)
                  Container(
                    height: inputHeight,
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    decoration: BoxDecoration(
                      color: isDark
                          ? Colors.white.withOpacity(0.05)
                          : Colors.grey.shade100,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: isDark ? Colors.white10 : Colors.grey.shade200,
                      ),
                    ),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: Text(
                        _selectedLocationName ?? 'No Location',
                        style: TextStyle(
                          color: isDark ? Colors.white70 : Colors.black54,
                          fontSize: labelFontSize,
                        ),
                      ),
                    ),
                  )
                else
                  SizedBox(
                    height: inputHeight,
                    child: LocationTypeAhead(
                      controller: _locationController,
                      labelText: 'Search Location',
                      isDark: isDark,
                      companyId:
                          context.read<CompanyProvider>().selectedCompanyId ??
                          1,
                      onLocationSelected: (item) async {
                        setState(() {
                          _selectedLocationId = item.id;
                          _selectedLocationName = item.name;
                        });
                        if (_selectedProduct != null) {}
                      },
                    ),
                  ),
                const SizedBox(height: 24),
              ],
              const SizedBox(height: 24),

              _buildLabel(
                theme,
                'Units',
                isRequired: true,
                fontSize: labelFontSize,
              ),
              const SizedBox(height: 8),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: isDark ? Colors.white.withOpacity(0.05) : Colors.white,
                  border: Border.all(
                    color: isDark ? Colors.white10 : Colors.grey.shade200,
                  ),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Row(
                  children: [
                    Container(
                      decoration: BoxDecoration(
                        color: primaryColor,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          _buildStepperIcon(
                            Icons.remove,
                            _decrementUnits,
                            iconSize: isTablet ? 22 : 18,
                            padding: EdgeInsets.symmetric(
                              horizontal: isTablet ? 14 : 10,
                              vertical: isTablet ? 10 : 8,
                            ),
                          ),
                          Text(
                            '$_units',
                            style: const TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.bold,
                              fontSize: 16,
                            ),
                          ),
                          _buildStepperIcon(
                            Icons.add,
                            _incrementUnits,
                            iconSize: isTablet ? 22 : 18,
                            padding: EdgeInsets.symmetric(
                              horizontal: isTablet ? 14 : 10,
                              vertical: isTablet ? 10 : 8,
                            ),
                          ),
                        ],
                      ),
                    ),
                    SizedBox(width: isTablet ? 16 : 12),
                    Expanded(
                      child: SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          children: [
                            _buildPresetButton(
                              'Clear',
                              () => _setUnits(0),
                              fontSize: labelFontSize - 1,
                              padding: EdgeInsets.symmetric(
                                horizontal: isTablet ? 14 : 12,
                                vertical: isTablet ? 10 : 8,
                              ),
                            ),
                            SizedBox(width: isTablet ? 12 : 8),
                            _buildPresetButton(
                              '10',
                              () => _setUnits(10),
                              fontSize: labelFontSize - 1,
                              padding: EdgeInsets.symmetric(
                                horizontal: isTablet ? 14 : 12,
                                vertical: isTablet ? 10 : 8,
                              ),
                            ),
                            SizedBox(width: isTablet ? 12 : 8),
                            _buildPresetButton(
                              '50',
                              () => _setUnits(50),
                              fontSize: labelFontSize - 1,
                              padding: EdgeInsets.symmetric(
                                horizontal: isTablet ? 14 : 12,
                                vertical: isTablet ? 10 : 8,
                              ),
                            ),
                            SizedBox(width: isTablet ? 12 : 8),
                            _buildPresetButton(
                              '100',
                              () => _setUnits(100),
                              fontSize: labelFontSize - 1,
                              padding: EdgeInsets.symmetric(
                                horizontal: isTablet ? 14 : 12,
                                vertical: isTablet ? 10 : 8,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 24),

              if (_tracking != null &&
                  _tracking != 'none') ...[
                _buildLabel(
                  theme,
                  'Serial/Lot Number',
                  isRequired: _tracking == 'serial' && !_isEditMode,
                  fontSize: labelFontSize,
                ),
                 const SizedBox(height: 8),
                  TextField(
                    controller: _serialController,
                    style: TextStyle(
                      color: isDark ? Colors.white : Colors.black87,
                    ),
                    decoration: InputDecoration(
                      hintText: _tracking == 'serial'
                          ? 'Serial Number'
                          : 'Lot Number',
                      hintStyle: TextStyle(
                        color: isDark ? Colors.white38 : Colors.grey.shade400,
                        fontSize: labelFontSize - 1,
                      ),
                      filled: true,
                      fillColor: isDark
                          ? Colors.white.withOpacity(0.05)
                          : Colors.white,
                      contentPadding: EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: (inputHeight - 24) / 2,
                      ),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide: BorderSide(
                          color: isDark ? Colors.white10 : Colors.grey.shade200,
                        ),
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide: BorderSide(
                          color: isDark ? Colors.white10 : Colors.grey.shade200,
                        ),
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide: BorderSide(color: primaryColor),
                      ),
                    ),
                  ),
                const SizedBox(height: 24),
              ],

              if (_selectedProduct == null)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 12,
                  ),
                  decoration: BoxDecoration(
                    color: isDark
                        ? const Color(0xFF423B21)
                        : const Color(0xFFFFF9E7),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: isDark
                          ? const Color(0xFFFFD54F).withOpacity(0.3)
                          : const Color(0xFFFFD54F),
                    ),
                  ),
                  child: Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(4),
                        decoration: const BoxDecoration(
                          color: Color(0xFFFFB300),
                          shape: BoxShape.circle,
                        ),
                        child: const Icon(
                          Icons.priority_high,
                          color: Colors.white,
                          size: 12,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          'Please select a product to continue',
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: isDark ? Colors.white70 : Colors.black87,
                            fontSize: 14,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),

              const SizedBox(height: 40),

              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () => Navigator.pop(context),
                      style: OutlinedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(vertical: 16),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),

                        ),
                        side: BorderSide(
                          color:primaryColor
                        ),
                      ),
                      child: Text(
                        'Cancel',
                        style: TextStyle(
                          color:primaryColor,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: ElevatedButton(
                      onPressed: (_selectedProduct == null || _isSubmitting)
                          ? null
                          : () async {
                              final provider = context.read<CountProvider>();
                              final companyProvider = context
                                  .read<CompanyProvider>();
                              setState(() => _isSubmitting = true);
                              try {
                                if (_isEditMode) {

                                  await provider.updateInventoryQuantity(
                                    item: widget.editItem!,
                                    quantity: _units.toDouble(),
                                    companyId:
                                        companyProvider.selectedCompanyId ?? 1,
                                    serialNumber: _serialController.text,

                                  );

                                  if (mounted) {
                                    await HapticsService.success();
                                    Navigator.pop(context);
                                    CustomSnackbar.showSuccess(
                                      context,
                                      'Quantity updated successfully',
                                    );
                                  }
                                } else {
                                  if (provider.currentPickingId != null) {
                                    final locationId =
                                        provider.pickingLocationId;
                                    final locationDestId =
                                        provider.pickingLocationDestId;

                                    if (locationId == null ||
                                        locationDestId == null) {
                                      throw Exception(
                                        'Picking locations not available. Please try again.',
                                      );
                                    }

                                    await provider.addPickingProduct(
                                      pickingId: provider.currentPickingId!,
                                      productId: _selectedProduct!['id'],
                                      locationId: locationId,
                                      locationDestId: locationDestId,
                                      qtyDone: _units.toDouble(),
                                      companyId:
                                          companyProvider.selectedCompanyId ??
                                          1,
                                    );
                                    if (mounted) {
                                      await HapticsService.success();
                                      Navigator.pop(
                                        context,
                                        true,
                                      );
                                      CustomSnackbar.showSuccess(
                                        context,
                                        'Product added to picking successfully',
                                      );
                                    }
                                    return;
                                  } else {
                                    await provider.addInventoryCount(
                                      productId: _selectedProduct!['id'],
                                      locationId: _selectedLocationId,
                                      quantity: _units.toDouble(),
                                      companyId:
                                          companyProvider.selectedCompanyId ??
                                          1,
                                      lotId: null,
                                    );
                                    if (mounted) {
                                      await HapticsService.success();
                                      Navigator.pop(context);
                                      CustomSnackbar.showSuccess(
                                        context,
                                        'Added to inventory successfully',
                                      );
                                    }
                                  }
                                }
                              } catch (e) {
                                if (mounted) {
                                  await HapticsService.error();
                                  Navigator.pop(context);
                                  CustomSnackbar.showError(
                                    context,
                                    'Failed: $e',
                                  );
                                }
                              } finally {
                                if (mounted)
                                  setState(() => _isSubmitting = false);
                              }
                            },
                      style: ElevatedButton.styleFrom(
                        backgroundColor: primaryColor,
                        disabledBackgroundColor: Colors.grey.shade300,
                        foregroundColor: Colors.white,
                        disabledForegroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(vertical: 16),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                        elevation: 0,
                      ),
                      child: _isSubmitting
                          ? Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                SizedBox(
                                  width: 18,
                                  height: 18,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    valueColor: AlwaysStoppedAnimation<Color>(
                                      Colors.white,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 10),
                                Text(
                                  _isEditMode ? 'Updating...' : 'Adding...',
                                  style: const TextStyle(
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                              ],
                            )
                          : Text(
                              _isEditMode
                                  ? 'Update Quantity'
                                  : 'Add to Inventory',
                              style: const TextStyle(
                                fontWeight: FontWeight.bold,
                              ),
                            ),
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

  Widget _buildLabel(
    ThemeData theme,
    String text, {
    bool isRequired = false,
    double? fontSize,
  }) {
    final isDark = theme.brightness == Brightness.dark;
    return RichText(
      text: TextSpan(
        text: text,
        style: TextStyle(
          fontWeight: FontWeight.w600,
          fontSize: fontSize ?? 15,
          color: isDark ? Colors.white70 : Colors.black87,
        ),
        children: [
          if (isRequired)
            const TextSpan(
              text: ' *',
              style: TextStyle(color: Colors.red, fontSize: 16),
            ),
        ],
      ),
    );
  }

  Widget _buildStepperIcon(
    IconData icon,
    VoidCallback onTap, {
    double iconSize = 20,
    EdgeInsetsGeometry? padding,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: Padding(
        padding:
            padding ?? const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        child: Icon(icon, color: Colors.white, size: iconSize),
      ),
    );
  }

  Widget _buildPresetButton(
    String text,
    VoidCallback onTap, {
    double? fontSize,
    EdgeInsetsGeometry? padding,
  }) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: Container(
        padding:
            padding ?? const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: isDark ? Colors.white.withOpacity(0.1) : Colors.grey.shade100,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Text(
          text,
          style: TextStyle(
            fontWeight: FontWeight.w500,
            fontSize: fontSize ?? 14,
            color: isDark ? Colors.white70 : Colors.black87,
          ),
        ),
      ),
    );
  }
}
