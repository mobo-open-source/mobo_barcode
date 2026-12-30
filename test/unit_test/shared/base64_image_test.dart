import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_barcode/core/theme/app_theme.dart';
import 'package:mobo_barcode/features/count/model/inventory_item_model.dart';
import 'package:mobo_barcode/features/count/providers/count_provider.dart';
import 'package:mobo_barcode/features/count/widgets/inventory_item_widget.dart';
import 'package:mobo_barcode/shared/widgets/images/base64_image.dart';
import 'package:provider/provider.dart';

import '../features/count/services/mock_count_services.dart';

/// A product's picture arrives as base64 text. It used to be decoded in `build`,
/// so every rebuild — a tap on a stepper — handed Flutter a new byte array it
/// could not match to the picture it already had: the image reloaded and blinked.
void main() {
  // A 1x1 PNG.
  const png =
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==';

  setUp(Base64ImageCache.clear);

  group('Base64ImageCache', () {
    test('decodes a picture once and returns the same bytes after', () {
      final first = Base64ImageCache.bytesFor(png);
      final second = Base64ImageCache.bytesFor(png);

      expect(first, isNotNull);
      expect(identical(first, second), isTrue,
          reason: 'stable bytes are what lets Flutter\'s image cache hit');
      expect(Base64ImageCache.length, 1);
    });

    test('an equal string that is a different object finds the same bytes', () {
      final first = Base64ImageCache.bytesFor(png);
      // What a reload from the server gives: the same text, a new String.
      final reloaded = Base64ImageCache.bytesFor(String.fromCharCodes(png.codeUnits));

      expect(identical(first, reloaded), isTrue);
    });

    test('text that is not base64 is not a picture, and does not throw', () {
      expect(Base64ImageCache.bytesFor('not base64 !!'), isNull);
      expect(Base64ImageCache.length, 0);
    });

    test('keeps the most recently used pictures, dropping the least', () {
      final pictures = [
        for (var i = 0; i <= Base64ImageCache.capacity; i++)
          // Distinct, valid base64.
          'AAAA${(i).toRadixString(16).padLeft(4, 'A')}',
      ];
      final firstBytes = Base64ImageCache.bytesFor(pictures.first);
      for (final p in pictures.skip(1)) {
        Base64ImageCache.bytesFor(p);
      }

      expect(Base64ImageCache.length, Base64ImageCache.capacity);
      // The oldest was dropped: asking again decodes it anew.
      expect(identical(Base64ImageCache.bytesFor(pictures.first), firstBytes),
          isFalse);
    });

    test('using a picture keeps it from being the one dropped', () {
      final keep = Base64ImageCache.bytesFor('AAAAAAAA');
      for (var i = 1; i < Base64ImageCache.capacity; i++) {
        Base64ImageCache.bytesFor('AAAA${i.toRadixString(16).padLeft(4, 'A')}');
      }
      Base64ImageCache.bytesFor('AAAAAAAA'); // used again: now the newest
      Base64ImageCache.bytesFor('BBBBBBBB'); // pushes one out

      expect(identical(Base64ImageCache.bytesFor('AAAAAAAA'), keep), isTrue);
    });
  });

  Widget host(Widget child) => MaterialApp(
    theme: AppTheme.lightTheme.copyWith(splashFactory: InkRipple.splashFactory),
    home: Scaffold(body: Center(child: child)),
  );

  group('Base64Image', () {
    testWidgets('rebuilding does not change the picture Flutter is given',
        (tester) async {
      Widget build() => host(
        Base64Image(
          data: png,
          width: 80,
          height: 80,
          errorBuilder: (_) => const Text('error'),
        ),
      );

      await tester.pumpWidget(build());
      final before = tester.widget<Image>(find.byType(Image)).image;
      await tester.pumpWidget(build());
      await tester.pumpWidget(build());
      final after = tester.widget<Image>(find.byType(Image)).image;

      expect(after, equals(before),
          reason: 'an equal provider is a cache hit: no reload, no blink');
    });

    testWidgets('keeps the old picture up while a new one loads', (tester) async {
      await tester.pumpWidget(
        host(
          Base64Image(data: png, errorBuilder: (_) => const Text('error')),
        ),
      );

      expect(tester.widget<Image>(find.byType(Image)).gaplessPlayback, isTrue);
    });

    testWidgets('is decoded at the size it is shown, not at full size',
        (tester) async {
      tester.view.devicePixelRatio = 3.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        host(
          Base64Image(
            data: png,
            width: 80,
            height: 80,
            errorBuilder: (_) => const Text('error'),
          ),
        ),
      );

      final provider = tester.widget<Image>(find.byType(Image)).image;
      expect(provider, isA<ResizeImage>());
      expect((provider as ResizeImage).width, 240, reason: '80 logical px x 3');
    });

    testWidgets('shows the error widget for something that is not a picture',
        (tester) async {
      await tester.pumpWidget(
        host(
          Base64Image(data: 'not base64 !!', errorBuilder: (_) => const Text('error')),
        ),
      );

      expect(find.text('error'), findsOneWidget);
      expect(find.byType(Image), findsNothing);
    });
  });

  group('the item card', () {
    InventoryItem item(double quantity) => InventoryItem(
      id: 1,
      productId: 11,
      locationId: 4,
      name: 'Office Chair',
      productCode: '[FURN_7777]',
      quantity: quantity,
      theoreticalQuantity: 34,
      image: png,
    );

    testWidgets('a change of quantity does not reload its picture',
        (tester) async {
      Widget build(double quantity) => ChangeNotifierProvider<CountProvider>.value(
        value: CountProvider(MockCountServices()),
        child: host(
          InventoryItemWidget(item: item(quantity), onQuantityChanged: (_) {}),
        ),
      );

      await tester.pumpWidget(build(0));
      final before = tester.widget<Image>(find.byType(Image)).image;

      await tester.pumpWidget(build(1));
      await tester.pumpWidget(build(2));
      final after = tester.widget<Image>(find.byType(Image)).image;

      expect(after, equals(before));
      expect(find.text('2'), findsOneWidget, reason: 'the quantity did change');
    });
  });
}
