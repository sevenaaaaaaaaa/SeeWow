import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';

import 'app/app.dart';
import 'app/window_state.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();
  LicenseRegistry.addLicense(() async* {
    for (final family in ['NotoSerifTibetan', 'NotoSansArabic']) {
      yield LicenseEntryWithLineBreaks([
        family,
      ], await rootBundle.loadString('assets/fonts/$family-OFL.txt'));
    }
  });
  // 桌面三端：把上次的位置与尺寸落回去（见 window_state.dart）。必须在
  // runApp 之前，window_manager 的初始化要先于首帧。
  if (WindowState.desktop) await WindowState.instance.start();
  runApp(const SeeWowApp());
}
