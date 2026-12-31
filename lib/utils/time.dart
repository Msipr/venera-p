String formatReadingDuration(int totalSeconds) {
  if (totalSeconds <= 0) {
    return '0 秒';
  }

  final hours = totalSeconds ~/ 3600;
  final minutes = (totalSeconds % 3600) ~/ 60;
  final seconds = totalSeconds % 60;

  final parts = <String>[];
  if (hours > 0) {
    parts.add('$hours 小时');
  }
  if (minutes > 0) {
    parts.add('$minutes 分钟');
  }
  if (seconds > 0 || parts.isEmpty) {
    parts.add('$seconds 秒');
  }

  if (parts.length == 1) {
    return parts.first;
  }
  return parts.join(' ');
}
