import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/services/error_manager.dart';
import '../widgets/empty_state.dart';
import '../widgets/errors/universal_error_widget.dart';
import 'detail_load_guard.dart';
import 'detail_widgets.dart';

/// The body of a detail screen that loads one record: a skeleton while it
/// loads, the record when it is in, and — for each way it can go wrong — the
/// right screen.
///
///  * the first load fails: a full-screen error with Retry
///    ([UniversalErrorWidget], which tells offline from a server fault);
///  * the record is gone ([RecordNotFoundException]): a "not found" screen —
///    retrying cannot help;
///  * a *refresh* fails with the record on screen: the record stays, under a
///    strip saying it may be out of date. A lost connection must not wipe what
///    the operator is reading;
///  * the connection comes back after a network failure: it loads again by
///    itself.
///
/// Pull-to-refresh is built in. [load] should go through [DetailLoadGuard.run]
/// so a missing network fails at once and a silent server times out.
class AsyncDetailView<T> extends StatefulWidget {
  const AsyncDetailView({
    super.key,
    required this.load,
    required this.builder,
    required this.notFoundTitle,
    required this.notFoundMessage,
    this.skeletonTitle,
    this.skeletonCardRows = const [3, 2],
  });

  /// Reads the record.
  final Future<T> Function() load;

  /// The loaded record, as a scrollable (a `ListView`) — it is wrapped in the
  /// pull-to-refresh.
  final Widget Function(BuildContext context, T data) builder;

  final String notFoundTitle;
  final String notFoundMessage;

  /// The record's name when the scan already knew it, shown while it loads.
  final String? skeletonTitle;
  final List<int> skeletonCardRows;

  @override
  State<AsyncDetailView<T>> createState() => _AsyncDetailViewState<T>();
}

class _AsyncDetailViewState<T> extends State<AsyncDetailView<T>> {
  /// The record on screen; null until the first load succeeds.
  T? _data;
  bool _hasData = false;

  /// Why the first load failed. Shown as a full-screen error, and only while
  /// there is nothing to show instead.
  Object? _error;

  /// Why the latest *refresh* failed. The record stays on screen with a strip
  /// saying it may be out of date.
  Object? _staleError;

  /// Counts loads, so an answer that arrives after a newer load started (a
  /// quick double refresh, a Retry on top of a slow request) is dropped rather
  /// than put old data back.
  int _generation = 0;

  StreamSubscription<bool>? _onlineSub;

  @override
  void initState() {
    super.initState();
    _onlineSub = DetailLoadGuard.onlineChanges().listen(_onOnlineChanged);
    _load();
  }

  @override
  void dispose() {
    _onlineSub?.cancel();
    super.dispose();
  }

  /// When the connection comes back, a load that failed for want of it is tried
  /// again by itself — nobody has to notice the network is back and tap.
  void _onOnlineChanged(bool online) {
    if (!online || !mounted) return;
    final failed = _hasData ? _staleError : _error;
    if (failed != null && _isNetworkFailure(failed)) _load();
  }

  static bool _isNetworkFailure(Object error) =>
      ErrorManager.analyzeError(error).type == ErrorType.network;

  /// Reads the record. Completes when the answer is in, whichever way it went —
  /// a failure is drawn by the view, never thrown into a pull-to-refresh.
  Future<void> _load() async {
    final generation = ++_generation;
    if (!_hasData && _error != null) {
      // A retry shows the skeleton again, not the failure it is retrying.
      setState(() {
        _error = null;
      });
    }
    try {
      final data = await widget.load();
      if (!mounted || generation != _generation) return;
      setState(() {
        _data = data;
        _hasData = true;
        _error = null;
        _staleError = null;
      });
    } catch (e) {
      if (!mounted || generation != _generation) return;
      setState(() {
        if (_hasData) {
          _staleError = e;
        } else {
          _error = e;
        }
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_hasData) {
      return Column(
        children: [
          if (_staleError != null)
            StaleDataStrip(
              reason: ErrorManager.analyzeError(_staleError!).title,
              onRetry: _load,
            ),
          Expanded(
            child: RefreshIndicator(
              onRefresh: _load,
              child: widget.builder(context, _data as T),
            ),
          ),
        ],
      );
    }

    final error = _error;
    if (error is RecordNotFoundException) {
      return Center(
        child: EmptyState(
          icon: Icons.search_off_rounded,
          title: widget.notFoundTitle,
          subtitle: widget.notFoundMessage,
          actionLabel: 'Go Back',
          onAction: () => Navigator.of(context).maybePop(),
        ),
      );
    }
    if (error != null) {
      return UniversalErrorWidget(error: error, onRetry: _load);
    }
    return DetailSkeleton(
      title: widget.skeletonTitle,
      cardRows: widget.skeletonCardRows,
    );
  }
}
