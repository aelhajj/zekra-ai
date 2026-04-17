/// Router decision types — sealed class hierarchy replacing Pydantic discriminated union.
sealed class Decision {
  const Decision();

  String get action;
  Map<String, dynamic> toJson();

  static Decision fromJson(Map<String, dynamic> json) {
    final action = json['action'] as String;
    return switch (action) {
      'answer' => const Answer(),
      'make_note' => MakeNote(
        topic: json['topic'] as String? ?? '',
        content: json['content'] as String? ?? '',
      ),
      'lookup' => Lookup(topic: json['topic'] as String? ?? ''),
      'find_person' => FindPerson(name: json['name'] as String? ?? ''),
      'get_person_profile' => GetPersonProfile(personId: json['person_id'] as String? ?? ''),
      'list_people' => const ListPeople(),
      'get_memories' => GetMemories(personId: json['person_id'] as String?),
      'get_events' => const GetEvents(),
      'get_reminders' => GetReminders(category: json['category'] as String?),
      'check_meds' => const CheckMeds(),
      'today_summary' => const TodaySummary(),
      'identify_person' => IdentifyPerson(imagePath: json['image_path'] as String? ?? ''),
      _ => const Answer(), // unknown action → safe fallback
    };
  }
}

class Answer extends Decision {
  const Answer();
  @override
  String get action => 'answer';
  @override
  Map<String, dynamic> toJson() => {'action': action};
}

class MakeNote extends Decision {
  final String topic;
  final String content;
  const MakeNote({required this.topic, required this.content});

  @override
  String get action => 'make_note';
  @override
  Map<String, dynamic> toJson() => {'action': action, 'topic': topic, 'content': content};
}

class Lookup extends Decision {
  final String topic;
  const Lookup({required this.topic});

  @override
  String get action => 'lookup';
  @override
  Map<String, dynamic> toJson() => {'action': action, 'topic': topic};
}

class FindPerson extends Decision {
  final String name;
  const FindPerson({required this.name});

  @override
  String get action => 'find_person';
  @override
  Map<String, dynamic> toJson() => {'action': action, 'name': name};
}

class GetPersonProfile extends Decision {
  final String personId;
  const GetPersonProfile({required this.personId});

  @override
  String get action => 'get_person_profile';
  @override
  Map<String, dynamic> toJson() => {'action': action, 'person_id': personId};
}

class ListPeople extends Decision {
  const ListPeople();
  @override
  String get action => 'list_people';
  @override
  Map<String, dynamic> toJson() => {'action': action};
}

class GetMemories extends Decision {
  final String? personId;
  const GetMemories({this.personId});

  @override
  String get action => 'get_memories';
  @override
  Map<String, dynamic> toJson() => {'action': action, if (personId != null) 'person_id': personId};
}

class GetEvents extends Decision {
  const GetEvents();
  @override
  String get action => 'get_events';
  @override
  Map<String, dynamic> toJson() => {'action': action};
}

class GetReminders extends Decision {
  final String? category;
  const GetReminders({this.category});

  @override
  String get action => 'get_reminders';
  @override
  Map<String, dynamic> toJson() => {'action': action, if (category != null) 'category': category};
}

class CheckMeds extends Decision {
  const CheckMeds();
  @override
  String get action => 'check_meds';
  @override
  Map<String, dynamic> toJson() => {'action': action};
}

class TodaySummary extends Decision {
  const TodaySummary();
  @override
  String get action => 'today_summary';
  @override
  Map<String, dynamic> toJson() => {'action': action};
}

class IdentifyPerson extends Decision {
  final String imagePath;
  const IdentifyPerson({required this.imagePath});

  @override
  String get action => 'identify_person';
  @override
  Map<String, dynamic> toJson() => {'action': action, 'image_path': imagePath};
}

/// Full router output: chosen decision + short reasoning for traces.
class RouterDecision {
  final Decision decision;
  final String reasoning;

  const RouterDecision({required this.decision, this.reasoning = ''});

  factory RouterDecision.fromJson(Map<String, dynamic> json) {
    final decisionJson = json['decision'] as Map<String, dynamic>? ?? {'action': 'answer'};
    return RouterDecision(
      decision: Decision.fromJson(decisionJson),
      reasoning: json['reasoning'] as String? ?? '',
    );
  }

  Map<String, dynamic> toJson() => {
    'decision': decision.toJson(),
    'reasoning': reasoning,
  };
}
