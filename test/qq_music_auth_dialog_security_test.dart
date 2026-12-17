import 'package:aquamoon/core/theme/app_palette.dart';
import 'package:aquamoon/core/theme/app_theme.dart';
import 'package:aquamoon/models/listening_stats.dart';
import 'package:aquamoon/models/qq_music_config.dart';
import 'package:aquamoon/models/song.dart';
import 'package:aquamoon/providers/library_provider.dart';
import 'package:aquamoon/providers/audio_provider.dart'
    show storageServiceProvider;
import 'package:aquamoon/providers/qq_music_provider.dart';
import 'package:aquamoon/providers/qq_music_session_provider.dart';
import 'package:aquamoon/services/qq_music_service.dart';
import 'package:aquamoon/services/storage_service.dart';
import 'package:aquamoon/views/widgets/qq_music_auth_dialog.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

const _savedSecret = 'SAVED_SECRET_DO_NOT_RENDER';
const _savedCookie = 'uin=o12345678; qqmusic_key=$_savedSecret;';
const _replacementCookie = 'uin=o87654321; qqmusic_key=REPLACEMENT_SECRET;';

void main() {
  testWidgets('已保存 Cookie 不进入文本树且不会自动展开', (tester) async {
    await _pumpDialog(tester);

    expect(find.byType(QQMusicAuthDialog), findsOneWidget);
    expect(find.byType(TextField), findsOneWidget);
    expect(find.text('Cookie 凭证已保存（内容不回显）'), findsOneWidget);
    expect(find.byIcon(Icons.lock_outline_rounded), findsOneWidget);
    expect(find.text('更换 Cookie'), findsOneWidget);
    expect(find.textContaining(_savedSecret), findsNothing);

    final editableTexts = tester.widgetList<EditableText>(
      find.byType(EditableText),
    );
    for (final editable in editableTexts) {
      expect(editable.controller.text, isNot(contains(_savedSecret)));
      expect(editable.controller.text, isNot(contains(_savedCookie)));
    }
  });

  testWidgets('未选择更换时提交会保留原 Cookie', (tester) async {
    final harness = await _pumpDialog(tester);

    await tester.tap(find.text('保存并同步'));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();

    expect(harness.favorites.submissions, hasLength(1));
    expect(harness.favorites.submissions.single.cookie, _savedCookie);
    expect(harness.favorites.submissions.single.uin, '12345678');
    expect(find.byType(QQMusicAuthDialog), findsNothing);
  });

  testWidgets('主动更换从空输入开始，空值校验后可提交新 Cookie', (tester) async {
    final harness = await _pumpDialog(tester);

    await tester.tap(find.text('更换 Cookie'));
    await tester.pump();

    final cookieField = find.byType(TextField).last;
    expect(find.byType(TextField), findsNWidgets(2));
    expect(tester.widget<TextField>(cookieField).controller!.text, isEmpty);
    expect(find.textContaining(_savedSecret), findsNothing);

    await tester.tap(find.text('保存并同步'));
    await tester.pump();

    expect(find.text('请输入新的 Cookie，或取消更换以保留已保存的 Cookie'), findsOneWidget);
    expect(harness.favorites.submissions, isEmpty);
    expect(find.byType(QQMusicAuthDialog), findsOneWidget);

    await tester.enterText(cookieField, _replacementCookie);
    await tester.tap(find.text('保存并同步'));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();

    expect(harness.favorites.submissions, hasLength(1));
    expect(harness.favorites.submissions.single.cookie, _replacementCookie);
    expect(find.byType(QQMusicAuthDialog), findsNothing);
  });

  testWidgets('取消更换会丢弃临时输入并继续保留原 Cookie', (tester) async {
    final harness = await _pumpDialog(tester);

    await tester.tap(find.text('更换 Cookie'));
    await tester.pump();
    await tester.enterText(find.byType(TextField).last, _replacementCookie);
    await tester.tap(find.text('取消更换'));
    await tester.pump();

    expect(find.byType(TextField), findsOneWidget);
    expect(find.textContaining('REPLACEMENT_SECRET'), findsNothing);
    expect(find.text('Cookie 凭证已保存（内容不回显）'), findsOneWidget);

    await tester.tap(find.text('保存并同步'));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();

    expect(harness.favorites.submissions.single.cookie, _savedCookie);
  });

  testWidgets('更换失败保留新输入供重试，取消可关闭弹窗', (tester) async {
    final harness = await _pumpDialog(tester);
    harness.favorites.failure = const QQMusicApiException('测试同步失败');

    await tester.tap(find.text('更换 Cookie'));
    await tester.pump();
    await tester.enterText(find.byType(TextField).last, _replacementCookie);
    await tester.tap(find.text('保存并同步'));
    await tester.pumpAndSettle();

    expect(find.byType(QQMusicAuthDialog), findsOneWidget);
    expect(find.text('测试同步失败'), findsOneWidget);
    expect(find.text('保存并同步'), findsOneWidget);
    expect(
      tester.widget<TextField>(find.byType(TextField).last).controller!.text,
      _replacementCookie,
    );

    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(find.byType(QQMusicAuthDialog), findsNothing);
  });

  testWidgets('账号与 Cookie hint 使用不透明主题色并满足浅色对比度', (tester) async {
    final theme = AppTheme.lightTheme(AppPalette.inkwash.light);
    await _pumpDialog(tester, theme: theme);
    await tester.tap(find.text('更换 Cookie'));
    await tester.pump();

    final fields = tester.widgetList<TextField>(find.byType(TextField));
    expect(fields, hasLength(2));
    for (final field in fields) {
      final decoration = field.decoration!;
      final hintColor = decoration.hintStyle!.color!;
      expect(hintColor, theme.colorScheme.onSurfaceVariant);
      expect(hintColor.a, 1.0);

      final effectiveFill = Color.alphaBlend(
        decoration.fillColor!,
        theme.colorScheme.surface,
      );
      expect(
        _contrastRatio(hintColor, effectiveFill),
        greaterThanOrEqualTo(4.5),
      );
    }
  });
}

