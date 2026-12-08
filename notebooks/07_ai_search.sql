-- Databricks notebook source
-- MAGIC %md
-- MAGIC # Module 7 — AI Search over documents (SQL first)
-- MAGIC
-- MAGIC Goal: make the parsed engineering documents **searchable by meaning**, with metadata filters, and **ground an answer** on what was retrieved.
-- MAGIC
-- MAGIC Pipeline: `parsed_elements` (Module 4) → **chunks** (Delta table, Change Data Feed on) → **AI Search index** (Delta Sync, managed embeddings) → `vector_search()` / `ai_search()` in SQL.
-- MAGIC
-- MAGIC | Step | How | SQL? |
-- MAGIC |---|---|---|
-- MAGIC | 1 Chunk | plain SQL chunker (CORE). `ai_prep_search` is the managed alternative (STRETCH, Beta, needs a preview switch) | yes |
-- MAGIC | 2 Create endpoint + index | **no SQL DDL exists**: one CLI command or 4 clicks in the UI | **no, flagged** |
-- MAGIC | 3 Search | `vector_search()` (ANN and HYBRID), `WHERE` filters | yes |
-- MAGIC | 4 Answer | `ai_search()` (retrieval + generated answer + citations) or `ai_query()` over retrieved chunks | yes |
-- MAGIC
-- MAGIC **Prerequisite:** run Module 4 first (needs `docs.parsed_elements`). **Cost note:** an AI Search endpoint is dedicated compute and bills while it exists — delete it after the workshop.

-- COMMAND ----------

CREATE WIDGET TEXT catalog DEFAULT 'fleet_workshop';
CREATE WIDGET TEXT schema_prefix DEFAULT '';
CREATE WIDGET TEXT schema_prefix DEFAULT '';
CREATE WIDGET TEXT index_name DEFAULT 'doc_chunks_index';
CREATE WIDGET TEXT embedding_model DEFAULT 'databricks-gte-large-en';
CREATE WIDGET TEXT llm DEFAULT 'databricks-qwen3-next-80b-a3b-instruct';

-- COMMAND ----------

USE CATALOG IDENTIFIER(:catalog);
USE SCHEMA IDENTIFIER(:schema_prefix || 'docs');

-- COMMAND ----------

-- MAGIC %md
-- MAGIC ## 1. Chunk the documents — `CORE`
-- MAGIC Retrieval quality is mostly **chunking quality**. Rules of thumb used here:
-- MAGIC * split on the **document's own structure** (a new title or section header starts a new chunk), not every N characters;
-- MAGIC * keep tables whole (Module 4 gives us tables as HTML, we flatten to `col | col`);
-- MAGIC * **embed more than you show**: `chunk_to_embed` carries the document title, the equipment tag and section name so a chunk like "Findings" is still findable by tag; `chunk_text` is what we hand back to the user.
-- MAGIC * keep **metadata columns** (`doc_type`, `tag`, `vessel_id`, `file_name`) for filtering and for citations.

-- COMMAND ----------

CREATE OR REPLACE TABLE doc_chunks
TBLPROPERTIES (delta.enableChangeDataFeed = true)   -- required for a Delta Sync index
AS
WITH e AS (
  SELECT file_path, file_name, folder, page_id, element_id, element_type,
         trim(regexp_replace(regexp_replace(regexp_replace(regexp_replace(content, '</tr>', '\n'), '</t[dh]>', ' | '), '<[^>]+>', ''), ' +', ' ')) AS clean,
         sum(CASE WHEN element_type IN ('title', 'section_header') THEN 1 ELSE 0 END) OVER (PARTITION BY file_path ORDER BY page_id, element_id) AS section_no
  FROM parsed_elements WHERE content IS NOT NULL),
 t AS (SELECT file_path, first(clean, true) AS doc_title FROM e WHERE element_type = 'title' GROUP BY file_path),
 c AS (
  SELECT file_path, file_name, folder, section_no, min(page_id) AS page_id,
         first(CASE WHEN element_type IN ('title', 'section_header') THEN clean END, true) AS section_title,
         concat_ws('\n', collect_list(clean)) AS chunk_text
  FROM (SELECT * FROM e ORDER BY file_path, page_id, element_id) GROUP BY file_path, file_name, folder, section_no)
