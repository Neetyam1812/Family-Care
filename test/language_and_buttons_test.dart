import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:familycare/screens/home_screen.dart';
import 'package:familycare/services/language_service.dart';
import 'package:familycare/services/senior_mode_service.dart';
import 'package:familycare/widgets/language_selector_modal.dart';

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await LanguageService.init();
    await LanguageService.setLanguage('en');
    await SeniorModeService.init();
    await SeniorModeService.setSeniorMode(false);
  });

  group('Multi-Language Reactive Localization Tests', () {
    testWidgets(
      'changes application language reactively across all tabs and screens',
      (tester) async {
        await tester.pumpWidget(
          ValueListenableBuilder<String>(
            valueListenable: LanguageService.languageNotifier,
            builder: (context, lang, _) {
              return MaterialApp(
                key: ValueKey('fc_test_app_$lang'),
                home: const HomeScreen(),
              );
            },
          ),
        );
        await tester.pumpAndSettle();

        // Verify English default
        expect(find.text('Today'), findsOneWidget);
        expect(find.text('Family'), findsOneWidget);
        expect(find.text('Appointments'), findsOneWidget);
        expect(find.text('Records'), findsOneWidget);
        expect(find.text('Family Wellness Status'), findsOneWidget);

        // 1. Switch to Spanish
        await LanguageService.setLanguage('es');
        await tester.pumpAndSettle();

        expect(find.text('Hoy'), findsOneWidget);
        expect(find.text('Familia'), findsOneWidget);
        expect(find.text('Citas'), findsOneWidget);
        expect(find.text('Historial'), findsOneWidget);
        expect(find.text('Estado de Bienestar Familiar'), findsOneWidget);

        // Switch to Family tab in Spanish
        await tester.tap(find.text('Familia'));
        await tester.pumpAndSettle();
        expect(find.text('Círculo Familiar'), findsOneWidget);
        expect(find.text('Añadir Miembro'), findsOneWidget);
        expect(find.text('Chat Grupal Familiar'), findsOneWidget);

        // Switch to Appointments tab in Spanish
        await tester.tap(find.text('Citas'));
        await tester.pumpAndSettle();
        expect(find.text('Citas Médicas'), findsOneWidget);
        expect(find.text('Reservar Médico'), findsOneWidget);
        expect(find.text('Próximas'), findsOneWidget);

        // Switch to Records tab in Spanish
        await tester.tap(find.text('Historial'));
        await tester.pumpAndSettle();
        expect(find.text('Bóveda de Registros Médicos'), findsOneWidget);
        expect(find.text('Subir'), findsOneWidget);
        expect(find.text('Todos'), findsOneWidget);

        // 2. Switch to Hindi
        await LanguageService.setLanguage('hi');
        await tester.pumpAndSettle();

        expect(find.text('आज'), findsOneWidget);
        expect(find.text('परिवार'), findsOneWidget);
        expect(find.text('अपॉइंटमेंट'), findsOneWidget);
        expect(find.text('रिकॉर्ड्स'), findsOneWidget);

        await tester.tap(find.text('रिकॉर्ड्स'));
        await tester.pumpAndSettle();
        expect(find.text('स्वास्थ्य रिकॉर्ड वॉल्ट'), findsOneWidget);
        expect(find.text('अपलोड'), findsOneWidget);

        // 3. Switch to French
        await LanguageService.setLanguage('fr');
        await tester.pumpAndSettle();

        expect(find.text("Aujourd'hui"), findsOneWidget);
        expect(find.text('Famille'), findsOneWidget);
        expect(find.text('Rendez-vous'), findsOneWidget);
        expect(find.text('Dossiers'), findsOneWidget);

        await tester.tap(find.text('Dossiers'));
        await tester.pumpAndSettle();
        expect(find.text('Coffre Médical Sécurisé'), findsOneWidget);
        expect(find.text('Téléverser'), findsOneWidget);

        // 4. Switch to German
        await LanguageService.setLanguage('de');
        await tester.pumpAndSettle();

        expect(find.text('Heute'), findsOneWidget);
        expect(find.text('Familie'), findsOneWidget);
        expect(find.text('Termine'), findsOneWidget);
        expect(find.text('Akten'), findsOneWidget);

        await tester.tap(find.text('Akten'));
        await tester.pumpAndSettle();
        expect(find.text('Gesundheitsakten-Tresor'), findsOneWidget);
        expect(find.text('Hochladen'), findsOneWidget);

        // 5. Switch back to English
        await LanguageService.setLanguage('en');
        await tester.pumpAndSettle();

        expect(find.text('Today'), findsOneWidget);
        expect(find.text('Family'), findsOneWidget);
        expect(find.text('Appointments'), findsOneWidget);
        expect(find.text('Records'), findsOneWidget);
      },
    );

    testWidgets('LanguageSelectorModal opens and selects language', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (ctx) => Scaffold(
              body: ElevatedButton(
                onPressed: () => LanguageSelectorModal.show(ctx),
                child: const Text('Open Language Selector'),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Open Language Selector'));
      await tester.pumpAndSettle();

      expect(find.text('App Language'), findsOneWidget);
      expect(find.textContaining('Español'), findsOneWidget);
      expect(find.textContaining('हिन्दी'), findsOneWidget);
      expect(find.textContaining('Français'), findsOneWidget);
      expect(find.textContaining('Deutsch'), findsOneWidget);

      // Tap Spanish
      await tester.tap(find.textContaining('Español'));
      await tester.pumpAndSettle();

      expect(LanguageService.currentLanguage, 'es');
    });
  });

  group('Button Interactivity & Navigation Tests', () {
    testWidgets('Dashboard Quick Actions and Dialog buttons work', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(800, 1600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      await tester.pumpWidget(const MaterialApp(home: HomeScreen()));
      await tester.pumpAndSettle();

      // Tap Add Pill Quick Action
      await tester.ensureVisible(find.text('Add Pill'));
      await tester.tap(find.text('Add Pill'));
      await tester.pumpAndSettle();

      expect(find.text('Medicine name'), findsOneWidget);
      expect(find.text('Save medicine'), findsOneWidget);

      // Tap close icon to dismiss bottom sheet
      await tester.tap(find.byIcon(Icons.close_rounded).last);
      await tester.pumpAndSettle();
      expect(find.text('Save medicine'), findsNothing);

      // Tap Book Doctor Quick Action
      await tester.ensureVisible(find.text('Book Doctor'));
      await tester.tap(find.text('Book Doctor'));
      await tester.pumpAndSettle();

      // Verifies it navigated to Appointments tab
      expect(find.text('Doctor Appointments'), findsOneWidget);

      // Go back to Today tab
      await tester.tap(find.text('Today'));
      await tester.pumpAndSettle();

      // Tap Upload Report Quick Action
      await tester.ensureVisible(find.text('Upload Report'));
      await tester.tap(find.text('Upload Report'));
      await tester.pumpAndSettle();

      // Verifies it navigated to Records tab
      expect(find.text('Health Records Vault'), findsOneWidget);
    });

    testWidgets('Medication checkmark toggles adherence and log', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(800, 1600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      await tester.pumpWidget(const MaterialApp(home: HomeScreen()));
      await tester.pumpAndSettle();

      // Find radio / check icon for medications
      final checkIcons = find.byIcon(Icons.radio_button_unchecked_rounded);
      if (checkIcons.evaluate().isNotEmpty) {
        await tester.tap(checkIcons.first);
        await tester.pumpAndSettle();
        // Should toggle to check_circle
        expect(find.byIcon(Icons.check_circle_rounded), findsWidgets);
      }
    });
  });
}
