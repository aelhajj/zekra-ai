# Dart/Flutter Conventions — Zekra

Pragmatic Dart. Same philosophy as the Python side: KISS, rule of three, readable > DRY. No Clean Architecture theater.

## Core Philosophy

- **Effective Dart** as baseline — not the Flutter tutorial ecosystem
- **Flat > nested** — avoid layer cake (repository → datasource → mapper → DTO)
- **One model per concept** — don't split into Entity + Model + DTO + Response unless shapes genuinely diverge
- **Rule of three** — don't abstract until you've seen the pattern 3 times
- **Functions are fine** — top-level functions over single-method classes
- **Composition over inheritance** — mixins and extension methods, not deep class trees

## Naming

- `lowerCamelCase` for variables, functions, parameters, named args
- `UpperCamelCase` for classes, enums, typedefs, extensions, type parameters
- `lowercase_with_underscores` for file names, package names, library prefixes
- `_underscore` prefix for private — this is enforced by Dart, not just convention
- **Explicit names** — same rule as Python side: `detectionScore` not `detScore`, `boundingBox` not `bbox`
- **Boolean names** — use positive form: `isVisible`, `hasPhotos`, `canEdit`. No double negatives

## File Structure

Flat feature folders. No 3-layer deep nesting:

```
lib/
  person/
    person.dart            # model
    person_service.dart    # logic (API calls, business rules)
    person_page.dart       # full-screen UI
    person_card.dart       # reusable widget
  memory/
    memory.dart
    memory_service.dart
    memory_page.dart
    memory_timeline.dart
  camera/
    camera_page.dart
    camera_service.dart
  shared/
    api_client.dart        # HTTP client
    theme.dart             # app theme
    widgets.dart           # truly shared widgets (buttons, cards)
  main.dart
```

One file per concept. Split when a file does 3+ unrelated things, not before.

## Models

One class, used everywhere. `fromJson`/`toJson` on the model itself:

```dart
class Person {
  final String id;
  final String name;
  final String relationship;
  final String? photoUrl;

  const Person({
    required this.id,
    required this.name,
    required this.relationship,
    this.photoUrl,
  });

  factory Person.fromJson(Map<String, dynamic> json) => Person(
    id: json['id'] as String,
    name: json['name'] as String,
    relationship: json['relationship'] as String,
    photoUrl: json['photo_url'] as String?,
  );
}
```

- `const` constructors when possible
- `factory` for alternate construction (fromJson, named constructors)
- `freezed` package if you need copyWith/equality on many models — but don't reach for it on day one
- **No separate DTO layer** — the model IS the DTO until proven otherwise

## Null Safety

Dart's null safety is strict. Embrace it:

- `String?` — nullable. `String` — guaranteed non-null
- `?.` — null-aware access. `??` — null coalescing. `!` — null assertion (use sparingly, prefer `if` checks)
- `late` — for fields initialized after construction. Use only when the lifecycle is clear (e.g. `late final controller` in `initState`)
- **Never suppress with `!` to shut up the analyzer** — if the type is nullable, handle the null case

## State Management — Riverpod

Riverpod is the default. Less boilerplate, no `BuildContext` dependency, auto-disposal, reactive provider graph.

```dart
// async data — loading/error/data handled for free
final memoriesProvider = FutureProvider.family<List<Memory>, String>((ref, personId) {
  return ref.watch(apiClientProvider).getMemories(personId);
});

// mutable state
final selectedTabProvider = StateProvider<int>((ref) => 0);

// derived/computed
final filteredPeopleProvider = Provider<List<Person>>((ref) {
  final people = ref.watch(peopleProvider).valueOrNull ?? [];
  final query = ref.watch(searchQueryProvider);
  return people.where((p) => p.name.contains(query)).toList();
});
```

- `ref.watch()` for reactive rebuilds, `ref.read()` for one-shot actions (button taps)
- `.family` for parameterized providers — `memoriesProvider(personId)`
- Providers in the same file as the model or service they expose
- `sealed` state classes (Dart 3) for exhaustive matching when you need custom states
- `AsyncValue.when(data:, loading:, error:)` for the common loading/error/data pattern — don't reinvent it
- `ConsumerWidget` / `ConsumerStatefulWidget` instead of `StatelessWidget` / `StatefulWidget`

## Widgets

- **Functional composition** — small widgets composed together, not god-widgets
- **`const` constructors** on stateless widgets — enables Flutter's rebuild optimization
- **Extract when reused, not preemptively** — inline the widget first, extract when you use it a second time
- **48px minimum touch targets** — critical for Zekra's elderly users
- **Named parameters** with `required` for all non-optional widget params

```dart
class MemoryCard extends StatelessWidget {
  final Memory memory;
  final VoidCallback? onTap;

  const MemoryCard({super.key, required this.memory, this.onTap});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Text(memory.title, style: Theme.of(context).textTheme.titleMedium),
        ),
      ),
    );
  }
}
```

## Async

- `async/await` everywhere — no raw `.then()` chains
- `FutureBuilder` / `StreamBuilder` for async in widgets (or state management handles it)
- Handle loading + error + data states explicitly — use `sealed` state classes or Riverpod's `AsyncValue.when`
- No fire-and-forget futures without `unawaited()` — lint will catch this

## Error Handling

- Specific exception types — no bare `catch (e)` that swallows everything
- `try/catch` at the boundary (widget/service), not deep in utility functions
- User-facing errors should be human-readable — "Couldn't reach the server" not "SocketException: OS Error"
- **No PII in error messages or logs** — same clinical safety rules as the backend

## Testing

- Widget tests for UI behavior (tap, state changes)
- Unit tests for services and models
- No mocking unless the dependency is truly external (network, platform channel)
- `setUp` / `tearDown` for shared state, not deep test class hierarchies

## Dart 3 Features — Use Them

- **Records** — `(String, int)` for lightweight tuples, named fields `({String name, int age})`
- **Patterns** — destructuring in `switch`, `if-case`, variable declarations
- **Sealed classes** — exhaustive `switch` on state/event types
- **Class modifiers** — `final class` to prevent extension, `interface class` for contracts

```dart
// sealed + switch — exhaustive, no default needed
sealed class IdentifyState {}
class IdentifyLoading extends IdentifyState {}
class IdentifyFound extends IdentifyState {
  final Person person;
  final List<Memory> memories;
  IdentifyFound({required this.person, required this.memories});
}
class IdentifyNotFound extends IdentifyState {}
class IdentifyError extends IdentifyState {
  final String message;
  IdentifyError(this.message);
}

// in the widget:
switch (state) {
  case IdentifyLoading():
    return CircularProgressIndicator();
  case IdentifyFound(:final person, :final memories):
    return PersonProfile(person: person, memories: memories);
  case IdentifyNotFound():
    return Text("I don't recognize this person yet.");
  case IdentifyError(:final message):
    return Text(message);
}
```

## What NOT to Do

- No `dynamic` unless interfacing with untyped JSON — and even then, parse to a typed model immediately
- No `print()` in production code — use a logger or `debugPrint`
- No god-widgets with 200+ lines of `build()` — extract sub-widgets
- No abstract class → impl pattern for a single implementation
- No `// TODO` without a name and ticket/issue reference
- No barrel files that re-export everything — import what you need directly