SELECT concat(regexp_replace(c.file_name, '\\.pdf$', ''), '#', lpad(cast(c.section_no AS string), 2, '0')) AS chunk_id,
       cast(c.section_no AS int) AS chunk_position,
       c.chunk_text,
       concat('Document: ', t.doc_title,
              CASE WHEN regexp_extract(c.file_name, '_([0-9]{2}-[A-Z]+-[A-Z]+-[0-9]+)\\.pdf', 1) <> ''
                   THEN concat('\nEquipment tag: ', regexp_extract(c.file_name, '_([0-9]{2}-[A-Z]+-[A-Z]+-[0-9]+)\\.pdf', 1)) ELSE '' END,
              '\nSection: ', coalesce(c.section_title, ''), '\n', c.chunk_text) AS chunk_to_embed,
       c.page_id, c.file_name, c.folder AS doc_type, c.file_path AS source_uri,
       regexp_extract(c.file_name, '_([0-9]{2}-[A-Z]+-[A-Z]+-[0-9]+)\\.pdf', 1) AS tag,
       CASE WHEN regexp_extract(c.file_name, '_([0-9]{2})-', 1) <> '' THEN concat('V', regexp_extract(c.file_name, '_([0-9]{2})-', 1)) END AS vessel_id
FROM c JOIN t USING (file_path) WHERE length(trim(c.chunk_text)) > 0;

-- COMMAND ----------

SELECT count(*) AS chunks, count(DISTINCT file_name) AS docs, round(avg(length(chunk_text))) AS avg_chars, max(length(chunk_text)) AS max_chars,
       sum(CASE WHEN tag <> '' THEN 1 ELSE 0 END) AS chunks_with_tag
FROM doc_chunks;

-- COMMAND ----------

SELECT doc_type, count(*) AS chunks FROM doc_chunks GROUP BY 1 ORDER BY 1;

-- COMMAND ----------

SELECT chunk_id, tag, vessel_id, chunk_to_embed FROM doc_chunks WHERE doc_type = 'inspections' LIMIT 2;

-- COMMAND ----------

-- MAGIC %md
-- MAGIC ### STRETCH — managed chunking with `ai_prep_search` (Beta)
-- MAGIC `ai_prep_search(parsed VARIANT, options)` returns chunks **plus** LLM-written table summaries, related questions and document-level metadata, ready for indexing. It needs the **"AI Prep Search" preview** switched on by a workspace admin. In the reference workspace it was **not enabled** (error: *AI Prep Search Preview is not enabled*), so this cell is **untested** here. If your admin enables it:
-- MAGIC
-- MAGIC ```sql
-- MAGIC CREATE OR REPLACE TABLE doc_chunks_managed TBLPROPERTIES (delta.enableChangeDataFeed = true) AS
-- MAGIC SELECT c.value:chunk_id::string AS chunk_id, c.value:chunk_to_retrieve::string AS chunk_text, c.value:chunk_to_embed::string AS chunk_to_embed,
-- MAGIC        c.value:metadata:equipment_tag::string AS tag, p.file_name, p.folder AS doc_type, p.file_path AS source_uri
-- MAGIC FROM (SELECT file_name, folder, file_path,
-- MAGIC              ai_prep_search(parsed, map('schema', '["equipment_tag","document_title"]')) AS prepared
-- MAGIC       FROM parsed_documents) p,
-- MAGIC      LATERAL variant_explode(p.prepared:document:contents) c;
-- MAGIC ```
-- MAGIC Then index `doc_chunks_managed` exactly as in section 2.

-- COMMAND ----------

