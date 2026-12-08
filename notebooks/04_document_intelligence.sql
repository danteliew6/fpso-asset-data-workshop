-- Databricks notebook source
-- MAGIC %md
-- MAGIC # Module 4 — Document parsing, extraction and management (all SQL)
-- MAGIC
-- MAGIC **Scenario:** engineering documents (datasheets, inspection reports, vendor certificates, procedures) arrive as PDFs. We govern them in a Unity Catalog **Volume**, turn them into **structured, queryable tables** with AI functions, **measure quality**, and **reconcile** the result against the equipment register.
-- MAGIC
-- MAGIC | Marker | Meaning |
-- MAGIC |---|---|
-- MAGIC | `CORE` | do in the room (about 30 min total) |
-- MAGIC | `STRETCH` | finish afterwards; checkpoint tables already exist if you skip |
-- MAGIC
-- MAGIC **Everything here is SQL.** Functions used: `read_files`, `ai_parse_document`, `ai_classify`, `ai_extract`, streaming tables.
-- MAGIC **Requirements:** serverless compute or a serverless SQL warehouse in a region that supports the document AI functions (see `resources/feature-region-support`), Unity Catalog, and a serverless usage policy with a non-zero budget.
-- MAGIC
-- MAGIC **Bring your own data:** change the `catalog` widget; point `docs_path` at your own Volume folder of documents.

-- COMMAND ----------

CREATE WIDGET TEXT catalog DEFAULT 'fleet_workshop';
CREATE WIDGET TEXT schema_prefix DEFAULT '';
CREATE WIDGET TEXT schema_prefix DEFAULT '';
CREATE WIDGET TEXT threshold DEFAULT '0.9';

-- COMMAND ----------

USE CATALOG IDENTIFIER(:catalog);
USE SCHEMA IDENTIFIER(:schema_prefix || 'docs');
SELECT current_catalog(), current_schema();

-- COMMAND ----------

-- MAGIC %md
-- MAGIC ## 1. Document management in Volumes — `CORE`
-- MAGIC A **Volume** is a governed folder in Unity Catalog. Documents live beside the tables that describe them, with the same permissions, lineage and audit.
-- MAGIC
-- MAGIC Layout used here: `/Volumes/<catalog>/raw/documents/{datasheets,procedures,inspections,certificates,scans}/` — one folder per document type keeps permissions and pipelines simple.

-- COMMAND ----------

-- Files in the Volume (Unity Catalog governs who can see this listing)
-- LIST and COMMENT/SHOW GRANTS ON VOLUME do not accept parameter markers, so build the statement with EXECUTE IMMEDIATE
EXECUTE IMMEDIATE concat('LIST "/Volumes/', :catalog, '/', :schema_prefix, 'raw/documents/"');

-- COMMAND ----------

-- Inventory with read_files: one row per document, no parsing yet
SELECT regexp_extract(path, 'documents/([^/]+)/', 1) AS folder,
       count(*)                                       AS files,
       round(sum(length) / 1024 / 1024, 2)            AS size_mb
FROM read_files(concat('/Volumes/', :catalog, '/', :schema_prefix, 'raw/documents/'), format => 'binaryFile', pathGlobFilter => '*.pdf', recursiveFileLookup => true)
GROUP BY 1 ORDER BY 1;

-- COMMAND ----------

-- Describe the Volume so people (and Genie) can find and trust it.
-- (Tags on Volumes could not be set with SQL in the reference workspace, so we tag the derived tables instead, see section 2.)
EXECUTE IMMEDIATE concat('COMMENT ON VOLUME ', :catalog, '.', :schema_prefix, 'raw.documents IS "Engineering documents: datasheets, procedures, inspection reports, vendor certificates. Synthetic workshop data."');

-- COMMAND ----------

-- Who can read documents? Grants on the Volume control file access (SQL, notebooks, APIs).
EXECUTE IMMEDIATE concat('SHOW GRANTS ON VOLUME ', :catalog, '.', :schema_prefix, 'raw.documents');
-- Example (run for your own group):  GRANT READ VOLUME ON VOLUME <catalog>.raw.documents TO `<group>`;

-- COMMAND ----------

