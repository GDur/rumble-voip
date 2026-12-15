import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:rumble/main.dart';
import 'package:rumble/services/mumble_service.dart';
import 'package:rumble/services/server_provider.dart';
import 'package:rumble/services/settings_service.dart';
import 'package:rumble/services/certificate_service.dart';
import 'package:rumble/services/hotkey_service.dart';
import 'package:rumble/services/connectivity_service.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shadcn_ui/shadcn_ui.dart';
import '../test_utils.dart';

const _pages = [
  'general',
  'hotkeys',
  'audioInput',
  'audioOutput',
  'certificates',
  'about',
];

// The test font is much wider than the real ones, which would report overflows
// no phone has.
Future<void> _loadFonts() async {
  final manifest =
      json.decode(await rootBundle.loadString('FontManifest.json'))
          as List<dynamic>;
  for (final font in manifest.cast<Map<String, dynamic>>()) {
    final loader = FontLoader(font['family'] as String);
    for (final file in (font['fonts'] as List).cast<Map<String, dynamic>>()) {
      loader.addFont(rootBundle.load(file['asset'] as String));
    }
    await loader.load();
  }
}

void main() {
  setUpAll(() async {
    await setupTestDependencies();
    await _loadFonts();
  });

  // The narrowest and a common phone size
  for (final size in const [Size(360, 640), Size(390, 844)]) {
    testWidgets('Settings on a ${size.width.round()} wide phone', (
      WidgetTester tester,
    ) async {
      final engine = MockRustAudioEngine();
      final devices = MockDeviceLister();
      when(
        () => engine.getEventStream(),
      ).thenAnswer((_) => const Stream.empty());
      when(
        () => engine.setConfig(config: any(named: 'config')),
      ).thenAnswer((_) async {});
      when(
        () => engine.setInputGain(gain: any(named: 'gain')),
      ).thenAnswer((_) async {});
      when(
        () => engine.setOutputVolume(volume: any(named: 'volume')),
      ).thenAnswer((_) async {});
      when(() => devices.listInputDevices()).thenAnswer((_) async => []);
      when(() => devices.listOutputDevices()).thenAnswer((_) async => []);

      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      SharedPreferences.setMockInitialValues({});
      final settings = SettingsService(await SharedPreferences.getInstance());
      final servers = ServerProvider();

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider(create: (_) => ConnectivityService()),
            ChangeNotifierProvider(
              create: (_) =>
                  MumbleService(rustEngine: engine, deviceLister: devices),
            ),
            ChangeNotifierProvider.value(value: servers),
            ChangeNotifierProvider.value(value: settings),
            ChangeNotifierProvider(create: (_) => CertificateService()),
            ChangeNotifierProxyProvider2<
              MumbleService,
              SettingsService,
              HotkeyService
            >(
              create: (context) => HotkeyService(
                Provider.of<MumbleService>(context, listen: false),
                Provider.of<SettingsService>(context, listen: false),
              ),
              update: (context, mumble, settings, previous) =>
                  previous ?? HotkeyService(mumble, settings),
            ),
          ],
          child: const MyApp(),
        ),
      );
      await tester.pumpAndSettle();

      final listBack = find.byKey(const ValueKey('settings-back'));
      final pageBack = find.byKey(const ValueKey('settings-page-back'));
      Finder row(String id) => find.byKey(ValueKey('settings-row-$id'));
      Finder page(String id) => find.byKey(ValueKey('settings-page-$id'));

      Future<void> openSettings() async {
        await tester.tap(find.byIcon(LucideIcons.settings).first);
        await tester.pumpAndSettle();
      }

      await openSettings();

      // Full screen, no dialog frame, no close or Done button
      expect(find.byType(ShadDialog), findsNothing);
      expect(find.text('Done'), findsNothing);
      for (final id in _pages) {
        expect(tester.getSize(row(id)).width, size.width, reason: id);
      }
      final chevron = find.descendant(
        of: row('audioInput'),
        matching: find.byIcon(LucideIcons.chevronRight),
      );
      expect(tester.getTopRight(chevron).dx, size.width - 20);

      // Back is top right and big enough to hit
      final back = tester.getRect(listBack);
      expect(back.right, size.width - 8);
      expect(back.height, greaterThanOrEqualTo(48));
      expect(back.bottom, lessThanOrEqualTo(64));

      // A page slides in from the right, over the list
      await tester.tap(row('audioInput'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 80));
      final midway = tester.getTopLeft(page('audioInput')).dx;
      expect(midway, greaterThan(0));
      expect(midway, lessThan(size.width));
      expect(row('audioInput'), findsOneWidget);
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(page('audioInput')).dx, 0);
      expect(find.text('Input Gain'), findsOneWidget);
      expect(find.text('Audio Input'), findsOneWidget);
      expect(row('audioInput'), findsNothing);

      // Groups have a heading that stands out from a setting's name, with room
      // above it instead of a line
      double fontSize(String text) =>
          tester.widget<Text>(find.text(text)).style!.fontSize ?? 14;
      expect(find.text('Microphone'), findsOneWidget);
      expect(find.text('Sending'), findsOneWidget);
      expect(fontSize('Sending'), greaterThan(fontSize('Transmission')));
      final gapAboveGroup =
          tester.getTopLeft(find.text('Sending')).dy -
          tester
              .getBottomLeft(find.byKey(const ValueKey('mic-test-caption')))
              .dy;
      expect(gapAboveGroup, greaterThanOrEqualTo(32));

      // Before you are connected there is no level: the bar is greyed out and
      // says why
      expect(
        tester
            .widget<Text>(find.byKey(const ValueKey('mic-test-caption')))
            .data,
        'Connect to a server to test your microphone.',
      );
      expect(
        tester
            .widget<Opacity>(find.byKey(const ValueKey('mic-test-level')))
            .opacity,
        lessThan(1),
      );

      // Back returns to the list
      await tester.tap(pageBack);
      await tester.pumpAndSettle();
      expect(page('audioInput'), findsNothing);
      expect(row('audioInput'), findsOneWidget);

      // Every page opens without layout errors
      for (final id in _pages) {
        await tester.ensureVisible(row(id));
        await tester.tap(row(id));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: id);
        await tester.tap(pageBack);
        await tester.pumpAndSettle();
      }

      // Text is 90% of its old size until chosen otherwise, and fits at any size
      expect(settings.textScale, kDefaultTextScale);
      await tester.tap(row('general'));
      await tester.pumpAndSettle();
      expect(find.text('90%'), findsOneWidget);
      final textSize = tester.widget<Text>(find.text('Text size'));
      expect(
        MediaQuery.textScalerOf(
          tester.element(find.text('Text size')),
        ).scale(10),
        closeTo(9, 0.001),
      );
      expect(textSize.data, 'Text size');
      await tester.tap(pageBack);
      await tester.pumpAndSettle();
      for (final scale in [kMaxTextScale, kMinTextScale]) {
        await settings.setTextScale(scale);
        await tester.pumpAndSettle();
        for (final id in _pages) {
          await tester.ensureVisible(row(id));
          await tester.tap(row(id));
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull, reason: '$id at $scale');
          await tester.tap(pageBack);
          await tester.pumpAndSettle();
        }
      }
      await settings.setTextScale(kDefaultTextScale);
      await tester.pumpAndSettle();

      // Fine-tuning is folded away, and every setting explains itself
      const settingsByPage = {
        'audioInput': (
          basic: ['Input Device', 'Input Gain', 'Microphone Test'],
          advanced: [
            'PTT Start Delay',
            'PTT Hold Time',
            'Quality',
            'Audio per packet',
          ],
        ),
        'audioOutput': (
          basic: ['Output Device', 'Output Volume', 'Show volume indicator'],
          advanced: ['Jitter Buffer', 'Output Delay (Hardware Buffer)'],
        ),
      };
      Future<void> tapVisible(Finder finder) async {
        await tester.ensureVisible(finder);
        await tester.pumpAndSettle();
        await tester.tap(finder);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      }

      for (final MapEntry(key: id, value: titles) in settingsByPage.entries) {
        await tapVisible(row(id));
        for (final title in titles.basic) {
          expect(find.text(title), findsOneWidget);
        }
        for (final title in titles.advanced) {
          expect(find.text(title), findsNothing);
        }
        await tapVisible(find.byKey(const ValueKey('advanced-toggle')));
        for (final title in [...titles.basic, ...titles.advanced]) {
          final help = find.byKey(ValueKey('help-$title'));
          final before = find.byType(Text).evaluate().length;
          await tapVisible(help);
          expect(find.byType(Text).evaluate().length, greaterThan(before));
          await tapVisible(help);
          expect(find.byType(Text).evaluate().length, before);
        }
        await tester.tap(pageBack);
        await tester.pumpAndSettle();
      }

      // The system back button goes up one level at a time
      await tester.tap(row('general'));
      await tester.pumpAndSettle();
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(row('general'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(listBack, findsNothing);

      // So does Back on the list
      await openSettings();
      await tester.tap(listBack);
      await tester.pumpAndSettle();
      expect(listBack, findsNothing);

      // Cancels its periodic timer
      servers.dispose();
    });
  }
}
