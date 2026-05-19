


import 'package:flutter/material.dart';
import 'package:mobo_barcode/features/product_listing/provider/product_provider.dart';

import '../../../core/const/app_colors.dart';
import '../../../shared/widgets/active_filter/activated_filter_list.dart';

/// A bottom sheet for selecting and applying product listing filters such as location type or count ownership.
class ProductFilterBottomSheet extends StatefulWidget {
  final ProductProvider provider;
  final int productId;
  final List<String> temporaryList;
  const ProductFilterBottomSheet({super.key, required this.provider,required this.temporaryList,required this.productId});

  @override
  State<ProductFilterBottomSheet> createState() => _ProductFilterBottomSheetState();
}

class _ProductFilterBottomSheetState extends State<ProductFilterBottomSheet> {
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    return Container(
      height: MediaQuery.of(context).size.height * 0.6,
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF232323) : Colors.white,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(16)),
      ),
      child:SafeArea(child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,

        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    'Filters',
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontSize: 18,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                IconButton(
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(Icons.close),
                ),
              ],
            ),
          ),
          Expanded(child: SingleChildScrollView(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20,),

              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const SizedBox(height: 20),
                  if (widget.temporaryList.isNotEmpty) ...[
                    const Text(
                      "Active Filters",
                      style: TextStyle(
                        color: primaryColor,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 10),

                    ActivatedFilterList(
                      activeList: widget.temporaryList,
                      onRemove: (value) {
                        setState(() {
                          widget.temporaryList.remove(value);
                        });
                      },
                    ),

                    const SizedBox(height: 20),
                  ],

                  Text(
                    "Location Filters",
                    style: TextStyle(
                      fontWeight: FontWeight.bold,
                      color: Colors.grey.shade800,
                    ),
                  ),
                  const SizedBox(height: 10),

                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: widget.provider.completeFiltersTotal.map((single) {
                      return _statusChip(
                        label: single,
                        selected: widget.temporaryList.contains(single),
                        onTap: () {
                          setState(() {
                            if (widget.temporaryList.contains(single)) {
                              widget.temporaryList.remove(single);
                            } else {
                              widget.temporaryList.add(single);
                            }
                          });
                        },
                      );
                    }).toList(),
                  ),
                  SizedBox(height: 10,),

                  Text(
                    "Product State",
                    style: TextStyle(
                      fontWeight: FontWeight.bold,
                      color: Colors.grey.shade800,
                    ),
                  ),
                  const SizedBox(height: 10),

                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: widget.provider.state.map((single) {
                      return _statusChip(
                        label: single,
                        selected: widget.temporaryList.contains(single),
                        onTap: () {
                          setState(() {
                            if (widget.temporaryList.contains(single)) {
                              widget.temporaryList.remove(single);
                            } else {
                              widget.temporaryList.add(single);
                            }
                          });
                        },
                      );
                    }).toList(),
                  ),

                ],
              ),
            ),
          )),
          Container(
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
              color: isDark ? Colors.grey[850] : Colors.white,

            ),
            child: Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: ()async {

                      setState(() {
                        widget.temporaryList.clear();
                      });
                      widget.provider.setActiveFilters(widget.temporaryList);

                      Navigator.pop(context);
                      WidgetsBinding.instance.addPostFrameCallback((_) {
                        FocusScope.of(context).requestFocus(FocusNode());
                      });
                      await widget.provider.fetchProductDetails(productId: widget.productId,reset: true);
                    },

                    style: OutlinedButton.styleFrom(
                      minimumSize:
                      const Size(120, 40),
                      side: BorderSide(
                        color: primaryColor,
                        width: 1,
                      ),
                      foregroundColor: primaryColor,
                      shape: RoundedRectangleBorder(
                        borderRadius:
                        BorderRadius.circular(8),
                      ),
                    ),
                    child: const Text('Clear All',),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(

                  child: ElevatedButton(
                    onPressed: () async {


                      widget.provider.setActiveFilters(widget.temporaryList);
                      Navigator.pop(context);
                    ;
                      await widget.provider.fetchProductDetails(productId: widget.productId,reset: true);
                    },
                    style: ElevatedButton.styleFrom(
                      backgroundColor: theme.primaryColor,
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(vertical: 10),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    child: const Text('Apply'),
                  ),
                ),
              ],
            ),
          ),

        ],
      )),

    );
  }
}


Widget _statusChip({
  required String label,
  required bool selected,
  required VoidCallback onTap,
}) {
  return GestureDetector(
    onTap: onTap,
    child: Container(
      padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 10),
      decoration: BoxDecoration(
        color: selected ? primaryColor : primaryColor.withAlpha(30),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: Colors.grey.shade300),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          selected ? const Icon(Icons.check, size: 18,color: Colors.white,) : SizedBox.shrink(),

          const SizedBox(width: 5),
          Text(
            label,
            style:  TextStyle(
              color: selected? Colors.white:Colors.black,
              fontSize: 14,
              fontWeight: FontWeight.normal,
            ),
          ),
        ],
      ),
    ),
  );
}