-- MAGIC %md
-- MAGIC ## 2. Parse — `CORE`
-- MAGIC `ai_parse_document` reads PDFs and images and returns a **VARIANT** with layout-aware **elements** (title, section_header, text, table, figure, footnote), each with a bounding box and page. Tables come back as HTML so structure survives.
-- MAGIC
-- MAGIC We keep the raw result (`parsed`) so we can re-derive anything later without re-paying for parsing.

-- COMMAND ----------

CREATE VOLUME IF NOT EXISTS parsed_images COMMENT 'Rendered page images from ai_parse_document';

-- COMMAND ----------

CREATE OR REPLACE TABLE parsed_documents AS
SELECT regexp_replace(path, '^dbfs:', '')                    AS file_path,
       regexp_extract(path, 'documents/([^/]+)/', 1)         AS folder,
       regexp_extract(path, '([^/]+)$', 1)                   AS file_name,
       length                                                AS size_bytes,
       modificationTime                                      AS modified_at,
       ai_parse_document(content, map('version', '2.0',
            'imageOutputPath', concat('/Volumes/', :catalog, '/', :schema_prefix, 'docs/parsed_images/'))) AS parsed,
       current_timestamp()                                   AS parsed_at
FROM read_files(concat('/Volumes/', :catalog, '/', :schema_prefix, 'raw/documents/'), format => 'binaryFile', pathGlobFilter => '*.pdf', recursiveFileLookup => true);

-- COMMAND ----------

-- Tag and describe the table: discoverable in Catalog Explorer, searchable, usable in ABAC policies later
COMMENT ON TABLE parsed_documents IS 'Raw ai_parse_document output (VARIANT) per document. Source of truth for all downstream document tables.';
-- Use your own tag keys; if your account has governed-tag policies, values must match the policy (e.g. a policy on `domain` rejects free text).
ALTER TABLE parsed_documents SET TAGS ('workshop_content' = 'engineering_documents');

-- COMMAND ----------

-- Any parse errors? (error_status is a VARIANT; cast to string)
SELECT count(*) AS docs,
       sum(CASE WHEN parsed:error_status::string IS NULL THEN 0 ELSE 1 END) AS parse_errors,
       sum(size(parsed:document:pages::array<variant>)) AS pages
FROM parsed_documents;

-- COMMAND ----------

-- Flatten to one row per element: this is the table you query, join, and index later
CREATE OR REPLACE TABLE parsed_elements AS
SELECT p.file_path, p.folder, p.file_name,
       e.value:id::int                    AS element_id,
       e.value:type::string               AS element_type,
       e.value:bbox[0]:page_id::int       AS page_id,
       e.value:bbox[0]:coord::string      AS bbox,
       e.value:confidence::double         AS confidence,
       e.value:content::string            AS content
FROM parsed_documents p, LATERAL variant_explode(p.parsed:document:elements) e;

-- COMMAND ----------

SELECT element_type, count(*) AS elements, round(avg(confidence), 3) AS avg_confidence
FROM parsed_elements GROUP BY 1 ORDER BY 2 DESC;

-- COMMAND ----------

-- One text blob per document (reading order), used as input for classify/extract
CREATE OR REPLACE TABLE parsed_text AS
SELECT file_path, folder, file_name, count(*) AS n_elements, max(page_id) + 1 AS n_pages,
       concat_ws('\n', collect_list(content)) AS text
FROM (SELECT * FROM parsed_elements ORDER BY file_path, page_id, element_id)
GROUP BY file_path, folder, file_name;

-- COMMAND ----------

-- Look at a parsed datasheet: the table survives as HTML
SELECT file_name, substr(text, 1, 900) AS text_preview FROM parsed_text WHERE folder = 'datasheets' LIMIT 1;

-- COMMAND ----------

-- MAGIC %md
-- MAGIC ## 3. Classify — `CORE`
-- MAGIC Real inboxes do not arrive sorted by folder. `ai_classify` assigns a label from a list you provide. Here we check it against the folder name we already know.

-- COMMAND ----------

CREATE OR REPLACE TABLE classified_documents AS
SELECT file_path, folder, file_name, text,
       ai_classify(text, array('datasheet', 'procedure', 'inspection', 'certificate')) AS cls
FROM parsed_text;

-- COMMAND ----------

SELECT folder, cls, count(*) AS docs FROM classified_documents GROUP BY 1, 2 ORDER BY 1, 2;

