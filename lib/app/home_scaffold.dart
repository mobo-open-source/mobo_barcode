import 'package:flutter/material.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:shimmer/shimmer.dart';
import 'package:provider/provider.dart';

import '../core/services/database_expiry_guard.dart';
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
import '../shared/widgets/dialogs/app_update_alert.dart';
import '../shared/widgets/navigation/app_bottom_nav.dart';
import '../shared/widgets/snackbars/custom_snackbar.dart';
import 'package:mobo_barcode/core/theme/app_surfaces.dart';


/// Main scaffold that hosts the bottom navigation and tab-switched pages.
class HomeScaffold extends StatefulWidget {
  const HomeScaffold({super.key});

  @override
  State<HomeScaffold> createState() => _HomeScaffoldState();
}

class _HomeScaffoldState extends State<HomeScaffold>
    with WidgetsBindingObserver {
  bool _isStockUser = false;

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
        });
      }
    });
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      await ReviewService().checkAndShowRating(context);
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
      _expireIfRevokedOnResume();
      // A session left open can outlive its database's subscription. Signs
      // out and says why if so; does nothing when the date cannot be read.
      DatabaseExpiryGuard.onAppResumed();
      if (mounted) {
        context.read<ProfileProvider>().fetchUserProfile();
      }
    }
  }

  /// The session may have been ended in Odoo while the app was away
  /// (Preferences → Devices → Log out); land on the server screen now rather
  /// than at the next refresh. An unreachable server changes nothing.
  Future<void> _expireIfRevokedOnResume() =>
      OdooSessionManager.verifySession();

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
    } catch (_) {
      // Offline or the server is down: keep showing what is already there.
    }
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
    return AppUpdateAlert(
      child: Scaffold(body: _buildScreenWithAppBar(Container())),
    );
  }

  Widget _buildScreenWithAppBar(Widget screen) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Scaffold(
      appBar: AppBar(
        elevation: 0,
        automaticallyImplyLeading: false,
        title: Text(
          _title,
          style: Theme.of(context).textTheme.titleLarge?.copyWith(
            fontWeight: FontWeight.w600,
            color: isDark ? Colors.white : Colors.black87,
          ),
        ),
        actions: _index == 1 ? [] : _buildProfileActions(context),
        backgroundColor: Theme.of(context).scaffoldBackgroundColor,
        foregroundColor: isDark ? Colors.white : Theme.of(context).primaryColor,
        centerTitle: false,
        surfaceTintColor: Colors.transparent,
      ),
      body: _body,
      bottomNavigationBar: AppBottomNav(
        currentIndex: _index,
        onTabSelected: (i) => setState(() => _index = i),
        onScanPressed: () => setState(() => _index = 1),
      ),
    );
  }

  List<Widget> _buildProfileActions(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final surfaces = context.surfaces;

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
                              color: surfaces.card,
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
                                      surfaces.cardMuted,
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
                                surfaces.cardMuted,
                            child: HugeIcon(
                              icon: HugeIcons.strokeRoundedUserCircle,
                              color: surfaces.textSecondary,
                              size: 18,
                            ),
                          )),
              ),
              onPressed: () {
                Navigator.push(
                  context,
                  dynamicRoute(context, const ProfileScreen()),
                ).then((_) {
                  if (context.mounted) {
                    context.read<ProfileProvider>().fetchUserProfile();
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