-- MAGIC %md
-- MAGIC ## 2. Create the endpoint and index — `CORE` (**not SQL**)
-- MAGIC There is **no SQL statement** to create an AI Search endpoint or index. Choose one:
-- MAGIC
-- MAGIC **Option A — UI (about 2 minutes):** Catalog → `<catalog>.docs.doc_chunks` → *Create* → *AI Search index* → name `doc_chunks_index`, primary key `chunk_id`, **embedding source column `chunk_to_embed`**, embedding model `databricks-gte-large-en`, sync mode *Triggered*, endpoint: create a *Standard* endpoint (or pick an existing one).
-- MAGIC
-- MAGIC **Option B — Databricks CLI** (two commands; `sql/07_create_index.json` is in the repo):
-- MAGIC ```bash
-- MAGIC databricks vector-search-endpoints create-endpoint <endpoint-name> STANDARD
-- MAGIC databricks vector-search-indexes  create-index --json @sql/07_create_index.json
-- MAGIC ```
-- MAGIC A **new endpoint takes about 10 minutes** to provision (the index stays in `PROVISIONING_ENDPOINT`); the first index sync takes a few more. Start this step early, then continue.
-- MAGIC
-- MAGIC The permissions needed: `CREATE` / `USE` on the endpoint (workspace admin or granted), `SELECT` on the source table, `CREATE TABLE` on the schema for the index.

-- COMMAND ----------

-- Is the index ready? Succeeds (returns rows) only when the index is ONLINE and has synced.
SELECT * FROM vector_search(index => concat(:catalog, '.', :schema_prefix, 'docs.', :index_name), query_text => 'lube oil pump', num_results => 1);

-- COMMAND ----------

-- MAGIC %md
-- MAGIC ## 3. Search with SQL — `CORE`
-- MAGIC `vector_search(index, query_text, num_results, query_type)` returns the chosen rows **plus a relevance score (`search_score`)**.
-- MAGIC * `ANN` (default): semantic similarity — finds meaning even with different words.
-- MAGIC * `HYBRID`: semantic + keyword — better when the query contains **exact identifiers** such as a tag (`02-GC-K-1102`) that an embedding model has never seen.

-- COMMAND ----------

-- Semantic: no keyword overlap with "fluid leaking from the machine seal" is needed
SELECT chunk_id, doc_type, tag, round(search_score, 3) AS score, substr(chunk_text, 1, 140) AS preview
FROM vector_search(index => concat(:catalog, '.', :schema_prefix, 'docs.', :index_name), query_text => 'fluid leaking from a seal, what should we do?', num_results => 5);

-- COMMAND ----------

-- Exact identifier: compare ANN and HYBRID for a tag you know exists
SELECT 'ANN' AS mode, chunk_id, doc_type, tag, round(search_score, 3) AS score
FROM vector_search(index => concat(:catalog, '.', :schema_prefix, 'docs.', :index_name), query_text => 'inspection findings for 01-TM-SW-1712', num_results => 5)
UNION ALL
SELECT 'HYBRID', chunk_id, doc_type, tag, round(search_score, 3)
FROM vector_search(index => concat(:catalog, '.', :schema_prefix, 'docs.', :index_name), query_text => 'inspection findings for 01-TM-SW-1712', query_type => 'HYBRID', num_results => 5);

-- COMMAND ----------

-- Metadata filter: only inspection reports on vessel V02. SQL applies the filter AFTER retrieval,
-- so ask for more results than you need (num_results) and filter. (ai_search below can generate filters for you.)
SELECT chunk_id, vessel_id, tag, round(search_score, 3) AS score, substr(chunk_text, 1, 140) AS preview
FROM vector_search(index => concat(:catalog, '.', :schema_prefix, 'docs.', :index_name), query_text => 'high severity corrosion finding', query_type => 'HYBRID', num_results => 50)
WHERE doc_type = 'inspections' AND vessel_id = 'V02'
ORDER BY search_score DESC LIMIT 5;

-- COMMAND ----------
-- MAGIC %md
-- MAGIC ## 4. Grounded answers
-- MAGIC Two SQL routes. Both answer **only from retrieved text** and say where it came from.
-- MAGIC
-- MAGIC **4a. `ai_search()`** is the one-call route (Beta, needs a preview switch); it is the last cell of this notebook as a STRETCH. **4b** below is the core route.
-- COMMAND ----------