-- COMMAND ----------

-- MAGIC %md
-- MAGIC ## 4. Extract structured fields — `CORE` (datasheets) / `STRETCH` (inspections, certificates)
-- MAGIC `ai_extract(content, schema, options)` takes a **JSON schema of the fields you want**. Types: `string`, `integer`, `number`, `boolean`, `enum` (with `labels`), nested `object`, `array`. `enableConfidenceScores` returns a score per field, which drives the review queue in section 6.
-- MAGIC
-- MAGIC Result shape: `response.<field>.value` and `response.<field>.confidence_score`. **Arrays are different:** `response.<array>` is a list, and inside each item every field has its own `value` and `confidence_score`.

-- COMMAND ----------

CREATE OR REPLACE TABLE extracted_datasheets AS
WITH x AS (
  SELECT file_path, file_name,
    ai_extract(text, '{
      "tag":{"type":"string","description":"Equipment tag, e.g. 03-SS-DL-1804"},
      "manufacturer":{"type":"string"},
      "model":{"type":"string"},
      "rated_value":{"type":"number","description":"numeric part of Rated capacity"},
      "rated_unit":{"type":"string","description":"unit of Rated capacity"},
      "design_pressure_barg":{"type":"number"},
      "design_temp_degc":{"type":"number"},
      "dry_weight_kg":{"type":"number"},
      "criticality":{"type":"enum","labels":["A","B","C"]},
      "install_date":{"type":"string","description":"Installation date as YYYY-MM-DD"}}',
      map('enableConfidenceScores', 'true', 'instructions', 'Equipment datasheet for offshore vessel equipment.')) AS r
  FROM classified_documents WHERE cls = 'datasheet')
SELECT file_path, file_name,
  r:response:tag:value::string tag, r:response:manufacturer:value::string manufacturer, r:response:model:value::string model,
  r:response:rated_value:value::double rated_value, r:response:rated_unit:value::string rated_unit,
  r:response:design_pressure_barg:value::double design_pressure_barg, r:response:design_temp_degc:value::double design_temp_degc,
  r:response:dry_weight_kg:value::double dry_weight_kg, r:response:criticality:value::string criticality, r:response:install_date:value::string install_date,
  least(r:response:tag:confidence_score::double, r:response:manufacturer:confidence_score::double, r:response:model:confidence_score::double,
        r:response:rated_value:confidence_score::double, r:response:design_pressure_barg:confidence_score::double, r:response:design_temp_degc:confidence_score::double,
        r:response:dry_weight_kg:confidence_score::double, r:response:criticality:confidence_score::double, r:response:install_date:confidence_score::double) AS min_confidence,
  r:error_message::string AS error_message, r AS raw_result, current_timestamp() AS extracted_at
FROM x;

-- COMMAND ----------

SELECT tag, manufacturer, model, rated_value, rated_unit, design_pressure_barg, design_temp_degc, dry_weight_kg, criticality, install_date, round(min_confidence, 2) AS min_conf
FROM extracted_datasheets ORDER BY tag LIMIT 10;

-- COMMAND ----------

-- STRETCH: inspection reports, including the findings TABLE as an array of structs
CREATE OR REPLACE TABLE extracted_inspections AS
WITH x AS (
  SELECT file_path, file_name,
    ai_extract(text, '{
      "report_no":{"type":"string"},
      "tag":{"type":"string","description":"Equipment tag"},
      "vessel":{"type":"string"},
      "inspection_date":{"type":"string","description":"YYYY-MM-DD"},
      "inspector":{"type":"string"},
      "overall_condition":{"type":"integer","description":"1=poor, 5=good"},
      "findings":{"type":"array","items":{"type":"object","properties":{
         "finding":{"type":"string"},
         "severity":{"type":"enum","labels":["Low","Medium","High"]},
         "recommended_action":{"type":"string"},
         "due_date":{"type":"string","description":"YYYY-MM-DD"}}}}}',
      map('enableConfidenceScores', 'true')) AS r
  FROM classified_documents WHERE cls = 'inspection')
