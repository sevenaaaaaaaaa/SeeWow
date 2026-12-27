import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:seewow/data/online_source_store.dart';
import 'package:seewow/domain/online_source.dart';
import 'package:seewow/features/playback_settings_view.dart';
import 'package:seewow/playback/decoder_config.dart';

void main() {
  group('DecoderConfig', () {
    test('Windows 智能硬解优先 d3d11va-copy 并按档位准确映射', () {
      expect(
        DecoderConfig.resolveHwdec(HwdecMode.auto, isWindows: true),
        'd3d11va-copy,dxva2-copy,auto-copy',
      );
      expect(
        DecoderConfig.resolveHwdec(HwdecMode.d3d11va, isWindows: true),
        'd3d11va,d3d11va-copy',
      );
      expect(
        DecoderConfig.resolveHwdec(HwdecMode.dxva2Copy, isWindows: true),
        'dxva2-copy,d3d11va-copy',
      );
      expect(
        DecoderConfig.resolveHwdec(HwdecMode.software, isWindows: true),
        'no',
      );
      expect(
        DecoderConfig.resolveHwdec(
          HwdecMode.auto,
          isWindows: false,
          isMacOS: true,
        ),
        'videotoolbox,auto-safe',
      );
    });

    test('解码线程数为低压 CPU 预留 UI 与音频余量，手动选择受逻辑核心上限约束', () {
      expect(DecoderConfig.resolveThreads(0, cpuCount: 8), 6);
      expect(DecoderConfig.resolveThreads(0, cpuCount: 4), 2);
      expect(DecoderConfig.resolveThreads(0, cpuCount: 16), 6);
      expect(DecoderConfig.resolveThreads(4, cpuCount: 8), 4);
      expect(DecoderConfig.resolveThreads(8, cpuCount: 4), 4);
    });

    test('macOS 对齐 VideoToolbox 解码核心与平台可选列表', () {
      expect(
        DecoderConfig.availableHwdecModes(isWindows: false, isMacOS: true),
        [
          HwdecMode.auto,
          HwdecMode.videotoolbox,
          HwdecMode.videotoolboxCopy,
          HwdecMode.software,
        ],
      );
      expect(
        DecoderConfig.resolveHwdec(
          HwdecMode.videotoolbox,
          isWindows: false,
          isMacOS: true,
          isIOS: false,
        ),
        'videotoolbox,auto-safe',
      );
      expect(
        DecoderConfig.resolveHwdec(
          HwdecMode.videotoolboxCopy,
          isWindows: false,
          isMacOS: true,
          isIOS: false,
        ),
        'videotoolbox-copy,auto-copy',
      );
      expect(
        DecoderConfig.normalizeHwdec(
          HwdecMode.d3d11vaCopy,
          isWindows: false,
          isMacOS: true,
        ),
        HwdecMode.auto,
      );
      final props = DecoderConfig.mpvProperties(
        hwdec: HwdecMode.auto,
        threads: 0,
        performance: PerformanceMode.smooth,
        isWindows: false,
        isMacOS: true,
        isIOS: false,
        cpuCount: 8,
      );
      expect(props['hwdec'], 'videotoolbox,auto-safe');
      expect(props['vd-lavc-fast'], 'yes');
      expect(props['video-sync'], 'audio');
      expect(props['framedrop'], 'decoder+vo');
      expect(props['scale'], 'bilinear');
    });

    test('Windows 默认启用轻量流畅视觉，可由用户档位覆盖', () {
      expect(
        DecoderConfig.useLiteVisuals(PerformanceMode.auto, isWindows: true),
        isTrue,
      );
      expect(
        DecoderConfig.useLiteVisuals(PerformanceMode.auto, isWindows: false),
        isFalse,
      );
      expect(
        DecoderConfig.useLiteVisuals(PerformanceMode.smooth, isWindows: false),
        isTrue,
      );
      expect(
        DecoderConfig.useLiteVisuals(PerformanceMode.quality, isWindows: true),
        isFalse,
      );
    });

    test('Windows 同步与丢帧参数完整写入 libmpv 属性表', () {
      final props = DecoderConfig.mpvProperties(
        hwdec: HwdecMode.auto,
        threads: 0,
        performance: PerformanceMode.auto,
        audioDelayMs: -120,
        isWindows: true,
        cpuCount: 8,
      );
      expect(props['hwdec'], 'd3d11va-copy,dxva2-copy,auto-copy');
      expect(props['hwdec-codecs'], 'all');
      expect(props['vd-lavc-threads'], '6');
      expect(props['vd-lavc-fast'], 'yes');
      expect(props['video-sync'], 'audio');
      expect(props['framedrop'], 'decoder+vo');
      expect(props['autosync'], '30');
      expect(props['audio-delay'], '-0.120');
      expect(props['scale'], 'bilinear');
    });

    test('解码状态徽章准确区分硬解与软解核心数', () {
      expect(DecoderConfig.formatActiveDecoder('d3d11va-copy', 4), 'D3D11VA-COPY');
      expect(DecoderConfig.formatActiveDecoder('no', 4), 'SW · 4核');
      expect(DecoderConfig.formatActiveDecoder('', 6), 'SW · 6核');
    });
  });

  group('OnlineSourceStore Windows 无源升级恢复', () {
    test('旧无源版留下的空 online_sources.json 在带源版加载时自动灌入内置站点并写盘', () async {
      final dir = await Directory.systemTemp.createTemp('seewow-win-sources-');
      addTearDown(() async {
        if (dir.existsSync()) await dir.delete(recursive: true);
      });
      final file = File('${dir.path}/online_sources.json');
      await file.writeAsString(jsonEncode({'packVersion': '1', 'sites': []}));

      final store = OnlineSourceStore(directory: dir, noBuiltinSources: false);
      await store.load();
      expect(store.sites.length, seedOnlineSites.length);

      final saved = jsonDecode(await file.readAsString()) as Map<String, dynamic>;
      expect((saved['sites'] as List).length, seedOnlineSites.length);
    });
  });

  testWidgets('播放设置面板展示解码核心、CPU 核心数、性能模式与音画同步偏移', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: PlaybackSettingsView())),
    );
    await tester.pumpAndSettle();

    expect(find.text('解码核心与性能优化'), findsOneWidget);
    expect(find.text('硬件解码核心（硬解 / 软解）'), findsOneWidget);
    expect(find.text('解码 CPU 核心 / 线程数'), findsOneWidget);
    expect(find.text('界面与渲染性能模式'), findsOneWidget);
    expect(find.text('音画同步偏移'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
