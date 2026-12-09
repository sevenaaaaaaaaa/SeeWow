import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:seewow/app/window_state.dart';

void main() {
  test('encode / parse 往返', () {
    const rect = Rect.fromLTWH(120, 80, 1440, 900);
    final geometry = WindowGeometry.parse(WindowGeometry.encode(rect));
    expect(geometry, isNotNull);
    expect(geometry!.rect, rect);
  });

  test('坏数据一律不认', () {
    expect(WindowGeometry.parse(null), isNull);
    expect(WindowGeometry.parse(''), isNull);
    expect(WindowGeometry.parse('不是 json'), isNull);
    expect(
      WindowGeometry.parse('{"left":0,"top":0,"width":100,"height":900}'),
      isNull,
      reason: '太窄，摆不下侧栏',
    );
    expect(
      WindowGeometry.parse('{"left":0,"top":0,"width":1440,"height":100}'),
      isNull,
    );
    expect(
      WindowGeometry.parse('{"left":1000000,"top":0,"width":1440,"height":900}'),
      isNull,
    );
  });

  test('窗口整块落在屏幕外就不认位置', () {
    const screens = [Rect.fromLTWH(0, 0, 1920, 1080)];
    expect(
      WindowGeometry.visibleOn(
        const WindowGeometry(left: 5000, top: 100, width: 1200, height: 800),
        screens,
      ),
      isFalse,
    );
    expect(
      WindowGeometry.visibleOn(
        const WindowGeometry(left: 400, top: 100, width: 1200, height: 800),
        screens,
      ),
      isTrue,
    );
    expect(
      WindowGeometry.visibleOn(
        const WindowGeometry(left: 1900, top: 1060, width: 1200, height: 800),
        screens,
      ),
      isFalse,
      reason: '只露出一个角，用户拖不回来',
    );
    expect(
      WindowGeometry.visibleOn(
        const WindowGeometry(left: 5000, top: 100, width: 1200, height: 800),
        const [Rect.fromLTWH(4000, 0, 1920, 1080)],
      ),
      isTrue,
      reason: '第二块屏幕接上了就算可见',
    );
  });
}