SELECT file_path, file_name, r:response:report_no:value::string report_no, r:response:tag:value::string tag, r:response:vessel:value::string vessel,
  r:response:inspection_date:value::string inspection_date, r:response:inspector:value::string inspector, r:response:overall_condition:value::int overall_condition,
  least(r:response:tag:confidence_score::double, r:response:inspection_date:confidence_score::double, r:response:overall_condition:confidence_score::double) AS min_confidence,
  r:response:findings AS findings, r:error_message::string AS error_message, r AS raw_result, current_timestamp() AS extracted_at
FROM x;

-- COMMAND ----------

-- One row per finding: now it is a normal table you can aggregate and join to equipment
CREATE OR REPLACE TABLE extracted_inspection_findings AS
SELECT i.file_path, i.tag, i.inspection_date,
       f.value:finding:value::string finding, f.value:severity:value::string severity,
       f.value:recommended_action:value::string recommended_action, f.value:due_date:value::string due_date,
       least(f.value:finding:confidence_score::double, f.value:severity:confidence_score::double) AS min_confidence
FROM extracted_inspections i, LATERAL variant_explode(i.findings) f;

-- COMMAND ----------

SELECT severity, count(*) AS findings, count(DISTINCT tag) AS equipment FROM extracted_inspection_findings GROUP BY 1 ORDER BY 1;

-- COMMAND ----------

-- STRETCH: vendor certificates (expiry tracking is a classic document-management use case)
CREATE OR REPLACE TABLE extracted_certificates AS
WITH x AS (
  SELECT file_path, file_name,
    ai_extract(text, '{"certificate_no":{"type":"string"},"issued_to":{"type":"string"},"standard":{"type":"string"},
      "issue_date":{"type":"string","description":"YYYY-MM-DD"},"expiry_date":{"type":"string","description":"YYYY-MM-DD"},"issuing_body":{"type":"string"}}',
      map('enableConfidenceScores', 'true')) AS r
  FROM classified_documents WHERE cls = 'certificate')
SELECT file_path, file_name, r:response:certificate_no:value::string certificate_no, r:response:issued_to:value::string issued_to, r:response:standard:value::string standard,
  r:response:issue_date:value::string issue_date, r:response:expiry_date:value::string expiry_date, r:response:issuing_body:value::string issuing_body,
  least(r:response:issued_to:confidence_score::double, r:response:expiry_date:confidence_score::double, r:response:standard:confidence_score::double) AS min_confidence,
  r:error_message::string AS error_message, current_timestamp() AS extracted_at
FROM x;

-- COMMAND ----------

SELECT issued_to, standard, expiry_date, datediff(to_date(expiry_date), current_date()) AS days_to_expiry
FROM extracted_certificates ORDER BY days_to_expiry LIMIT 10;

-- COMMAND ----------

-- MAGIC %md
-- MAGIC ## 5. Measure quality — `CORE`
-- MAGIC Never trust extraction on faith. We kept a **ground-truth file** (the values used to generate the synthetic PDFs). Compare field by field.
-- MAGIC In real life your ground truth is a small, hand-labelled sample (20–50 documents is enough to start).
-- MAGIC
-- MAGIC **Note:** `read_files` ignores files that start with `_` or `.`, so the ground-truth file is named `ground_truth.csv` and lives in its own folder.

-- COMMAND ----------

CREATE OR REPLACE TABLE ground_truth AS
SELECT regexp_extract(file, '([^/]+)$', 1) AS file_name, * EXCEPT (file)
FROM read_files(concat('/Volumes/', :catalog, '/', :schema_prefix, 'raw/documents/ground_truth/ground_truth.csv'), format => 'csv', header => true, inferSchema => false);

-- COMMAND ----------

