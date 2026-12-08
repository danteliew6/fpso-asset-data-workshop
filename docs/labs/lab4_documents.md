# Lab 4: Document parsing, extraction and management

> **Names in this guide:** every notebook has two widgets, `catalog` and `schema_prefix` (your own prefix, for example `alice_`). A table written `gold.fact_work_order` means `<catalog>.<schema_prefix>gold.fact_work_order`, and a Volume path `raw/landing` means `/Volumes/<catalog>/<schema_prefix>raw/landing`. Run `notebooks/00_setup` first.

**Notebook:** `notebooks/04_document_intelligence.sql` (all SQL)
**Slot:** 30 minutes in the room (core path), stretch afterwards
**Prerequisite:** Lab 1 done (catalog exists, you can read the `raw.documents` Volume)

## Objective
Turn a Volume of PDF engineering documents into governed, queryable tables, **measure how accurate that is**, and reconcile the result against the equipment register.

By the end you will have:
- Documents governed in a Unity Catalog Volume (comment, grants, listing)
- `parsed_documents`, `parsed_elements`, `parsed_text` (layout-aware parse)
- `classified_documents` (document type per file)
- `extracted_datasheets` (typed columns plus a confidence score per field)
- `extraction_quality` (field-level accuracy against ground truth) and `review_queue`
- `v_datasheet_vs_register` (documents reconciled to master data)

## Before you start (5 minutes, instructor or you)
| Check | How | If it fails |
|---|---|---|
| Region supports document AI functions | `SELECT ai_parse_document(content) FROM read_files('/Volumes/<catalog>/raw/documents/certificates/', format=>'binaryFile') LIMIT 1` | Error mentions region or availability: ask your admin, or follow along on the instructor demo. See `resources/feature-region-support` |
| Serverless usage policy has a non-zero budget | Admin console, usage policies | Parse/extract calls fail with a budget error; ask your admin |
| You can read the documents | `LIST '/Volumes/<catalog>/raw/documents/'` | `USE CATALOG` / `READ VOLUME` grant missing (Lab 1) |

## Steps

### Part 1: Manage documents in the Volume (CORE, ~5 min)
1. Open the notebook, set the `catalog` widget, run the setup cells.
2. Run the `LIST` and the `read_files` inventory. Expect 75 PDFs in four folders (`datasheets` 30, `inspections` 25, `certificates` 10, `procedures` 10).
3. Run `COMMENT ON VOLUME` and `SHOW GRANTS ON VOLUME`. Discuss: who should have `READ VOLUME` on engineering documents?

**Expected:** the inventory returns one row per folder; `SHOW GRANTS` lists you (owner) and anyone granted access.

### Part 2: Parse (CORE, ~8 min)
4. Run `CREATE OR REPLACE TABLE parsed_documents`. This calls `ai_parse_document` once per file. Page images are written to the `parsed_images` Volume.
5. Run the error check. **Expected:** 75 documents, 0 parse errors, 85 pages (measured).
6. Run `parsed_elements` and the element-type summary. **Expected:** about 340 elements: title 75, text 70, table 100, section_header 65, footnote 30 (measured).
7. Run `parsed_text` and the preview. **Expected:** the datasheet table appears as HTML (`<table><tr><th>Field</th>...`).

### Part 3: Classify and extract (CORE, ~8 min)
8. Run `classified_documents` and the cross-tab. **Expected:** every folder maps to exactly one class (75 of 75 matched in the reference run).
9. Run `extracted_datasheets`. Read the schema in the cell: field names, types, an `enum`, and `description` hints. **Expected:** 30 rows, no `error_message`.
10. Query the preview. Change one field description in the schema (for example make `install_date` ask for `DD/MM/YYYY`), re-run, and see the output change.

### Part 4: Measure and reconcile (CORE, ~7 min)
11. Run `ground_truth` and `extraction_quality`, then the accuracy summary. **Expected (reference run):** datasheets 270 of 270 fields, inspections 75 of 75, certificates 20 of 20.
12. Run the register reconciliation and `review_queue`. **Expected:** 30 of 30 datasheets reconcile with the register; the review queue lists documents with low confidence or a mismatch.
13. Run the final join (high-severity findings on criticality A/B equipment).

