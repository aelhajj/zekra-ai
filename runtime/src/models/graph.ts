/**
 * Domain models for graph nodes — Zod schemas with inferred types.
 *
 * Same models as backend/models/graph.py (Pydantic BaseModel → Zod).
 */

import { z } from "zod"

// --- Graph node models ---

export const countrySchema = z.object({
  id: z.string(),
  name: z.string(),
  code: z.string(),
})
export type Country = z.infer<typeof countrySchema>

export const topicSchema = z.object({
  id: z.string(),
  name: z.string(),
  countryId: z.string(),
})
export type Topic = z.infer<typeof topicSchema>

export const infoPageSchema = z.object({
  id: z.string(),
  title: z.string(),
  category: z.string(),
  content: z.string(),
  url: z.string(),
  source: z.string(),
  language: z.string().default("en"),
  topicId: z.string().nullable().default(null),
  parentId: z.string().nullable().default(null),
})
export type InfoPage = z.infer<typeof infoPageSchema>

export const organizationSchema = z.object({
  id: z.string(),
  name: z.string(),
  type: z.string(),
  countryId: z.string(),
  description: z.string().nullable().default(null),
  website: z.string().nullable().default(null),
  phone: z.string().nullable().default(null),
  email: z.string().nullable().default(null),
  address: z.string().nullable().default(null),
})
export type Organization = z.infer<typeof organizationSchema>

export const contactPointSchema = z.object({
  id: z.string(),
  type: z.string(),
  value: z.string(),
  orgId: z.string(),
})
export type ContactPoint = z.infer<typeof contactPointSchema>

export const serviceSchema = z.object({
  id: z.string(),
  name: z.string(),
  type: z.string(),
  orgId: z.string(),
  description: z.string().nullable().default(null),
  eligibility: z.string().nullable().default(null),
})
export type Service = z.infer<typeof serviceSchema>