CREATE OR REPLACE TABLE extraction_quality AS
WITH ds AS (
 SELECT e.file_name, 'datasheet' doc_type, f.field, f.expected, f.actual, e.min_confidence
 FROM extracted_datasheets e JOIN ground_truth g ON g.file_name = e.file_name
 LATERAL VIEW stack(9, 'tag', g.tag, e.tag, 'manufacturer', g.manufacturer, e.manufacturer, 'model', g.model, e.model,
   'rated_value', g.rated_value, cast(e.rated_value as string), 'design_pressure_barg', g.design_pressure_barg, cast(e.design_pressure_barg as string),
   'design_temp_degc', g.design_temp_degc, cast(e.design_temp_degc as string), 'dry_weight_kg', g.dry_weight_kg, cast(e.dry_weight_kg as string),
   'criticality', g.criticality, e.criticality, 'install_date', g.key_date, e.install_date) f AS field, expected, actual),
 ins AS (
 SELECT e.file_name, 'inspection' doc_type, f.field, f.expected, f.actual, e.min_confidence
 FROM extracted_inspections e JOIN ground_truth g ON g.file_name = e.file_name
 LATERAL VIEW stack(3, 'tag', g.tag, e.tag, 'overall_condition', g.criticality, cast(e.overall_condition as string), 'inspection_date', g.key_date, e.inspection_date) f AS field, expected, actual),
 cert AS (
 SELECT e.file_name, 'certificate' doc_type, f.field, f.expected, f.actual, e.min_confidence
 FROM extracted_certificates e JOIN ground_truth g ON g.file_name = e.file_name
 LATERAL VIEW stack(2, 'issued_to', g.manufacturer, e.issued_to, 'expiry_date', g.key_date, e.expiry_date) f AS field, expected, actual)
SELECT *, CASE WHEN try_cast(expected AS DOUBLE) IS NOT NULL AND try_cast(actual AS DOUBLE) IS NOT NULL
               THEN abs(cast(expected AS DOUBLE) - cast(actual AS DOUBLE)) < 0.05
               ELSE trim(lower(expected)) = trim(lower(actual)) END AS is_match
FROM (SELECT * FROM ds UNION ALL SELECT * FROM ins UNION ALL SELECT * FROM cert);

-- COMMAND ----------

SELECT doc_type, count(DISTINCT file_name) AS docs, count(*) AS fields_checked, sum(cast(is_match AS int)) AS correct,
       round(avg(cast(is_match AS int)), 4) AS field_accuracy
FROM extraction_quality GROUP BY 1 ORDER BY 1;

-- COMMAND ----------

-- Where it is wrong (empty means perfect on this clean synthetic set; see the scans stretch below for harder input)
SELECT file_name, field, expected, actual, round(min_confidence, 2) AS min_conf FROM extraction_quality WHERE NOT is_match ORDER BY file_name;

-- COMMAND ----------

-- MAGIC %md
-- MAGIC ## 6. Review queue and reconciliation — `CORE`
-- MAGIC Two checks you will use in production, **neither needs ground truth**:
-- MAGIC 1. **Low confidence or extraction error** → human review.
-- MAGIC 2. **Disagrees with the system of record** (the equipment register) → data-quality exception.

-- COMMAND ----------

-- Equipment register as of the latest weekly drop. (In your pipeline this is gold.dim_equipment.)
CREATE OR REPLACE VIEW v_register_latest AS
WITH eq AS (SELECT *, row_number() OVER (PARTITION BY equipment_id ORDER BY last_modified DESC) rn
            FROM read_files(concat('/Volumes/', :catalog, '/', :schema_prefix, 'raw/landing/equipment/equipment_drop_*.csv'), format => 'csv', header => true)),
     v  AS (SELECT vendor_id, vendor_name FROM read_files(concat('/Volumes/', :catalog, '/', :schema_prefix, 'raw/landing/vendors/vendors_drop_*.csv'), format => 'csv', header => true))
SELECT eq.equipment_id, eq.tag, v.vendor_name AS manufacturer, eq.model, cast(eq.rated_value AS double) AS rated_value, eq.rated_unit,
       eq.criticality, eq.install_date, eq.status
FROM eq JOIN v USING (vendor_id) WHERE rn = 1;

-- COMMAND ----------

CREATE OR REPLACE VIEW v_datasheet_vs_register AS
SELECT d.file_name, d.tag, r.equipment_id,
       d.manufacturer ds_manufacturer, r.manufacturer reg_manufacturer, d.model ds_model, r.model reg_model,
       d.rated_value ds_rated, r.rated_value reg_rated, d.criticality ds_crit, r.criticality reg_crit,
       d.install_date ds_install, r.install_date reg_install,
       (d.manufacturer = r.manufacturer AND d.model = r.model AND abs(d.rated_value - r.rated_value) < 0.05
        AND d.criticality = r.criticality AND d.install_date = r.install_date) AS fully_reconciled,
       d.min_confidence
FROM extracted_datasheets d LEFT JOIN v_register_latest r ON d.tag = r.tag;

