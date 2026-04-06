# KGLite Issues & Feedback

KGLite (0.6.18) is under active development. Tracking issues we encounter to report upstream.

## 1. `set_embeddings` requires an existing text column (not truly arbitrary vectors)

**Problem:** `set_embeddings(node_type, column, {id: vector})` fails if `column` doesn't exist as a text property on the node. Error: `"Source column 'X' not found on any 'Y' node."`

**Expected:** For non-text embeddings (face vectors, audio features, etc.), we should be able to store embeddings without needing a text anchor column.

**Workaround:** Add a dummy text column to the node (e.g. `"face": "face"`) via `extra_columns` in `add_nodes`, then use that as the anchor.

**Impact:** Adds noise to node properties. Every Photo node now has a meaningless `face = "face"` column just to satisfy the embedding API.

## 2. `RETURN n` only returns the title field, not all node properties

**Problem:** `MATCH (n:Person {id: $id}) RETURN n` returns only `{"n": "Ahmad"}` (the title) instead of all properties.

**Expected:** `RETURN n` should return all properties of the node, or at least be documented that it doesn't.

**Workaround:** Use explicit property returns: `RETURN n.id, n.name, n.relationship, ...`

## 3. Column names include alias prefix

**Problem:** `RETURN p.id, p.name` returns columns named `p.id`, `p.name` instead of `id`, `name`. No `AS` alias support confirmed (AS does work — just noting the default behavior).

**Workaround:** Strip prefix in Python: `df.columns = [c.rsplit(".", 1)[-1] for c in df.columns]`

## 4. `node_title_field` absorbs the column

**Problem:** When `add_nodes(df, "Photo", "id", node_title_field="label")` is called, the `label` column is consumed and stored as the internal `title` field. It no longer exists as a regular property — so `set_embeddings("Photo", "label", ...)` fails.

**Expected:** The original column name should still be accessible as a property, or this behavior should be documented.
