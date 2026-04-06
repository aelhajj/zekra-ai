/**
 * Graph schema — node types, relationship types, and Kuzu DDL.
 *
 * Same as backend/graph/schema.py, declarative, drives
 * both Kuzu-WASM table creation and tool queries.
 */

export interface NodeType {
  name: string
  titleField: string
}

export interface RelationType {
  name: string
  source: string
  target: string
}

// --- Node types ---

export const NODE_TYPES = {
  Person:   { name: "Person",   titleField: "name"  },
  Photo:    { name: "Photo",    titleField: "label" },
  Memory:   { name: "Memory",   titleField: "title" },
  Event:    { name: "Event",    titleField: "title" },
  Reminder: { name: "Reminder", titleField: "title" },
} as const satisfies Record<string, NodeType>

// --- Relationship types ---

export const REL_TYPES = {
  RELATED_TO:   { name: "RELATED_TO",   source: "Person",   target: "Person"   },
  HAS_PHOTO:    { name: "HAS_PHOTO",    source: "Person",   target: "Photo"    },
  HAS_MEMORY:   { name: "HAS_MEMORY",   source: "Person",   target: "Memory"   },
  SHARED_MEMORY:{ name: "SHARED_MEMORY",source: "Memory",   target: "Person"   },
  HAS_EVENT:    { name: "HAS_EVENT",    source: "Person",   target: "Event"    },
  REMINDER_FOR: { name: "REMINDER_FOR", source: "Reminder", target: "Person"   },
} as const satisfies Record<string, RelationType>

// --- Kuzu DDL ---

/** Cypher DDL for creating the Zekra graph schema in Kuzu. */
export const SCHEMA_DDL = [
  // Node tables
  `CREATE NODE TABLE Person(
    id STRING,
    name STRING,
    relationship STRING,
    date_of_birth STRING,
    description STRING,
    notes STRING,
    PRIMARY KEY (id)
  )`,
  `CREATE NODE TABLE Photo(
    id STRING,
    file_path STRING,
    label STRING,
    date_taken STRING,
    age_era STRING,
    PRIMARY KEY (id)
  )`,
  `CREATE NODE TABLE Memory(
    id STRING,
    title STRING,
    description STRING,
    date STRING,
    PRIMARY KEY (id)
  )`,
  `CREATE NODE TABLE Event(
    id STRING,
    title STRING,
    description STRING,
    event_date STRING,
    event_type STRING,
    PRIMARY KEY (id)
  )`,
  `CREATE NODE TABLE Reminder(
    id STRING,
    title STRING,
    content STRING,
    category STRING,
    updated_at STRING,
    PRIMARY KEY (id)
  )`,
  // Relationship tables
  `CREATE REL TABLE RELATED_TO(FROM Person TO Person, relationship STRING)`,
  `CREATE REL TABLE HAS_PHOTO(FROM Person TO Photo)`,
  `CREATE REL TABLE HAS_MEMORY(FROM Person TO Memory)`,
  `CREATE REL TABLE SHARED_MEMORY(FROM Memory TO Person)`,
  `CREATE REL TABLE HAS_EVENT(FROM Person TO Event)`,
  `CREATE REL TABLE REMINDER_FOR(FROM Reminder TO Person)`,
]

/** CSV files to load for each table, in dependency order. */
export const CSV_FILES = [
  { table: "Person",        file: "people.csv"        },
  { table: "Photo",         file: "photos.csv"        },
  { table: "Memory",        file: "memories.csv"      },
  { table: "Event",         file: "events.csv"        },
  { table: "Reminder",      file: "reminders.csv"     },
  { table: "RELATED_TO",    file: "related_to.csv"    },
  { table: "HAS_PHOTO",     file: "has_photo.csv"     },
  { table: "HAS_MEMORY",    file: "has_memory.csv"    },
  { table: "SHARED_MEMORY", file: "shared_memory.csv" },
  { table: "HAS_EVENT",     file: "has_event.csv"     },
  { table: "REMINDER_FOR",  file: "reminder_for.csv"  },
]