-- COMMAND ----------

SELECT count(*) AS datasheets, sum(cast(fully_reconciled AS int)) AS reconciled, sum(CASE WHEN equipment_id IS NULL THEN 1 ELSE 0 END) AS not_in_register
FROM v_datasheet_vs_register;

-- COMMAND ----------

CREATE OR REPLACE TABLE review_queue AS
SELECT file_name, 'datasheet' AS doc_type, tag, min_confidence, error_message,
       CASE WHEN error_message IS NOT NULL THEN 'extraction error' ELSE 'low confidence' END AS reason
FROM extracted_datasheets WHERE error_message IS NOT NULL OR min_confidence < cast(:threshold AS double)
UNION ALL
SELECT file_name, 'inspection', tag, min_confidence, error_message,
       CASE WHEN error_message IS NOT NULL THEN 'extraction error' ELSE 'low confidence' END
FROM extracted_inspections WHERE error_message IS NOT NULL OR min_confidence < cast(:threshold AS double)
UNION ALL
SELECT file_name, 'certificate', NULL, min_confidence, error_message,
       CASE WHEN error_message IS NOT NULL THEN 'extraction error' ELSE 'low confidence' END
FROM extracted_certificates WHERE error_message IS NOT NULL OR min_confidence < cast(:threshold AS double)
UNION ALL
SELECT file_name, 'datasheet', tag, min_confidence, NULL, 'disagrees with register'
FROM v_datasheet_vs_register WHERE NOT coalesce(fully_reconciled, false);

-- COMMAND ----------

SELECT reason, doc_type, count(*) AS docs FROM review_queue GROUP BY 1, 2 ORDER BY 1, 2;

-- COMMAND ----------

-- MAGIC %md
-- MAGIC ## 7. Join documents to the asset model — `CORE`
-- MAGIC The payoff of structured extraction: documents become columns beside your master data. Which high-criticality equipment has open **High** severity findings?

-- COMMAND ----------

SELECT r.tag, r.criticality, r.status, i.inspection_date, f.finding, f.severity, f.recommended_action, f.due_date
FROM extracted_inspection_findings f
JOIN extracted_inspections i ON i.file_path = f.file_path
JOIN v_register_latest r ON r.tag = f.tag
WHERE f.severity = 'High' AND r.criticality IN ('A', 'B')
ORDER BY f.due_date;

-- COMMAND ----------

-- MAGIC %md
-- MAGIC ## 8. STRETCH — harder input: degraded scans
-- MAGIC Ten datasheet pages were turned into **rotated, blurred, noisy JPEGs** (folder `scans/`). Same functions, no changes. Measured in the reference build: **90 of 90 fields correct** — our degradation was mild, so **try your own, harsher scans** (photos taken on a phone, stamps, handwriting) before you trust numbers from synthetic data.

-- COMMAND ----------

CREATE OR REPLACE TABLE scan_extracted_datasheets AS
WITH t AS (
  SELECT regexp_extract(path, '([^/]+)$', 1) AS file_name, ai_parse_document(content, map('version', '2.0')) AS parsed
  FROM read_files(concat('/Volumes/', :catalog, '/', :schema_prefix, 'raw/documents/scans/'), format => 'binaryFile', pathGlobFilter => '*.jpg')),
 x AS (SELECT file_name, concat_ws('\n', transform(variant_get(parsed, '$.document.elements', 'array<variant>'), e -> variant_get(e, '$.content', 'string'))) AS text FROM t),
 y AS (SELECT file_name, text,
        ai_extract(text, '{"tag":{"type":"string"},"manufacturer":{"type":"string"},"model":{"type":"string"},"rated_value":{"type":"number"},
          "design_pressure_barg":{"type":"number"},"design_temp_degc":{"type":"number"},"dry_weight_kg":{"type":"number"},
          "criticality":{"type":"enum","labels":["A","B","C"]},"install_date":{"type":"string","description":"YYYY-MM-DD"}}',
          map('enableConfidenceScores', 'true')) AS r FROM x)
