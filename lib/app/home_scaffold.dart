import 'package:flutter/material.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:shimmer/shimmer.dart';
import 'package:provider/provider.dart';

import '../core/services/odoo_session_manager.dart';
import '../core/services/connectivity_service.dart';

import '../features/count/pages/count_inventory_page.dart';
import '../features/operations/pages/operations_page.dart';
import '../features/review/services/review_service.dart';
import '../features/scan/pages/scan_page.dart';

import '../features/profile/pages/profile_screen.dart';
import '../features/profile/providers/profile_provider.dart';

import '../core/routing/page_transition.dart';
import '../features/company/providers/company_provider.dart';
import '../features/company/widgets/company_selector_widget.dart';
import '../shared/widgets/navigation/app_bottom_nav.dart';
import '../shared/widgets/snackbars/custom_snackbar.dart';


/// Main scaffold that hosts the bottom navigation and tab-switched pages.
class HomeScaffold extends StatefulWidget {
  const HomeScaffold({super.key});

  @override
  State<HomeScaffold> createState() => _HomeScaffoldState();
}

class _HomeScaffoldState extends State<HomeScaffold>
    with WidgetsBindingObserver {
  bool _isStockUser = false;
  bool _isLoadingSession = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    ConnectivityService.instance.startMonitoring();
    OdooSessionManager.getCurrentSession().then((session) {
      ConnectivityService.instance.setCurrentServerUrl(session?.serverUrl);
      if (mounted) {
        setState(() {
          _isStockUser = session?.isStockUser ?? false;
          _isLoadingSession = false;
        });
      }
    });
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      await ReviewService().checkAndShowRating(context);
      await ReviewService().printReviewStats();
    });

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        context.read<CompanyProvider>().initialize();
        context.read<ProfileProvider>().fetchUserProfile();
      }
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    super.didChangeAppLifecycleState(state);
    if (state == AppLifecycleState.resumed) {
      _validateSession();
      if (mounted) {
        context.read<ProfileProvider>().fetchUserProfile(forceRefresh: true);
      }
    }
  }

  Future<void> _validateSession() async {
    try {
      final isValid = await OdooSessionManager.isSessionValid();
      if (!isValid && mounted) {
        Navigator.of(
          context,
        ).pushNamedAndRemoveUntil('/server_setup', (route) => false);
      } else if (mounted) {
        final session = await OdooSessionManager.getCurrentSession();
        if (session != null && session.isStockUser != _isStockUser) {
          setState(() {
            _isStockUser = session.isStockUser;
          });
        }
      }
    } catch (e) {}
  }

  int _index = 1;

  String get _title {
    switch (_index) {
      case 0:
        return 'Operations';
      case 1:
        return 'Scan QR Code';
      case 2:
        return 'Count Inventory';
      default:
        return '';
    }
  }

  Widget get _body {
    switch (_index) {
      case 0:
        return const OperationsPage();
      case 1:
        return const ScanPage();
      case 2:
        return const CountInventoryPage();
      default:
        return const SizedBox.shrink();
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(body: _buildScreenWithAppBar(Container()));
  }

  Widget _buildScreenWithAppBar(Widget screen) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Scaffold(
      appBar: AppBar(
        elevation: 0,
        automaticallyImplyLeading: false,
        title: Text(
          _title,
          style: TextStyle(
            color: isDark ? Colors.white : Colors.black,
            fontWeight: FontWeight.bold,
            fontSize: 16,
          ),
        ),
        actions: _index == 1 ? [] : _buildProfileActions(context),
        backgroundColor: Theme.of(context).scaffoldBackgroundColor,
        foregroundColor: isDark ? Colors.white : Theme.of(context).primaryColor,
        centerTitle: false,
        surfaceTintColor: Colors.transparent,
      ),
      body: _body,
      bottomNavigationBar: SafeArea(
        top: false,
        child: AppBottomNav(
          currentIndex: _index,
          onTabSelected: (i) => setState(() => _index = i),
          onScanPressed: () => setState(() => _index = 1),
        ),
      ),
    );
  }

  List<Widget> _buildProfileActions(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return [
      CompanySelectorWidget(
        onCompanyChanged: () async {
          if (!mounted) return;

          final provider = context.read<CompanyProvider>();
          final companyName =
              provider.selectedCompany?['name']?.toString() ?? 'company';

          try {
            if (!mounted) return;

            CustomSnackbar.showSuccess(
              context,
              'Switched to $companyName',
            );
          } catch (e) {
            if (!mounted) return;

            CustomSnackbar.showError(
              context,
              'Failed to switch company',
            );
          }
        },
      ),
      Container(
        margin: const EdgeInsets.only(right: 8),
        child: Consumer<ProfileProvider>(
          builder: (context, profileProvider, child) {
            final userAvatar = profileProvider.userAvatar;
            final isLoading = profileProvider.isLoading && userAvatar == null;

            return IconButton(
              icon: AnimatedSwitcher(
                duration: const Duration(milliseconds: 200),
                child: isLoading
                    ? SizedBox(
                        key: const ValueKey('avatar_loading'),
                        width: 32,
                        height: 32,
                        child: Shimmer.fromColors(
                          baseColor: isDark
                              ? Colors.grey[700]!
                              : Colors.grey[300]!,
                          highlightColor: isDark
                              ? Colors.grey[600]!
                              : Colors.grey[200]!,
                          child: Container(
                            decoration: BoxDecoration(
                              color: isDark ? Colors.grey[800] : Colors.white,
                              shape: BoxShape.circle,
                            ),
                          ),
                        ),
                      )
                    : (userAvatar != null
                        ? ClipOval(
                            child: Image.memory(
                              profileProvider.userAvatar!,
                              height: 30,
                              width: 30,
                              fit: BoxFit.fill,
                              errorBuilder: (context, error, stackTrace) {
                                return CircleAvatar(
                                  radius: 16,
                                  backgroundColor:
                                      isDark ? Colors.grey[700] : Colors.grey[300],
                                  child: HugeIcon(
                                    icon: HugeIcons.strokeRoundedUserCircle,
                                    size: 30,
                                    color: isDark
                                        ? Colors.grey[500]
                                        : Colors.grey[600],
                                  ),
                                );
                              },
                            ),
                          )
                        : CircleAvatar(
                            key: const ValueKey('avatar_placeholder'),
                            radius: 16,
                            backgroundColor:
                                isDark ? Colors.grey[800] : Colors.grey[300],
                            child: HugeIcon(
                              icon: HugeIcons.strokeRoundedUserCircle,
                              color: isDark ? Colors.white70 : Colors.black54,
                              size: 18,
                            ),
                          )),
              ),
              onPressed: () {
                Navigator.push(
                  context,
                  dynamicRoute(context, const ProfileScreen()),
                ).then((_) {
                  if (mounted) {
                    context.read<ProfileProvider>().fetchUserProfile(
                      forceRefresh: true,
                    );
                  }
                });
              },
            );
          },
        ),
      ),
    ];
  }
}
