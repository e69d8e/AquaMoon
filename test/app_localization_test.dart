import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_flutter/hive_flutter.dart';

import 'package:aquamoon/app.dart';
import 'package:aquamoon/providers/audio_provider.dart';
import 'package:aquamoon/services/storage_service.dart';
import 'package:aquamoon/views/home/home_page.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late StorageService storage;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('app_localization_test_');
    storage = StorageService();
    await storage.init(tempDir.path);
  });

  tearDown(() async {
    await Hive.close();
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  testWidgets('中文界面使用中文 Material 与 Widgets 系统文案', (tester) async {
    final container = ProviderContainer(
      overrides: [
        storageServiceProvider.overrideWithValue(storage),
        currentSongProvider.overrideWith((ref) => const Stream.empty()),
        playbackStateStreamProvider.overrideWith((ref) => const Stream.empty()),
        playbackProgressStreamProvider.overrideWith(
          (ref) => const Stream.empty(),
        ),
        playbackModeStreamProvider.overrideWith((ref) => const Stream.empty()),
        playlistQueueStreamProvider.overrideWith((ref) => const Stream.empty()),
        sleepTimerStreamProvider.overrideWith((ref) => const Stream.empty()),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const SoundCraftApp(),
      ),
    );
    await tester.pump();

    final app = tester.widget<MaterialApp>(find.byType(MaterialApp));
    expect(app.locale, const Locale('zh', 'CN'));
    expect(app.supportedLocales, contains(const Locale('zh', 'CN')));
    expect(
      app.localizationsDelegates,
      contains(GlobalMaterialLocalizations.delegate),
    );

    final homeContext = tester.element(find.byType(HomePage));
    expect(Localizations.localeOf(homeContext), const Locale('zh', 'CN'));
    expect(MaterialLocalizations.of(homeContext).backButtonTooltip, '返回');

    // 清理启动检查留下的延时任务，避免把网络或定时器带入其他测试。
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 4));
  });
}
