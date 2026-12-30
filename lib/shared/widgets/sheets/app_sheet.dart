import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../core/theme/app_surfaces.dart';
import '../bottom_action_bar.dart';
import '../forms/busy_lock.dart';

/// The frame of the app's form sheets — Add Product, Edit Count, Producing: the
/// same title and close button, the same room around the fields, the same Discard
/// and Confirm at the bottom, and the same way of riding on the keyboard.
///
/// It is a bottom sheet of a height of its own: the fields scroll inside it, and
/// its buttons stay in view. With the keyboard up it sits on top of it and takes
/// what room is left. Open it with [show].
class AppSheet extends StatelessWidget {
  /// How much of the screen a sheet opens to.
  static const double openFraction = 0.75;

  /// The sheet's title.
  final String title;

  /// A line under the title — what the sheet is about.
  final String? subtitle;

  /// The fields. They scroll.
  final Widget body;

  /// The buttons under the fields; they do not scroll. Told whether the keyboard
  /// is up, so a sheet can put away what it can do without.
  final Widget Function(BuildContext context, bool keyboardOpen) footer;

  /// Whether the sheet is a fixed part of the screen ([openFraction]) or only as
  /// tall as its fields, up to that. A form that loads and grows is fixed, so it
  /// does not resize as it does; a short one fits.
  final bool fixedHeight;

  /// What the keys of the sheet's parts start with: `<prefix>-sheet`,
  /// `<prefix>-scroll` and `<prefix>-close`.
  final String keyPrefix;

  /// Called when the close button is pressed. Pops the sheet by default.
  final VoidCallback? onClose;

  /// Whether the sheet is working — saving, or generating something the form
  /// is about to show. While it is, the fields can't be touched, focused or
  /// typed into, and the close button and the back gesture do nothing: what is
  /// being saved is what was in the form when it started, and the form must not
  /// be able to drift from it. (The footer's own buttons are the caller's; see
  /// [SheetActions.busy].)
  final bool busy;

  const AppSheet({
    super.key,
    required this.title,
    required this.body,
    required this.footer,
    this.subtitle,
    this.fixedHeight = true,
    this.keyPrefix = 'sheet',
    this.onClose,
    this.busy = false,
  });

  /// How tall the sheet is: [openFraction] of the screen — never the whole of it —
  /// or, with the keyboard up, what is left above it.
  static double heightFor(MediaQueryData media) {
    final room =
        media.size.height - media.padding.top - media.viewInsets.bottom - 8;
    final opened = media.size.height * openFraction;
    return math.max(0, opened < room ? opened : room);
  }

  /// Opens a sheet over [context]'s screen. Completes with what it was popped
  /// with.
  static Future<T?> show<T>(
    BuildContext context, {
    required WidgetBuilder builder,
  }) {
    return showModalBottomSheet<T>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      // A sheet sets its own height (see [heightFor]) and rides on the keyboard.
      builder: builder,
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final surfaces = context.surfaces;
    // A modal sheet is built with the status bar taken off its padding, but it has
    // to stay clear of it: the top inset is read from the screen itself.
    final inherited = MediaQuery.of(context);
    final statusBar = MediaQueryData.fromView(View.of(context)).padding.top;
    final media = inherited.copyWith(
      padding: inherited.padding.copyWith(
        top: math.max(inherited.padding.top, statusBar),
      ),
    );
    final isTablet = media.size.width >= 600;
    final padding = isTablet ? 32.0 : 20.0;
    final keyboard = media.viewInsets.bottom;
    final height = heightFor(media);
    final sides = EdgeInsets.symmetric(horizontal: padding);

    // The fields scroll across the whole width of the sheet, with the side room
    // inside the scroll area: what is lifted off the page by a shadow, such as a
    // dropdown list, can cast it sideways into that room rather than have it cut
    // off at the edge of the fields.
    final scroll = SingleChildScrollView(
      key: Key('$keyPrefix-scroll'),
      padding: EdgeInsets.symmetric(horizontal: padding),
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      // Always draggable: a drag that puts the keyboard away grows the sheet
      // until the fields fit, and a scroll view that stops being draggable
      // mid-drag starts the overscroll stretch's animation during layout —
      // Flutter's "Build scheduled during frame".
      physics: const AlwaysScrollableScrollPhysics(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          BusyLock(busy: busy, child: body),
          // A little room under the last field, so it can be brought up clear of
          // the keyboard.
          AnimatedContainer(
            duration: const Duration(milliseconds: 200),
            height: keyboard > 0 ? 24 : 8,
          ),
        ],
      ),
    );

