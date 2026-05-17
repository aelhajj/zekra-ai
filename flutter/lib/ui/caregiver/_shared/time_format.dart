/// Format a [DateTime] as a 12-hour clock with AM/PM, e.g. "2:30 PM".
String formatClock12h(DateTime t) {
  final hour12 = t.hour == 0 ? 12 : (t.hour > 12 ? t.hour - 12 : t.hour);
  final minute = t.minute.toString().padLeft(2, '0');
  final ampm = t.hour < 12 ? 'AM' : 'PM';
  return '$hour12:$minute $ampm';
}