SELECT file_name, regexp_replace(file_name, '_scan.jpg$', '.pdf') AS source_pdf, text,
  r:response:tag:value::string tag, r:response:manufacturer:value::string manufacturer, r:response:model:value::string model,
  r:response:rated_value:value::double rated_value, r:response:design_pressure_barg:value::double design_pressure_barg,
  r:response:design_temp_degc:value::double design_temp_degc, r:response:dry_weight_kg:value::double dry_weight_kg,
  r:response:criticality:value::string criticality, r:response:install_date:value::string install_date,
  least(r:response:tag:confidence_score::double, r:response:manufacturer:confidence_score::double, r:response:model:confidence_score::double,
        r:response:rated_value:confidence_score::double, r:response:design_pressure_barg:confidence_score::double, r:response:design_temp_degc:confidence_score::double,
        r:response:dry_weight_kg:confidence_score::double, r:response:criticality:confidence_score::double, r:response:install_date:confidence_score::double) AS min_confidence
FROM y;

-- COMMAND ----------

CREATE OR REPLACE TABLE scan_quality AS
SELECT e.file_name, f.field, f.expected, f.actual, e.min_confidence,
  CASE WHEN try_cast(f.expected AS DOUBLE) IS NOT NULL AND try_cast(f.actual AS DOUBLE) IS NOT NULL
       THEN abs(cast(f.expected AS DOUBLE) - cast(f.actual AS DOUBLE)) < 0.05 ELSE trim(lower(f.expected)) = trim(lower(f.actual)) END AS is_match
FROM scan_extracted_datasheets e JOIN ground_truth g ON g.file_name = e.source_pdf
LATERAL VIEW stack(9, 'tag', g.tag, e.tag, 'manufacturer', g.manufacturer, e.manufacturer, 'model', g.model, e.model,
  'rated_value', g.rated_value, cast(e.rated_value as string), 'design_pressure_barg', g.design_pressure_barg, cast(e.design_pressure_barg as string),
  'design_temp_degc', g.design_temp_degc, cast(e.design_temp_degc as string), 'dry_weight_kg', g.dry_weight_kg, cast(e.dry_weight_kg as string),
  'criticality', g.criticality, e.criticality, 'install_date', g.key_date, e.install_date) f AS field, expected, actual;

-- COMMAND ----------

SELECT count(DISTINCT file_name) AS scans, count(*) AS fields, sum(cast(is_match AS int)) AS correct, round(avg(cast(is_match AS int)), 3) AS field_accuracy FROM scan_quality;

-- COMMAND ----------

-- MAGIC %md
-- MAGIC ## 9. STRETCH — incremental processing with a streaming table (still SQL)
-- MAGIC New documents land in the Volume every day. A **streaming table** over `read_files` parses **only new files** on each refresh. Drop a new PDF into `certificates/` and re-run the refresh — only that file is processed.
-- MAGIC
-- MAGIC Run this on a **serverless SQL warehouse**, or schedule it as a SQL task in a Lakeflow Job (see the lab guide).

-- COMMAND ----------

CREATE OR REFRESH STREAMING TABLE parsed_documents_stream
AS SELECT regexp_extract(path, '([^/]+)$', 1) AS file_name,
          regexp_extract(path, 'documents/([^/]+)/', 1) AS folder,
          modificationTime AS modified_at,
          ai_parse_document(content, map('version', '2.0')) AS parsed,
          current_timestamp() AS parsed_at
FROM STREAM read_files(concat('/Volumes/', :catalog, '/', :schema_prefix, 'raw/documents/certificates/'), format => 'binaryFile', pathGlobFilter => '*.pdf');

-- COMMAND ----------

SELECT count(*) AS docs_parsed_so_far, max(parsed_at) AS last_refresh FROM parsed_documents_stream;

-- COMMAND ----------

-- MAGIC %md
-- MAGIC ## Checkpoint
-- MAGIC You should now have these tables in `<catalog>.docs`:
-- MAGIC `parsed_documents`, `parsed_elements`, `parsed_text`, `classified_documents`, `extracted_datasheets`, `extracted_inspections`, `extracted_inspection_findings`, `extracted_certificates`, `ground_truth`, `extraction_quality`, `review_queue`, plus views `v_register_latest`, `v_datasheet_vs_register`. Module 7 (AI Search) starts from `parsed_documents`.

-- COMMAND ----------

SHOW TABLES IN IDENTIFIER(:catalog || '.' || :schema_prefix || 'docs');