double _contrastRatio(Color first, Color second) {
  final firstLuminance = first.computeLuminance();
  final secondLuminance = second.computeLuminance();
  final lighter = firstLuminance > secondLuminance
      ? firstLuminance
      : secondLuminance;
  final darker = firstLuminance > secondLuminance
      ? secondLuminance
      : firstLuminance;
  return (lighter + 0.05) / (darker + 0.05);
}

Future<_DialogHarness> _pumpDialog(
  WidgetTester tester, {
  ThemeData? theme,
}) async {
  const config = QQMusicConfig(
    uin: '12345678',
    dissid: '87654321',
    cookie: _savedCookie,
    nickname: '测试账号',
  );
  final storage = _TestStorageService(config);
  final service = QQMusicService();
  final container = ProviderContainer(
    overrides: [
      storageServiceProvider.overrideWithValue(storage),
      qqMusicServiceProvider.overrideWithValue(service),
      qqMusicFavoritesProvider.overrideWith(
        (ref) => _RecordingFavoritesNotifier(
          storage,
          service,
          ref.watch(libraryNotifierProvider.notifier),
        ),
      ),
      qqMusicSessionProvider.overrideWith(
        (ref) => _NoopSessionNotifier(storage, service),
      ),
    ],
  );
  addTearDown(() {
    container.dispose();
    service.dispose();
  });

  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        theme: theme ?? AppTheme.lightTheme(AppPalette.inkwash.light),
        home: Scaffold(
          body: Center(
            child: Builder(
              builder: (context) => FilledButton(
                onPressed: () => QQMusicAuthDialog.show(context),
                child: const Text('打开登录弹窗'),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('打开登录弹窗'));
  await tester.pumpAndSettle();

  return _DialogHarness(
    container.read(qqMusicFavoritesProvider.notifier)
        as _RecordingFavoritesNotifier,
  );
}

class _DialogHarness {
  const _DialogHarness(this.favorites);

  final _RecordingFavoritesNotifier favorites;
}

class _TestStorageService extends StorageService {
  _TestStorageService(this.config);

  final QQMusicConfig config;

  @override
  QQMusicConfig getQQMusicConfig() => config;

  @override
  List<Song> getAllSongs() => const [];

  @override
  List<Song> getQQMusicFavoritesCache() => const [];

  @override
  QQMusicCloudStatsSummary getQQMusicCloudStatsSummary() =>
      const QQMusicCloudStatsSummary();

  @override
  Map<String, String> getQQMusicManualLinks() => const {};

  @override
  Set<String> getQQMusicManualExclusions() => const {};
}

class _RecordingFavoritesNotifier extends QQMusicFavoritesNotifier {
  _RecordingFavoritesNotifier(
    StorageService storage,
    QQMusicService service,
    LibraryNotifier library,
  ) : super(storage, service, library, null, false);

  final submissions = <QQMusicConfig>[];
  Object? failure;

  @override
  Future<String> saveConfigAndSync(QQMusicConfig config) async {
    submissions.add(config);
    final currentFailure = failure;
    if (currentFailure != null) throw currentFailure;
    state = state.copyWith(config: config);
    return '测试同步成功';
  }
}

class _NoopSessionNotifier extends QQMusicSessionNotifier {
  _NoopSessionNotifier(super.storage, super.service);

  @override
  Future<void> check({bool force = false}) async {}

  @override
  Future<void> refreshAfterBind() async {}
}
