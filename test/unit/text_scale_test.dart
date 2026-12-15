import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rumble/services/settings_service.dart';
import 'package:rumble/utils/user_text_scaler.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  Future<SettingsService> open() async =>
      SettingsService(await SharedPreferences.getInstance());

  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('text is a little smaller than it used to be until chosen', () async {
    final settings = await open();
    expect(settings.textScale, kDefaultTextScale);
    expect(kDefaultTextScale, lessThan(1));
  });

  test('the chosen size is kept, within limits', () async {
    var settings = await open();
    await settings.setTextScale(1.15);
    settings = await open();
    expect(settings.textScale, 1.15);

    await settings.setTextScale(5);
    expect(settings.textScale, kMaxTextScale);
    await settings.setTextScale(0.1);
    expect(settings.textScale, kMinTextScale);

    // A value from somewhere else is held to the limits as well
    SharedPreferences.setMockInitialValues({'text_scale': 9.0});
    expect((await open()).textScale, kMaxTextScale);
  });

  test('the chosen size comes on top of the size of the device', () {
    final scaler = UserTextScaler(const TextScaler.linear(1.5), 0.9);
    expect(scaler.scale(10), closeTo(13.5, 1e-9));
    expect(scaler, UserTextScaler(const TextScaler.linear(1.5), 0.9));
    expect(scaler, isNot(UserTextScaler(const TextScaler.linear(1.5), 1.0)));
  });
}
