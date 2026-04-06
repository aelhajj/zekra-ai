/**
 * Graph schema — node types, relationship types, country registry.
 *
 * Same as backend/graph/schema.py. Declarative schema that drives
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
  Country: { name: "Country", titleField: "name" },
  Topic: { name: "Topic", titleField: "name" },
  InfoPage: { name: "InfoPage", titleField: "title" },
  Organization: { name: "Organization", titleField: "name" },
  ContactPoint: { name: "ContactPoint", titleField: "value" },
  Service: { name: "Service", titleField: "name" },
} as const satisfies Record<string, NodeType>

// --- Relationship types ---

export const REL_TYPES = {
  HAS_TOPIC: { name: "HAS_TOPIC", source: "Country", target: "Topic" },
  HAS_PAGE: { name: "HAS_PAGE", source: "Topic", target: "InfoPage" },
  CHILD_OF: { name: "CHILD_OF", source: "InfoPage", target: "InfoPage" },
  HAS_ORG: { name: "HAS_ORG", source: "Country", target: "Organization" },
  HAS_CONTACT: { name: "HAS_CONTACT", source: "Organization", target: "ContactPoint" },
  PROVIDES: { name: "PROVIDES", source: "Organization", target: "Service" },
  MENTIONS_ORG: { name: "MENTIONS_ORG", source: "InfoPage", target: "Organization" },
} as const satisfies Record<string, RelationType>

// --- Country registry ---

export interface CountryInfo {
  name: string
  code: string
}

export const COUNTRIES: Record<string, CountryInfo> = {
  lebanon: { name: "Lebanon", code: "LB" },
}
