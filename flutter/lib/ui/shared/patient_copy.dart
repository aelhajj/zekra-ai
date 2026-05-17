// Patient-facing copy translations.
//
// Project rule (memory feedback_patient_ui_no_memory_wording): patient copy
// must describe action/outcome, never reference the memory deficit. The
// engineering domain keeps `MemoryEntity` / "Memories" — that's accurate for
// reminiscence-therapy authoring on the caregiver side — but every patient
// surface routes labels through this file so the wording reads as warm
// storytelling, not a quiz.
//
// Caregiver screens import nothing from here; they keep "Memory/Memories"
// directly.

/// What to call a single [MemoryEntity] when shown to the patient.
const patientMemorySingular = 'Time together';

/// What to call a list/section of memories when shown to the patient.
const patientMemoryPlural = 'Times together';

/// Semantic-label prefix for a memory tile (e.g. screen-reader announces
/// "Time together: Wedding day. We danced all night.").
const patientMemorySemanticPrefix = 'Time together';

/// Patient-facing label for the "people we share memories with" section under
/// an identified face. Replaces the older "Shared memories" header.
const patientMemoriesWithLabel = 'Times you shared';
