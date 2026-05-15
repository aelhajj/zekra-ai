library;

import 'prompt_loader.dart';

String buildSystemPrompt({
  required DateTime now,
  String patientName = '',
  String patientDescription = '',
  String homeAddress = '',
}) {
  return PromptLoader.instance.prompt('system', vars: {
    'now': _formatNow(now),
    'patient_block': _formatPatientBlock(
      patientName: patientName,
      patientDescription: patientDescription,
      homeAddress: homeAddress,
    ),
  });
}

String buildTeacherPrompt({
  required DateTime now,
  String patientName = '',
  String patientDescription = '',
  String homeAddress = '',
}) {
  final base = buildSystemPrompt(
    now: now,
    patientName: patientName,
    patientDescription: patientDescription,
    homeAddress: homeAddress,
  );
  final addendum = PromptLoader.instance.prompt('system_teacher_addendum');
  return '$base\n\n$addendum';
}

String _formatPatientBlock({
  required String patientName,
  required String patientDescription,
  required String homeAddress,
}) {
  if (patientName.isEmpty &&
      patientDescription.isEmpty &&
      homeAddress.isEmpty) {
    return '';
  }
  final patientLine = StringBuffer();
  if (patientName.isNotEmpty) {
    patientLine.write(_titleCaseName(patientName));
    if (patientDescription.isNotEmpty) {
      patientLine.write('. $patientDescription');
    }
  } else if (patientDescription.isNotEmpty) {
    patientLine.write(patientDescription);
  }
  final out = StringBuffer('\n\n## Patient\n');
  out.write(patientLine);
  if (homeAddress.isNotEmpty) {
    out.write('\nHome: $homeAddress');
  }
  return out.toString();
}

String _titleCaseName(String name) {
  if (name.isEmpty) return name;
  return name
      .split(RegExp(r'\s+'))
      .map((token) => token.isEmpty
          ? token
          : token[0].toUpperCase() + token.substring(1))
      .join(' ');
}

String _formatNow(DateTime now) {
  const weekdays = [
    'Monday',
    'Tuesday',
    'Wednesday',
    'Thursday',
    'Friday',
    'Saturday',
    'Sunday',
  ];
  final wd = weekdays[now.weekday - 1];
  final date = '${now.year.toString().padLeft(4, '0')}-'
      '${now.month.toString().padLeft(2, '0')}-'
      '${now.day.toString().padLeft(2, '0')}';
  final time = '${now.hour.toString().padLeft(2, '0')}:'
      '${now.minute.toString().padLeft(2, '0')}';
  return '$wd $date $time local';
}