    final content = Column(
      mainAxisSize: fixedHeight ? MainAxisSize.max : MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: sides,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleLarge?.copyWith(
                    fontWeight: FontWeight.bold,
                    fontSize: isTablet ? 22 : 20,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              InkWell(
                key: Key('$keyPrefix-close'),
                onTap: busy ? null : (onClose ?? () => Navigator.pop(context)),
                customBorder: const CircleBorder(),
                child: Container(
                  padding: const EdgeInsets.all(8),
                  child: Icon(
                    Icons.close,
                    size: 20,
                    color: busy ? surfaces.iconMuted : null,
                  ),
                ),
              ),
            ],
          ),
        ),
        if (subtitle != null) ...[
          const SizedBox(height: 4),
          Padding(
            padding: sides,
            child: Text(
              subtitle!,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 14, color: surfaces.textSecondary),
            ),
          ),
        ],
        const SizedBox(height: 20),
        if (fixedHeight) Expanded(child: scroll) else Flexible(child: scroll),
        Padding(
          padding: EdgeInsets.only(
            left: padding,
            right: padding,
            top: 12,
            bottom: keyboard > 0 ? 12 : math.max(media.padding.bottom, 16),
          ),
          child: footer(context, keyboard > 0),
        ),
      ],
    );

    // The sheet sits on the keyboard, at a height of its own: nothing resizes as
    // fields load or a list opens.
    return PopScope(
      // The back gesture and a tap on the barrier go through here; while the
      // sheet is working there is nothing to leave through.
      canPop: !busy,
      child: Padding(
        padding: EdgeInsets.only(bottom: keyboard),
        child: ConstrainedBox(
          key: Key('$keyPrefix-sheet'),
          constraints: BoxConstraints(
            minHeight: fixedHeight ? height : 0,
            maxHeight: height,
          ),
          child: Container(
            decoration: BoxDecoration(
              // White, like the profile screen's dialogs: its fields are the profile
              // screen's boxes, and they sit on it as they do there.
              color: surfaces.card,
              borderRadius: const BorderRadius.vertical(
                top: Radius.circular(24),
              ),
            ),
            padding: EdgeInsets.only(top: isTablet ? 28 : 20),
            child: content,
          ),
        ),
      ),
    );
  }
}

/// The buttons at the bottom of a form sheet: Discard (unless [showDiscard] is
/// false), and Confirm — which reads "Saving..." and spins while it works, and
/// is dim until there is something to confirm.
class SheetActions extends StatelessWidget {
  final VoidCallback? onConfirm;
  final VoidCallback? onDiscard;

  /// Whether the save is running.
  final bool busy;

  final String confirmLabel;
  final String discardLabel;

  /// Whether the Discard button is drawn; false leaves Confirm full width.
  final bool showDiscard;

  /// What the keys of the two buttons start with: `<prefix>-discard` and
  /// `<prefix>-confirm`.
  final String keyPrefix;

  const SheetActions({
    super.key,
    required this.onConfirm,
    required this.onDiscard,
    this.busy = false,
    this.confirmLabel = 'Confirm',
    this.discardLabel = 'Discard',
    this.showDiscard = true,
    this.keyPrefix = 'sheet',
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        if (showDiscard) ...[
          Expanded(
            child: BottomActionBar.outlined(
              key: Key('$keyPrefix-discard'),
              onPressed: busy ? null : onDiscard,
              icon: const SizedBox.shrink(),
              label: discardLabel,
            ),
          ),
          const SizedBox(width: 12),
        ],
        Expanded(
          child: BottomActionBar.filled(
            context,
            key: Key('$keyPrefix-confirm'),
            onPressed: onConfirm,
            // While saving: the dots wave beside "Saving...".
            icon: busy
                ? BottomActionBar.dotsWave(Colors.white)
                : const SizedBox.shrink(),
            label: busy ? 'Saving...' : confirmLabel,
            working: busy,
          ),
        ),
      ],
    );
  }
}
