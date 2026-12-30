import 'dart:collection';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';

/// The decoded bytes of the pictures on screen, so one picture is decoded once.
///
/// Odoo sends a product's picture as base64 text. `Image.memory(base64Decode(x))`
/// in a `build` decodes it again on every rebuild — on the UI thread — and each
/// time hands Flutter a brand-new byte array, which its image cache cannot
/// recognise as the picture it already has. The picture reloads from nothing and
/// blinks, which is what a tap on a stepper (a rebuild) used to do.
///
/// Keeping the bytes stable makes the cache hit: the same picture comes back
/// synchronously, with no blink.
class Base64ImageCache {
  Base64ImageCache._();

  /// Pictures kept — enough for a screenful of rows and then some. The least
  /// recently used one goes first.
  static const int capacity = 64;

  static final LinkedHashMap<String, Uint8List> _entries =
      LinkedHashMap<String, Uint8List>();

  /// The bytes of [base64Text], decoded the first time and remembered after. Null
  /// when the text is not valid base64.
  static Uint8List? bytesFor(String base64Text) {
    final known = _entries.remove(base64Text);
    if (known != null) {
      // Re-inserted at the end: most recently used.
      _entries[base64Text] = known;
      return known;
    }
    try {
      final bytes = base64Decode(base64Text);
      _entries[base64Text] = bytes;
      if (_entries.length > capacity) _entries.remove(_entries.keys.first);
      return bytes;
    } catch (_) {
      return null;
    }
  }

  /// Forgets everything. For tests.
  static void clear() => _entries.clear();

  /// How many pictures are held. For tests.
  static int get length => _entries.length;
}

/// A picture sent as base64 text, drawn without blinking when its card rebuilds.
///
/// Decoded once ([Base64ImageCache]); drawn at the size it is shown (a product's
/// `image_1920` is decoded at 80 logical pixels, not 1920); kept on screen while a
/// new picture loads (`gaplessPlayback`); and faded in only the first time it
/// appears — a picture already in the cache is there from the first frame.
class Base64Image extends StatelessWidget {
  /// The picture, as base64 text.
  final String data;

  /// How it fills its box.
  final BoxFit fit;

  /// The box's size in logical pixels, so the picture is decoded no larger than
  /// it is shown. Null decodes it at full size.
  final double? width;
  final double? height;

  /// What to show when [data] is not a picture.
  final Widget Function(BuildContext context) errorBuilder;

  const Base64Image({
    super.key,
    required this.data,
    required this.errorBuilder,
    this.fit = BoxFit.cover,
    this.width,
    this.height,
  });

  @override
  Widget build(BuildContext context) {
    final bytes = Base64ImageCache.bytesFor(data);
    if (bytes == null) return errorBuilder(context);

    final pixelRatio = MediaQuery.maybeOf(context)?.devicePixelRatio ?? 1.0;

    return Image.memory(
      bytes,
      fit: fit,
      width: width,
      height: height,
      cacheWidth: width == null ? null : (width! * pixelRatio).round(),
      cacheHeight: width == null && height != null
          ? (height! * pixelRatio).round()
          : null,
      gaplessPlayback: true,
      errorBuilder: (context, error, stack) => errorBuilder(context),
      frameBuilder: (context, child, frame, wasSynchronouslyLoaded) {
        // From the cache: already there. Otherwise ease in once it has decoded.
        if (wasSynchronouslyLoaded) return child;
        return AnimatedOpacity(
          opacity: frame == null ? 0 : 1,
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOut,
          child: child,
        );
      },
    );
  }
}
