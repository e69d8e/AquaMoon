import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:aquamoon/core/theme/app_palette.dart';
import 'package:aquamoon/core/theme/app_theme.dart';
import 'package:aquamoon/views/widgets/debounced_search_field.dart';

double _luminance(Color color) {
  double linearize(double channel) => channel <= 0.04045
      ? channel / 12.92
      : math.pow((channel + 0.055) / 1.055, 2.4).toDouble();

  return 0.2126 * linearize(color.r) +
      0.7152 * linearize(color.g) +
      0.0722 * linearize(color.b);
}

double _contrast(Color a, Color b) {
  final lighter = math.max(_luminance(a), _luminance(b));
  final darker = math.min(_luminance(a), _luminance(b));
  return (lighter + 0.05) / (darker + 0.05);
}

Color _over(Color foreground, Color background) {
  final alpha = foreground.a;
  return Color.from(
    alpha: 1,
    red: foreground.r * alpha + background.r * (1 - alpha),
    green: foreground.g * alpha + background.g * (1 - alpha),
    blue: foreground.b * alpha + background.b * (1 - alpha),
  );
}

void main() {
  testWidgets('六套主题搜索提示与图标均满足实际合成背景的 AA 对比度', (tester) async {
    for (final palette in AppPalette.all) {
      for (final dark in [false, true]) {
        final theme = dark
            ? AppTheme.darkTheme(palette.dark)
            : AppTheme.lightTheme(palette.light);
        await tester.pumpWidget(
          MaterialApp(
            theme: theme,
            home: Scaffold(body: DebouncedSearchField(onQueryChanged: (_) {})),
          ),
        );
        // MaterialApp 会在主题切换时执行短时动画，等待最终 token 生效。
        await tester.pumpAndSettle();

        final field = tester.widget<TextField>(find.byType(TextField));
        final decoration = field.decoration!;
        final hintColor = decoration.hintStyle!.color!;
        final icon = tester.widget<Icon>(find.byIcon(Icons.search_rounded));
        final effectiveFill = _over(
          decoration.fillColor!,
          theme.scaffoldBackgroundColor,
        );
        final label = '${palette.id}.${dark ? 'dark' : 'light'}';

        expect(hintColor.a, 1, reason: '$label 提示文字不应再依赖透明度');
        expect(icon.color, hintColor, reason: '$label 图标与提示应使用同一 token');
        expect(
          _contrast(hintColor, effectiveFill),
          greaterThanOrEqualTo(4.5),
          reason:
              '$label 提示文字对比度不足：hint=$hintColor '
              'fill=${decoration.fillColor} background='
              '${theme.scaffoldBackgroundColor} effective=$effectiveFill',
        );
      }
    }
  });
}
