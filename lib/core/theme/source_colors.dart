import 'package:flutter/material.dart';

/// 在线搜索来源的标识色。
///
/// 全网检索页的来源筛选条、结果卡片与候选歌词弹窗共用同一套配色，
/// 统一放在这里，避免各页面各维护一份重复的 switch。
Color onlineSourceColor(String source) {
  switch (source) {
    case 'QQ音乐':
      return const Color(0xFF07C160);
    case '网易云音乐':
      return const Color(0xFFE60026);
    case 'Apple Music':
      return const Color(0xFF007AFF);
    case 'LRCLIB':
      return const Color(0xFF8A2BE2);
    default:
      return Colors.blueGrey;
  }
}