-- MAGIC %md
-- MAGIC **4b. Retrieve + `ai_query()` — `CORE`.** The same idea built by hand, so you control the prompt, the model and the output. Use this when you need a fixed output format or a specific model. Tested in the reference workspace.
-- MAGIC
-- MAGIC `vector_search()` needs a constant index name, so the function below hard-codes it: **edit the index path if you changed the catalog**.

-- COMMAND ----------
EXECUTE IMMEDIATE replace(replace('CREATE OR REPLACE FUNCTION grounded_answer(question STRING)  -- edit the index path below if your catalog is not __CAT__
RETURNS STRING
RETURN (
  WITH hits AS (
    SELECT chunk_id, chunk_text
    FROM vector_search(index => \'__CAT__.__P__docs.doc_chunks_index\', query_text => question, query_type => \'HYBRID\', num_results => 5)),
  ctx AS (SELECT concat_ws(\'\\n---\\n\', collect_list(concat(\'[\', chunk_id, \'] \', chunk_text))) AS context, collect_list(chunk_id) AS ids FROM hits)
  SELECT ai_query(\'databricks-qwen3-next-80b-a3b-instruct\',
           concat(\'Answer the question using ONLY the context. Cite chunk ids in square brackets. If the context does not contain the answer, reply "Not in the documents."\\n\\nContext:\\n\',
                  context, \'\\n\\nQuestion: \', question)) FROM ctx)', '__CAT__', :catalog), '__P__', :schema_prefix);
-- COMMAND ----------

SELECT grounded_answer('What is the acceptance criterion for vibration after a major service?') AS answer;

-- COMMAND ----------

-- A question the documents cannot answer: a good system declines
SELECT grounded_answer('What is the helideck weight limit on FPSO Meridian?') AS answer;

-- COMMAND ----------

-- MAGIC %md
-- MAGIC ## 5. Keep it fresh — `STRETCH`
-- MAGIC New or changed documents flow through the same path: **Volume → (streaming) parse → chunk table → index sync**. Because `doc_chunks` has Change Data Feed on, a **triggered sync** only processes changed chunks:
-- MAGIC ```bash
-- MAGIC databricks vector-search-indexes sync-index <catalog>.<prefix>docs.doc_chunks_index     # non-SQL; or schedule it in a Job
-- MAGIC ```
-- MAGIC Try it: copy one PDF to `raw/documents/datasheets/`, re-run Module 4 sections 2–4 (or the streaming table), rebuild `doc_chunks`, sync, and search for the new tag.
-- MAGIC
-- MAGIC ## 6. Governance reminders
-- MAGIC * The index is a Unity Catalog object: grant `SELECT` on it, not on the documents. **Search results bypass the Volume permissions** — anyone who can query the index can read the chunk text, so filter sensitive documents out of `doc_chunks` or use separate indexes per audience.
-- MAGIC * Delete the endpoint when done: `databricks vector-search-endpoints delete-endpoint <name>`.

-- COMMAND ----------
-- MAGIC %md
-- MAGIC ## 7. `ai_search()` — `STRETCH`, Beta (not runnable in the reference workspace)
-- MAGIC One call retrieves, can generate metadata filters from the question, and writes a **cited answer**. It needs the **"AI Search" preview** enabled by a workspace admin. In the reference workspace it was **not enabled** (error: *AI Search Preview is not enabled*), so this cell is **untested** there. Run it if your admin has enabled the preview.
-- COMMAND ----------

SELECT ai_search(
  'Which inspection findings need immediate action, and on which equipment?',
  concat('[{"type":"vector_search","config":{"index_name":"', :catalog, '.', :schema_prefix, 'docs.', :index_name, '","text_col":"chunk_text","doc_uri_col":"source_uri","filter_columns":"doc_type,vessel_id,tag"}}]'),
  'Answer only from the documents. Name equipment tags. If the documents do not say, say so.',
  map('generate_answer', 'true', 'generate_citations', 'true')) AS result;
