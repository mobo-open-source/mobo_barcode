import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:mobo_barcode/core/theme/app_surfaces.dart';
import 'package:mobo_barcode/core/theme/app_theme.dart';
import 'package:mobo_barcode/shared/widgets/forms/app_input.dart';
import 'package:mobo_barcode/shared/widgets/forms/form_parts.dart';

/// The look of every text field in the app: the profile screen's — filled, 12
/// radius, no outline until it is typed in.
void main() {
  Future<void> host(WidgetTester tester, Widget child, {ThemeData? theme}) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: theme ?? AppTheme.lightTheme,
        themeAnimationDuration: Duration.zero,
        home: Scaffold(body: Center(child: child))),
    );
    await tester.pump();
  }

  BoxDecoration boxOf(WidgetTester tester) {
    final container = tester.widget<Container>(
      find.descendant(of: find.byType(AppInputBox), matching: find.byType(Container)).first,
    );
    return container.decoration! as BoxDecoration;
  }

  group('a plain text field', () {
    Future<InputDecoration> decorationIn(WidgetTester tester, ThemeData theme) async {
      late InputDecoration decoration;
      await host(
        tester,
        Builder(
          builder: (context) {
            decoration = AppInput.decoration(context, hint: 'Email', icon: HugeIcons.strokeRoundedMail01);
            return const SizedBox();
          },
        ),
        theme: theme,
      );
      return decoration;
    }

    testWidgets('is filled with the input colour, in either theme', (tester) async {
      final light = await decorationIn(tester, AppTheme.lightTheme);
      expect(light.filled, isTrue);
      expect(light.fillColor, AppSurfaces.light.inputFill);
      final dark = await decorationIn(tester, AppTheme.darkTheme);
      expect(dark.fillColor, AppSurfaces.dark.inputFill);
    });

    testWidgets('has no outline at rest and the brand colour\'s while typed in', (tester) async {
      final decoration = await decorationIn(tester, AppTheme.lightTheme);

      expect((decoration.enabledBorder! as OutlineInputBorder).borderSide.color, Colors.transparent);
      expect((decoration.border! as OutlineInputBorder).borderSide.color, Colors.transparent);
      final focused = decoration.focusedBorder! as OutlineInputBorder;
      expect(focused.borderSide.color, AppTheme.lightTheme.primaryColor);
      expect(focused.borderSide.width, 1);
      expect(focused.borderRadius, BorderRadius.circular(12));
    });

    testWidgets('has a red outline for an error', (tester) async {
      final decoration = await decorationIn(tester, AppTheme.lightTheme);

      expect((decoration.errorBorder! as OutlineInputBorder).borderSide.color, AppSurfaces.light.danger);
    });

    testWidgets('puts the icon where the profile\'s is, and says its hint in grey italic', (tester) async {
      final decoration = await decorationIn(tester, AppTheme.lightTheme);

      expect(decoration.prefixIcon, isNotNull);
      expect(decoration.hintStyle!.fontStyle, FontStyle.italic);
      expect(decoration.hintStyle!.fontSize, 16);
    });

    testWidgets('a muted one is greyed', (tester) async {
      late InputDecoration decoration;
      await host(
        tester,
        Builder(
          builder: (context) {
            decoration = AppInput.decoration(context, enabled: false);
            return const SizedBox();
          },
        ),
      );

      expect(decoration.fillColor, AppSurfaces.light.cardMuted);
    });
  });

  group('the box', () {
    testWidgets('is the same box: filled, 12 radius, no outline', (tester) async {
      await host(
        tester,
        Builder(
          builder: (context) => AppInputBox(
            icon: HugeIcons.strokeRoundedUser,
            child: TextField(decoration: AppInput.bare(context)),
          ),
        ),
      );

      final box = boxOf(tester);
      expect(box.color, AppSurfaces.light.inputFill);
      expect(box.borderRadius, BorderRadius.circular(12));
      expect((box.border! as Border).top.color, Colors.transparent);
    });

    testWidgets('takes the brand colour\'s outline while the field in it has the focus', (tester) async {
      final focus = FocusNode();
      addTearDown(focus.dispose);
      await host(
        tester,
        Builder(
          builder: (context) => AppInputBox(
            child: TextField(focusNode: focus, decoration: AppInput.bare(context)),
          ),
        ),
      );

      await tester.tap(find.byType(TextField));
      await tester.pump();
      expect((boxOf(tester).border! as Border).top.color, AppTheme.lightTheme.primaryColor);

      focus.unfocus();
      await tester.pump();
      expect((boxOf(tester).border! as Border).top.color, Colors.transparent);
    });

    testWidgets('a muted one is the read-only grey, and an error is red', (tester) async {
      await host(tester, const AppInputBox(muted: true, child: Text('x')));
      expect(boxOf(tester).color, AppSurfaces.light.cardMuted);

      await host(tester, const AppInputBox(error: true, child: Text('x')));
      expect((boxOf(tester).border! as Border).top.color, AppSurfaces.light.danger);
    });

    testWidgets('a read-only field has the same box, with a lock', (tester) async {
      await host(
        tester,
        ReadOnlyField(icon: HugeIcons.strokeRoundedLocation01, text: 'WH/Stock', hint: 'Location'),
      );

      expect(boxOf(tester).color, AppSurfaces.light.cardMuted);
      expect(find.text('WH/Stock'), findsOneWidget);
    });
  });
}
