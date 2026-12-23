import 'package:flutter/material.dart';

/// 悬浮在歌曲列表右下角的「定位当前播放」图标。
///
/// 只在当前播放歌曲确实位于列表中时由调用方插入；不再使用按钮底托，
/// 只保留一个主题主色的定位图标，轻量而不抢眼。
class LocatePlayingButton extends StatelessWidget {
  const LocatePlayingButton({super.key, required this.onPressed});

  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return IconButton(
      tooltip: '定位当前播放',
      onPressed: onPressed,
      icon: Icon(
        Icons.my_location_rounded,
        size: 22,
        color: theme.colorScheme.primary,
      ),
      padding: EdgeInsets.zero,
      constraints: const BoxConstraints(minWidth: 40, minHeight: 40),
      style: IconButton.styleFrom(tapTargetSize: MaterialTapTargetSize.shrinkWrap),
    );
  }
}
