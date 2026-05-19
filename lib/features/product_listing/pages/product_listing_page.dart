


import 'package:flutter/material.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:lottie/lottie.dart';
import 'package:mobo_barcode/features/product_listing/provider/product_provider.dart';
import 'package:mobo_barcode/features/product_listing/widget/product_card.dart';
import 'package:mobo_barcode/features/product_listing/widget/product_filter_bottom_sheet.dart';
import 'package:provider/provider.dart';

import '../../../core/const/app_colors.dart';
import '../../../shared/widgets/loaders/list_shimmer.dart';
import '../../../shared/widgets/pagination/pagination_controls.dart';
import '../../../shared/widgets/snackbars/custom_snackbar.dart';

/// Page that lists stock quants for a given location, with search, filter, and pagination support.
class ProductListingPage extends StatefulWidget {
  final int id;
  const ProductListingPage({super.key,required this.id});

  @override
  State<ProductListingPage> createState() => _ProductListingPageState();
}

class _ProductListingPageState extends State<ProductListingPage> {


  final _searchController = TextEditingController();


  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      context.read<ProductProvider>().clearFilter();
      context.read<ProductProvider>().setActiveFilters(["Internal Location"]);
      
      context.read<ProductProvider>().fetchProductDetails(productId: widget.id);
    });

  }

  Future<void> _onRefresh()async{
    try{
      final provider = Provider.of<ProductProvider>(context, listen: false);
      await provider.fetchProductDetails(reset: true,productId: widget.id);

    }catch(e){
      CustomSnackbar.showError(context, "Refresh failed");

    }

  }


  @override
  Widget build(BuildContext context) {

    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final profileProvider = context.read<ProductProvider>();


    return Scaffold(
      appBar: AppBar(
        title: Text("Products"),
      ),
      body: Column(
        children: [
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: theme.scaffoldBackgroundColor,
            ),
            child: Container(
              decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(12),
                  boxShadow: [
                    BoxShadow(
                        color: Colors.black.withOpacity(0.07),
                        blurRadius: 10,
                        offset: const Offset(4, 4),
                        spreadRadius: 2
                    )
                  ]
              ),
              child: TextField(
                onTapOutside: (val) {
                  FocusScope.of(context).unfocus();
                },
                controller: _searchController,
                decoration: InputDecoration(
                  hintText: 'Search Products using Id...',
                  hintStyle: TextStyle(
                    color: isDark ? Colors.white70 : const Color(0xff1E1E1E),
                    fontWeight: FontWeight.w400,
                    fontSize: 15,
                  ),
                  prefixIcon: IconButton(
                    icon: HugeIcon(
                      icon: HugeIcons.strokeRoundedFilterHorizontal,
                      color: isDark ? Colors.grey[400] : Colors.grey[600],
                      size: 18,
                    ),
                    tooltip: 'Filter & Group By',
                    onPressed: (){
                      final provider = context.read<ProductProvider>();
                      List<String> temporary = List.from(provider.activeFilters);
                      showModalBottomSheet(context: context,
                        useRootNavigator: false,
                        isScrollControlled: true,
                        backgroundColor: Colors.transparent,
                        builder: (context)=>ProductFilterBottomSheet(provider: provider,temporaryList: temporary,productId: widget.id,)
                      );

                    },
                  ),
                  suffixIcon: _searchController.text.isNotEmpty
                      ? IconButton(
                    icon: Icon(
                      Icons.clear,
                      color: isDark ? Colors.grey[400] : Colors.grey,
                      size: 20,
                    ),
                    onPressed: () {
                      _searchController.clear();

                    },
                  )
                      : null,
                  filled: true,
                  fillColor: isDark ? Colors.grey[850] : Colors.white,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: BorderSide.none,
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: BorderSide(color: theme.primaryColor),
                  ),
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 12,
                  ),
                  isDense: true,
                ),
                onChanged: (val){

                },
                onSubmitted: (val){
                  profileProvider.fetchProductDetails(productId: widget.id,search: _searchController.text,);
                },
              ),
            ),
          ),

          SizedBox(height: 10,),
          Consumer<ProductProvider>(

            builder: (context, provider ,child) {
              return Padding(
                padding: const EdgeInsets.only(left: 20),
                child: Row(
                  children: [

                    Expanded(child:provider.activeFilters.isNotEmpty?Row(
                      children: [
                        Container(
                          padding: EdgeInsets.symmetric(horizontal:10,vertical: 3),
                          decoration: BoxDecoration(
                              color: Colors.black,
                              borderRadius: BorderRadius.circular(5)
                          ),
                          child: Text("${provider.activeFilters.length} Active",style: TextStyle(
                              color: Colors.white
                          ),),
                        ),
                        Spacer()
                      ],
                    ):Text("No filters applied",style: TextStyle(
                        fontSize: 12
                    ),)),
                     Padding(
                      padding: const EdgeInsets.only(right: 20),
                      child: PaginationControls(
                        canGoToPreviousPage: provider.canGoPrevious,
                        canGoToNextPage: provider.canGoNext,
                        onPreviousPage: () =>
                            provider.previousPage(id: widget.id),
                        onNextPage: () =>
                            provider.nextPage(id: widget.id),
                        paginationText: provider.paginationText,
                        isDark:isDark ,
                        theme: Theme.of(context),
                      ),
                    ),
                  ],
                ),
              );
            }
          ),
          SizedBox(height: 10,),
          Consumer<ProductProvider>(

            builder: (context, provider,child) {

              if(provider.isLoading){
                  return Expanded(
                    child: ListShimmer.buildListShimmer(
                      context,
                      itemCount: 6,
                      type: ShimmerType.product,
                    ),
                  );


              }else if(provider.stockProduct.isNotEmpty){
                return Expanded(child: 
                  RefreshIndicator(
                    onRefresh: _onRefresh,
                    child: ListView.builder(

                      itemCount: provider.stockProduct.length,
                        itemBuilder: (context,index)=>Padding(

                          padding: const EdgeInsets.symmetric(horizontal: 16),
                          child: ProductCard(item: provider.stockProduct[index]),
                        )),
                  ),
                );
                
              }

              return Expanded(
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    return SingleChildScrollView(
                      physics: const AlwaysScrollableScrollPhysics(),
                      child: ConstrainedBox(
                        constraints: BoxConstraints(
                          minHeight: constraints.maxHeight,
                        ),
                        child: Column(
                          children: [
                            SizedBox(height: 50,),
                            SizedBox(
                                height: 180,
                                child:  Lottie.asset('assets/lotties/empty ghost.json')
                            ),
                            const SizedBox(height: 16),
                            Text(" Product  Not found found",),
                            const SizedBox(height: 10),

                            const SizedBox(height: 20),

                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                OutlinedButton(
                                  style: OutlinedButton.styleFrom(
                                    minimumSize: Size(120, 40),

                                    side:  BorderSide(
                                      color: Colors.grey.shade400,
                                      width: 0.5,
                                    ),


                                    backgroundColor: Colors.white,

                                    shape: RoundedRectangleBorder(
                                      borderRadius:
                                      BorderRadius.circular(
                                        8,
                                      ),


                                    ),
                                  ),
                                  onPressed: ()  async{
                                    provider.clearFilter();
                                    _searchController.clear();

                                    await  provider.fetchProductDetails(productId:widget.id,reset: true);
                                  },
                                  child: Row(
                                    children: [
                                      HugeIcon(icon: HugeIcons.strokeRoundedFilterRemove,size: 15,),
                                      SizedBox(width: 10,),
                                      Text(
                                          "Clear Filters",
                                          style: TextStyle(
                                              color: primaryColor,
                                              fontWeight: FontWeight.w600
                                          )
                                      ),
                                    ],
                                  ),
                                ),
                                SizedBox(width: 20),

                                ElevatedButton(
                                  style: ElevatedButton.styleFrom(
                                    minimumSize: Size(120, 40),

                                    backgroundColor:
                                    primaryColor,
                                    shape: RoundedRectangleBorder(
                                      borderRadius:
                                      BorderRadius.circular(
                                        8,
                                      ),
                                    ),
                                  ),
                                  onPressed: ()async{
                                    await provider.fetchProductDetails(reset: true,search: _searchController.text,productId: widget.id);
                                  },
                                  child: Row(
                                    children: [
                                      HugeIcon(icon:HugeIcons.strokeRoundedRefresh,size: 13,),
                                      SizedBox(width: 10,),
                                      Text(
                                          "Retry",
                                          style: TextStyle(
                                              color: Colors.white
                                          )
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),

                          ],
                        ),

                      ),
                    );
                  },
                ),
              );


            }
          )


        ],
      )
    );
  }
}
