import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'core/theme/app_theme.dart';
import 'providers/theme_provider.dart';
import 'views/home/home_page.dart';

class SoundCraftApp extends ConsumerWidget {
  const SoundCraftApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final themeMode = ref.watch(themeModeProvider);
    final palette = ref.watch(themePaletteProvider);

    return MaterialApp(
      title: '水月音',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.lightTheme(palette.light),
      darkTheme: AppTheme.darkTheme(palette.dark),
      themeMode: themeMode,
      // 当前产品文案以中文呈现，系统返回、菜单和读屏语义也应保持中文。
      locale: const Locale('zh', 'CN'),
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      supportedLocales: const [Locale('zh', 'CN'), Locale('en')],
      home: const HomePage(),
    );
  }
}