### Stretch (after the session)
- **Inspections and certificates** (`extracted_inspections`, `extracted_inspection_findings`, `extracted_certificates`): 25 reports gave 67 findings; arrays have a different result shape (each item has its own `value` and `confidence_score`).
- **Degraded scans:** ten datasheets as rotated, blurred, noisy JPEGs. Reference result: 90 of 90 fields correct. Our degradation was mild; **add your own harder scans** (phone photos, stamps, handwriting) before trusting any number.
- **Incremental parsing with a streaming table** (`parsed_documents_stream`): copy a new PDF into `certificates/`, refresh, and only the new file is parsed.
- **Schedule it:** create a Lakeflow Job with this notebook as a task, or only the streaming-table statement as a SQL task on a serverless warehouse.
- **Bring your own documents:** copy a few of your own PDFs into a new folder in the Volume, change the schema in step 9, and score them against 10 to 20 documents you label by hand.

## What the reference run measured (honest summary)
| Item | Result |
|---|---|
| Documents / pages parsed | 75 PDFs / 85 pages, 0 errors |
| Classification | 75 of 75 matched their folder |
| Field accuracy (clean synthetic PDFs) | 365 of 365 (100%) |
| Field accuracy (10 mildly degraded scans) | 90 of 90 (100%) |
| Register reconciliation | 30 of 30 datasheets |
| Whole notebook, serverless job, incl. all stretch sections | 596 seconds |

**How to read this:** the documents are generated, clean, English, one template per type. 100% here says the pipeline works; it does **not** predict accuracy on your real documents. In one run a certificate had a confidence of 0.0 while its extracted values were right, and an earlier run gave one datasheet a minimum field confidence of 0.2 while all its values were also right. Confidence scores are a **triage signal, not a guarantee**; results can differ slightly between runs. Measure on your own documents.

## Troubleshooting
| Symptom | Cause / fix |
|---|---|
| `ai_extract` error "Could not parse the provided schema" | The schema is **not** JSON Schema with a wrapper. Use `{"field":{"type":"string"}, ...}` (field names as keys). |
| `findings` array comes out empty | Array items are at `response.<array>` (a list), not `response.<array>.value`. Each item field has its own `.value`. |
| `parsed:error_status IS NULL` never true | `error_status` is a VARIANT JSON null. Cast it: `parsed:error_status::string IS NULL`. |
| Ground-truth table has 0 rows | `read_files` skips files starting with `_` or `.`. Use `ground_truth.csv` in its own folder. |
| `PARSE_SYNTAX_ERROR near 'IDENTIFIER'` on `COMMENT ON VOLUME` / `SHOW GRANTS ON VOLUME` / `LIST` | These do not accept `IDENTIFIER()` or parameter markers. Build the statement with `EXECUTE IMMEDIATE concat(...)`; use double quotes inside the string (Spark SQL does not escape `''`). |
| `ALTER TABLE ... SET TAGS` rejected with `TAG_POLICY_VALUE_NOT_ALLOWED` | Your account has governed tags on that key (for example `domain`). Use a different key or an allowed value. |
| Volume tags (`ALTER VOLUME ... SET TAGS`) do not parse | Not available through SQL in the reference workspace; tag the tables instead. |
| `read_files` fails on the `equipment` folder | A new weekly drop written by Lab 2 into a sub-folder can have a different layout. The notebook reads only `equipment_drop_*.csv` to avoid this. |
| Streaming table statement fails | Run on a **serverless SQL warehouse**, not a classic one. |

## Caveats
- **Region:** document AI functions are available only in some Azure regions; check yours before the session.
- **Beta:** the asynchronous AI-function API, `ai_prep_search` and AI-function job tasks are Beta; this lab does not depend on them.
- **Cost:** parse and extract are billed per use on serverless AI compute. Do not re-run the whole notebook repeatedly on large document sets; keep results in tables (this lab does).
- **Python:** none used. All steps are SQL.
