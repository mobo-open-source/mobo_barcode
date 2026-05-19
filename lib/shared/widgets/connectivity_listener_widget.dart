import 'package:flutter/material.dart';
import '../../core/services/offline_error_handler.dart';

/// A widget that wraps the app and listens to connectivity changes globally.
/// Shows snackbar notifications when connectivity changes occur.
class ConnectivityListenerWidget extends StatefulWidget {
  final Widget child;

  const ConnectivityListenerWidget({super.key, required this.child});

  @override
  State<ConnectivityListenerWidget> createState() =>
      _ConnectivityListenerWidgetState();
}

class _ConnectivityListenerWidgetState
    extends State<ConnectivityListenerWidget> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        OfflineErrorHandler.instance.initialize(context);
      }
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    OfflineErrorHandler.instance.updateContext(context);
  }

  @override
  void dispose() {
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return widget.child;
  }
}
