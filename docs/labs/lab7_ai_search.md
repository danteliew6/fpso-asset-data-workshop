# Lab 7: AI Search over documents

> **Names in this guide:** every notebook has two widgets, `catalog` and `schema_prefix` (your own prefix, for example `alice_`). A table written `gold.fact_work_order` means `<catalog>.<schema_prefix>gold.fact_work_order`, and a Volume path `raw/landing` means `/Volumes/<catalog>/<schema_prefix>raw/landing`. Run `notebooks/00_setup` first.

**Notebook:** `notebooks/07_ai_search.sql` (SQL, except **one** flagged non-SQL step: creating the endpoint and index)
**Slot:** 30 minutes in the room, **only if the endpoint is pre-created** (see timing below)
**Prerequisite:** Lab 4 complete (`docs.parsed_elements` exists)

## Objective
Make the parsed documents searchable **by meaning** and by exact identifier, filter by metadata, and produce an answer that is **grounded** in retrieved text and declines when the documents do not contain the answer.

## Timing: read this first
| Step | Measured in the reference workspace |
|---|---|
| Build `doc_chunks` (SQL) | seconds |
| **Create a new endpoint, then an index** | **about 20 minutes** from `create-index` until the index was `ONLINE` with 140 rows (the index waits for endpoint compute first) |
| Query latency | `vector_search` ANN about 0.5 to 1.2 s; HYBRID about 1.1 to 3.3 s; measured through the SQL API, so includes API overhead |
| Grounded answer (`vector_search` + `ai_query`) | about 5 to 6 s |

**Plan:** the instructor creates the endpoint **before the session** (a new endpoint is too slow for a 30-minute slot). Creating an index on an *already running* endpoint was **not timed** in the reference run; allow for a few minutes and have attendees start it at the beginning of Module 6a, then return to this lab.

## Steps

### Part 1: Chunk (CORE, ~5 min, SQL)
1. Set `catalog` and run the setup cells. Run the `doc_chunks` cell.
2. Check the output. **Expected (reference):** 140 chunks from 75 documents, average about 300 characters, longest 651; datasheets 30, certificates 10, inspections 50, procedures 50.
3. Look at `chunk_to_embed` vs `chunk_text`: the embed text adds the document title, the equipment tag and the section name. Why? (A "Findings" chunk alone has no tag; without it you could not find it by equipment.)

### Part 2: Create the endpoint and index (CORE, **not SQL**, ~3 min of your time)
There is no SQL statement for this. Choose one:
- **UI (attendees):** Catalog → `<catalog>.<schema_prefix>docs.doc_chunks` → Create → AI Search index. Index name `doc_chunks_index` (it lives in your own `<schema_prefix>docs` schema, so it is yours alone); primary key `chunk_id`; embedding source column `chunk_to_embed`; model `databricks-gte-large-en`; sync *Triggered*; pick the **shared endpoint** your facilitator created (a new endpoint takes ~20 minutes, so it is pre-created). Click labels follow the documented UI and were not click-tested.
- **Facilitator / CLI (optional):** edit `sql/07_create_index.json` (catalog, schema prefix, endpoint name), then `databricks vector-search-indexes create-index --json @sql/07_create_index.json`.

Wait until the "is it ready?" query in the notebook returns a row.

### Part 3: Search with SQL (CORE, ~10 min)
4. Semantic query: "fluid leaking from a seal, what should we do?" **Expected:** inspection chunks with "Seal leak observed" ranked first (measured).
5. Compare **ANN vs HYBRID** for `inspection findings for 01-TM-SW-1712`. **Expected:** HYBRID returns that tag's two chunks first with much higher scores (0.99 vs 0.72 and 0.71); ANN also found them but ranked the Findings chunk above the header chunk and scored lower. Lesson: use HYBRID when queries contain identifiers.
6. Metadata filter: `WHERE doc_type = 'inspections' AND vessel_id = 'V02'`. **Expected:** only V02 inspection chunks. The SQL function filters **after** retrieval, so request more results (`num_results => 50`) than you display.

### Part 4: Grounded answers (CORE, ~7 min)
7. Create `grounded_answer(question)`. It retrieves 5 chunks (HYBRID) and asks an LLM to answer **only** from them, citing chunk ids.
8. Ask: *What is the acceptance criterion for vibration after a major service?* **Expected:** "...below 4.5 mm/s RMS" with a chunk citation (measured).
9. Ask a question the documents cannot answer: *What is the helideck weight limit on FPSO Meridian?* **Expected:** "Not in the documents." (measured).
10. Discuss: how would you evaluate this at scale? (A labelled question set plus a judge; see the MLflow GenAI evaluation docs. Out of scope for this lab.)

### Stretch
- **`ai_search()`** (last cell): one call that retrieves, generates filters from the question and returns a cited answer. **Not tested**: the "AI Search" preview was not enabled in the reference workspace (error *AI Search Preview is not enabled*). Requires a workspace admin to enable it.
- **`ai_prep_search`** (managed chunking with table summaries): **not tested**, same reason (*AI Prep Search Preview is not enabled*). A ready-to-run cell is in the notebook.
- **Keep it fresh:** add a PDF, re-run Lab 4 parse, rebuild `doc_chunks`, then `databricks vector-search-indexes sync-index <index>` (non-SQL; or schedule in a Job).
- **Knowledge Assistant** (UI, Agent Bricks) is marked a legacy offering in the Azure docs; new low-code agents over documents use Genie agents. Not built in this lab.

## Non-SQL steps in this lab (summary)
| Where | Why not SQL | What to use |
|---|---|---|
| Part 2: create endpoint and index | No SQL DDL exists for AI Search endpoints/indexes | UI, or two CLI commands |
| Stretch: index sync | Same | CLI or Job |

## Troubleshooting
| Symptom | Cause / fix |
|---|---|
| Index stuck in `PROVISIONING_ENDPOINT` | A new endpoint needs several minutes after it shows `ONLINE`; the reference index waited roughly 15 minutes. Use a pre-created endpoint. |
| `UNRESOLVED_COLUMN score` | The relevance column is `search_score`, not `score`. |
| `vector_search` index argument error | The index must be a constant string; a widget/parameter expression such as `concat(:catalog, '.docs.', :index_name)` works in a notebook or API call, but a SQL **function body** needs a literal (the notebook hard-codes it; edit it for your catalog). |
| Search returns nothing right after creation | The first sync has not finished; query `get-index` status for `ONLINE_NO_PENDING_UPDATE` and the indexed row count (140). |
| Source table rejected | `doc_chunks` needs Change Data Feed: `delta.enableChangeDataFeed = true` (the notebook sets it). |
| `Preview is not enabled` | `ai_search` and `ai_prep_search` need workspace preview switches; use the core path. |
| Filter returns too few rows | Post-filtering only sees the top `num_results`; increase it. |

## Governance and cost
- **Results bypass Volume permissions.** Whoever can query the index can read the chunk text. Keep sensitive documents out of the chunk table, or use separate indexes per audience.
- An endpoint is dedicated compute and bills while it exists: delete it after the workshop (`databricks vector-search-endpoints delete-endpoint <name>`).
- Reference build objects: endpoint `fleet-workshop-vs`, index `fleet_workshop.docs.doc_chunks_index`, embedding model `databricks-gte-large-en`, answer model `databricks-qwen3-next-80b-a3b-instruct`.
