import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:mobo_barcode/features/profile/pages/profile_detail_screen.dart';
import 'package:mobo_barcode/features/profile/providers/profile_provider.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Regression: typing into a profile field and then closing the keyboard (or
/// pressing Enter, which does the same) put the previously saved value back.
/// The screen reads `MediaQuery`, so every keyboard change reaches its
/// `didChangeDependencies`, which used to reload all fields from the saved
/// profile unconditionally.
void main() {
  Map<String, dynamic> profile({String name = 'Anagha', String? phone}) => {
        'id': 7,
        'name': name,
        'email': 'anagha@example.com',
        'phone': phone ?? '+91 98765 43210',
        'mobile': '9876543210',
        'website': 'https://example.com',
        'function': 'Developer',
        'partner_id': [3, name],
      };

  Future<ProfileProvider> providerWith(Map<String, dynamic> data) async {
    SharedPreferences.setMockInitialValues({'user_profile': jsonEncode(data)});
    final provider = ProfileProvider();
    await provider.loadCachedUser();
    return provider;
  }

  Future<void> pumpScreen(WidgetTester tester, ProfileProvider provider) async {
    GoogleFonts.config.allowRuntimeFetching = false;
    await tester.pumpWidget(
      MaterialApp(
        // The default ripple loads a shader asset that unit tests do not have.
        theme: ThemeData(splashFactory: NoSplash.splashFactory),
        home: ChangeNotifierProvider<ProfileProvider>.value(
          value: provider,
          child: const ProfileDetailScreen(),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
  }

  /// The text of every editable row, in the order they are on screen.
  List<String> texts(WidgetTester tester) => tester
      .widgetList<EditableText>(find.byType(EditableText))
      .map((field) => field.controller.text)
      .toList();

  /// The fields only exist in edit mode; view mode shows plain text.
  Future<void> startEditing(WidgetTester tester) async {
    await tester.tap(find.text('Edit'));
    await tester.pump();
    await tester.pump();
  }

  Future<void> openKeyboardThenClose(WidgetTester tester) async {
    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    await tester.pump();
    tester.view.resetViewInsets();
    await tester.pump();
  }

  testWidgets('the saved profile fills the six fields', (tester) async {
    addTearDown(tester.view.reset);
    await pumpScreen(tester, await providerWith(profile()));
    await startEditing(tester);

    expect(
      texts(tester),
      containsAll(<String>[
        'Anagha',
        'anagha@example.com',
        '+91 98765 43210',
        '9876543210',
        'https://example.com',
        'Developer',
      ]),
    );
  });

  testWidgets('typed text survives the keyboard opening and closing',
      (tester) async {
    addTearDown(tester.view.reset);
    await pumpScreen(tester, await providerWith(profile()));
    await startEditing(tester);

    // Values each row accepts: the email and phone rows filter what they are
    // given, so arbitrary text would not come back unchanged.
    const typed = [
      'Typed Name',
      'typed@example.com',
      '555-1234567',
      '555-7654321',
      'https://typed.example.com',
      'Typed Title',
    ];
    final fields = find.byType(EditableText);
    expect(fields.evaluate().length, greaterThanOrEqualTo(typed.length));
    for (var i = 0; i < typed.length; i++) {
      await tester.enterText(fields.at(i), typed[i]);
    }
    await tester.pump();

    await openKeyboardThenClose(tester);

    expect(texts(tester), typed);
  });

  testWidgets('pressing Enter does not bring the old value back',
      (tester) async {
    addTearDown(tester.view.reset);
    await pumpScreen(tester, await providerWith(profile()));
    await startEditing(tester);

    final name = find.byType(EditableText).first;
    await tester.enterText(name, 'Changed Name');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await openKeyboardThenClose(tester);
    await tester.pump();

    expect(tester.widget<EditableText>(name).controller.text, 'Changed Name');
  });

  testWidgets('a theme change while editing keeps the typed text',
      (tester) async {
    addTearDown(tester.view.reset);
    await pumpScreen(tester, await providerWith(profile()));
    await startEditing(tester);
    await tester.enterText(find.byType(EditableText).first, 'Changed Name');

    tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
    addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
    await tester.pump();

    expect(
      tester.widget<EditableText>(find.byType(EditableText).first).controller.text,
      'Changed Name',
    );
  });

  testWidgets('Cancel puts the saved values back', (tester) async {
    addTearDown(tester.view.reset);
    await pumpScreen(tester, await providerWith(profile()));
    await startEditing(tester);
    await tester.enterText(find.byType(EditableText).first, 'Changed Name');

    await tester.tap(find.text('Cancel'));
    await tester.pump();
    await startEditing(tester);

    expect(texts(tester), contains('Anagha'));
    expect(texts(tester), isNot(contains('Changed Name')));
  });

  testWidgets('a profile that arrives while not editing is shown',
      (tester) async {
    addTearDown(tester.view.reset);
    final provider = await providerWith(profile());
    await pumpScreen(tester, provider);

    SharedPreferences.setMockInitialValues({
      'user_profile': jsonEncode(profile(name: 'Renamed Elsewhere')),
    });
    await provider.loadCachedUser();
    await tester.pump();
    await tester.pump();
    await startEditing(tester);

    expect(texts(tester), contains('Renamed Elsewhere'));
  });

  testWidgets('a profile that arrives mid-edit does not touch what was typed',
      (tester) async {
    addTearDown(tester.view.reset);
    final provider = await providerWith(profile());
    await pumpScreen(tester, provider);
    await startEditing(tester);
    await tester.enterText(find.byType(EditableText).first, 'Changed Name');

    SharedPreferences.setMockInitialValues({
      'user_profile': jsonEncode(profile(name: 'Renamed Elsewhere')),
    });
    await provider.loadCachedUser();
    await tester.pump();
    await tester.pump();

    expect(
      tester.widget<EditableText>(find.byType(EditableText).first).controller.text,
      'Changed Name',
    );
  });

  group('email and phone validation', () {
    // Rows are in the order name, email, phone, mobile, website, job title.
    const email = 1, phone = 2, mobile = 3;

    EditableText field(WidgetTester tester, int index) =>
        tester.widget<EditableText>(find.byType(EditableText).at(index));

    /// The message shown under a field. The field itself also carries the text
    /// as a zero-size `errorText`, so a plain text search finds it twice.
    Finder shown(String message) => find.byWidgetPredicate(
          (widget) =>
              widget is Text &&
              widget.data == message &&
              widget.style?.fontSize == 12,
        );

    /// Any validation message on screen.
    Finder anyShown() => find.byWidgetPredicate(
          (widget) =>
              widget is Text &&
              widget.style?.fontSize == 12 &&
              widget.style?.color == Colors.red[400],
        );

    Future<void> editing(WidgetTester tester) async {
      addTearDown(tester.view.reset);
      await pumpScreen(tester, await providerWith(profile()));
      await startEditing(tester);
    }

    testWidgets('the saved values, valid as they are, raise no error',
        (tester) async {
      await editing(tester);

      expect(anyShown(), findsNothing);
    });

    testWidgets('a malformed email shows why, under the field', (tester) async {
      await editing(tester);

      await tester.enterText(find.byType(EditableText).at(email), 'name@');
      await tester.pump();

      expect(
        shown('Enter the domain after the @, like example.com'),
        findsOneWidget,
      );
    });

    testWidgets('a valid email, plus-addressing included, shows no error',
        (tester) async {
      await editing(tester);

      await tester.enterText(
        find.byType(EditableText).at(email),
        'name+tag@studio.photography',
      );
      await tester.pump();

      expect(anyShown(), findsNothing);
    });

    testWidgets('spaces cannot be typed into the email', (tester) async {
      await editing(tester);

      await tester.enterText(
        find.byType(EditableText).at(email),
        'na me @ example.com',
      );
      await tester.pump();

      expect(field(tester, email).controller.text, 'name@example.com');
    });

    testWidgets('letters cannot be typed into a phone number', (tester) async {
      await editing(tester);

      await tester.enterText(
        find.byType(EditableText).at(phone),
        '+91 98765-abc 43210',
      );
      await tester.pump();

      expect(field(tester, phone).controller.text, '+91 98765- 43210');
    });

    testWidgets('a mobile number is checked the same way', (tester) async {
      await editing(tester);

      await tester.enterText(find.byType(EditableText).at(mobile), '12');
      await tester.pump();

      expect(
        shown('Phone number is too short (at least 7 digits)'),
        findsOneWidget,
      );
    });

    testWidgets('a phone number with a misplaced + says so', (tester) async {
      await editing(tester);

      await tester.enterText(
        find.byType(EditableText).at(phone),
        '91+9876543210',
      );
      await tester.pump();

      expect(
        shown("Use '+' only once, at the start of the number"),
        findsOneWidget,
      );
    });

    testWidgets('fixing the value clears the message', (tester) async {
      await editing(tester);
      await tester.enterText(find.byType(EditableText).at(email), 'name@');
      await tester.pump();
      expect(anyShown(), findsOneWidget);

      await tester.enterText(
        find.byType(EditableText).at(email),
        'name@example.com',
      );
      await tester.pump();

      expect(anyShown(), findsNothing);
    });

    testWidgets('a saved value that breaks the rules is left alone until edited',
        (tester) async {
      addTearDown(tester.view.reset);
      // Odoo accepts any text here, so an older record can hold this.
      await pumpScreen(
        tester,
        await providerWith(profile(phone: '1234')),
      );
      await startEditing(tester);

      expect(anyShown(), findsNothing);

      await tester.enterText(find.byType(EditableText).at(phone), '12345');
      await tester.pump();

      expect(
        shown('Phone number is too short (at least 7 digits)'),
        findsOneWidget,
      );
    });

    testWidgets('changing something else is not blocked by an old value',
        (tester) async {
      addTearDown(tester.view.reset);
      await pumpScreen(tester, await providerWith(profile(phone: '1234')));
      await startEditing(tester);
      await tester.enterText(find.byType(EditableText).first, 'Changed Name');
      await tester.pump();

      // The form is valid, so Save gets past validation instead of stopping
      // at the "fix the validation errors" message.
      await tester.tap(find.text('Save'));
      await tester.pump();

      expect(
        find.text('Please fix the validation errors before saving'),
        findsNothing,
      );
    });

    testWidgets('Save is refused while the email is invalid', (tester) async {
      await editing(tester);
      await tester.enterText(
        find.byType(EditableText).at(email),
        'not-an-email',
      );
      await tester.pump();

      await tester.tap(find.text('Save'));
      await tester.pump();

      expect(
        find.text('Please fix the validation errors before saving'),
        findsOneWidget,
      );
      // Still editing: nothing was sent.
      expect(find.text('Save'), findsOneWidget);
    });

    testWidgets('an empty name says it is required, under the field',
        (tester) async {
      await editing(tester);

      await tester.enterText(find.byType(EditableText).first, '');
      await tester.pump();

      expect(shown('Full Name is required'), findsOneWidget);
    });

    testWidgets('an empty email says it is required, under the field',
        (tester) async {
      await editing(tester);

      await tester.enterText(find.byType(EditableText).at(email), '');
      await tester.pump();

      expect(shown('Email is required'), findsOneWidget);
    });

    testWidgets('a name of only spaces counts as empty', (tester) async {
      await editing(tester);

      await tester.enterText(find.byType(EditableText).first, '   ');
      await tester.pump();

      expect(shown('Full Name is required'), findsOneWidget);
    });

    testWidgets('Save is refused while the name is empty', (tester) async {
      await editing(tester);
      await tester.enterText(find.byType(EditableText).first, '');
      await tester.pump();

      await tester.tap(find.text('Save'));
      await tester.pump();

      expect(
        find.text('Please fix the validation errors before saving'),
        findsOneWidget,
      );
      // Still editing: nothing was sent.
      expect(find.text('Save'), findsOneWidget);
    });

    testWidgets('Save is refused while the email is empty', (tester) async {
      await editing(tester);
      await tester.enterText(find.byType(EditableText).at(email), '');
      await tester.pump();

      await tester.tap(find.text('Save'));
      await tester.pump();

      expect(
        find.text('Please fix the validation errors before saving'),
        findsOneWidget,
      );
    });

    testWidgets('a profile saved with no email is asked for one, not waved '
        'through as unchanged', (tester) async {
      addTearDown(tester.view.reset);
      await pumpScreen(
        tester,
        await providerWith({...profile(), 'email': false}),
      );
      await startEditing(tester);

      expect(shown('Email is required'), findsOneWidget);

      await tester.tap(find.text('Save'));
      await tester.pump();

      expect(
        find.text('Please fix the validation errors before saving'),
        findsOneWidget,
      );
    });

    testWidgets('the name and email labels are marked required while editing',
        (tester) async {
      addTearDown(tester.view.reset);
      await pumpScreen(tester, await providerWith(profile()));

      bool marked(String label) => find
          .byWidgetPredicate(
            (widget) =>
                widget is Text &&
                widget.textSpan?.toPlainText() == '$label *',
          )
          .evaluate()
          .isNotEmpty;

      // View mode: nothing to fill in yet, so no markers.
      expect(marked('Full Name'), isFalse);
      expect(marked('Email'), isFalse);

      await startEditing(tester);

      expect(marked('Full Name'), isTrue);
      expect(marked('Email'), isTrue);
      expect(marked('Phone'), isFalse);
      expect(marked('Job Title'), isFalse);
    });

    testWidgets('Save is refused while the phone number is invalid',
        (tester) async {
      await editing(tester);
      await tester.enterText(find.byType(EditableText).at(phone), '123');
      await tester.pump();

      await tester.tap(find.text('Save'));
      await tester.pump();

      expect(
        find.text('Please fix the validation errors before saving'),
        findsOneWidget,
      );
    });
  });
}
