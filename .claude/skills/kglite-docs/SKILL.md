---
name: kglite-docs
description: Fetch and display kglite documentation for a given topic (cypher, data loading, semantic search, etc.)
user-invocable: true
context: fork
allowed-tools: Bash
---

Look up kglite documentation for: $ARGUMENTS

## Step 1 — Map topic to doc page(s)

Pick the most relevant URL(s) from this list based on `$ARGUMENTS`:

| Topic keywords | URL path |
|---|---|
| cypher, query, where, match, return, parameters, transactions | `guides/cypher.html` |
| cypher full reference, aggregation, functions, window, union | `reference/cypher-reference.html` |
| data loading, add_nodes, add_connections, dataframe, upsert | `guides/data-loading.html` |
| blueprint, schema, property types, timeseries loading | `guides/blueprints.html` |
| semantic search, embeddings, vector, text_score, embed | `guides/semantic-search.html` |
| agents, ai agents, mcp tools, tool use, describe | `guides/ai-agents.html` |
| mcp server, mcp, server template, mutable graph | `guides/mcp-servers.html` |
| import, export, save, load, persistence, pack | `guides/import-export.html` |
| graph algorithms, centrality, shortest path, community | `guides/graph-algorithms.html` |
| spatial, point, distance, geodesic, polygon | `guides/spatial.html` |
| timeseries, ts_sum, ts_avg, time series | `guides/timeseries.html` |
| traversal, hierarchy, collect, grouped | `guides/traversal-hierarchy.html` |
| recipes, patterns, examples, upsert, merge | `guides/recipes.html` |
| fluent api, add_nodes api, add_connections api | `reference/fluent-api.html` |

If no clear match, default to `guides/cypher.html`.

## Step 2 — Fetch and display

For each selected page, run:

```bash
curl -sL "https://kglite.readthedocs.io/en/latest/<path>" | python3 -c "
import sys, re
html = sys.stdin.read()
text = re.sub(r'<[^>]+>', ' ', html)
text = re.sub(r'&#[0-9]+;', lambda m: chr(int(m.group()[2:-1])), text)
text = re.sub(r'&amp;', '&', text)
text = re.sub(r'&lt;', '<', text)
text = re.sub(r'&gt;', '>', text)
text = re.sub(r'&quot;', '\"', text)
text = re.sub(r'&[a-z]+;', ' ', text)
text = re.sub(r'  +', ' ', text)
lines = [l.strip() for l in text.splitlines() if l.strip()]
print('\n'.join(lines))
"
```

Present the extracted text directly. If `$ARGUMENTS` contains a specific section (e.g. "parameters"), focus on lines around that keyword.
