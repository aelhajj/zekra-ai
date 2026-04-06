/**
 * Domain models for the Zekra knowledge graph — Zod schemas with inferred types.
 *
 * Same models as backend/models/graph.py (Pydantic BaseModel → Zod).
 */

import { z } from "zod"

export const personSchema = z.object({
  id: z.string(),
  name: z.string(),
  relationship: z.string(),
  dateOfBirth: z.string().nullable().default(null),
  description: z.string().nullable().default(null),
  notes: z.string().nullable().default(null),
})
export type Person = z.infer<typeof personSchema>

export const photoSchema = z.object({
  id: z.string(),
  personId: z.string(),
  filePath: z.string(),
  label: z.string().default("Photo"),
  dateTaken: z.string().nullable().default(null),
  ageEra: z.string().nullable().default(null),
})
export type Photo = z.infer<typeof photoSchema>

export const memorySchema = z.object({
  id: z.string(),
  title: z.string(),
  description: z.string(),
  date: z.string().nullable().default(null),
  peopleIds: z.array(z.string()).default([]),
})
export type Memory = z.infer<typeof memorySchema>

export const eventSchema = z.object({
  id: z.string(),
  title: z.string(),
  description: z.string().nullable().default(null),
  eventDate: z.string(),
  personId: z.string().nullable().default(null),
  eventType: z.string().default("other"),
})
export type Event = z.infer<typeof eventSchema>

export const reminderSchema = z.object({
  id: z.string(),
  title: z.string(),
  content: z.string(),
  category: z.string().default("other"),
  personId: z.string().nullable().default(null),
  updatedAt: z.string().nullable().default(null),
})
export type Reminder = z.infer<typeof reminderSchema>
