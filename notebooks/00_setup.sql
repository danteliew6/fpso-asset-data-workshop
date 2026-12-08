-- Databricks notebook source
-- MAGIC %md
-- MAGIC # 00. Setup: your schemas, volumes and sample data (about 2 minutes)
-- MAGIC
-- MAGIC Run this **first**, once. It creates **your own** schemas and volumes inside the shared catalog and copies the sample data (CSV drops, PDFs, scans) from this Git folder into your Volumes.
-- MAGIC
-- MAGIC | Widget | What to enter |
-- MAGIC |---|---|
-- MAGIC | `catalog` | the workshop catalog (ask your facilitator; default `fleet_workshop`) |
-- MAGIC | `schema_prefix` | **your** prefix, lowercase, ending in `_`, for example `alice_`. Every layer becomes `<prefix>raw`, `<prefix>bronze`, `<prefix>silver`, `<prefix>gold`, `<prefix>docs`, `<prefix>security` |
-- MAGIC | `create_catalog` | leave `no` (use `yes` only if the catalog does not exist and you may create it) |
-- MAGIC
-- MAGIC Everything here is SQL **except one clearly marked Python cell**: SQL cannot copy binary files (the PDFs) out of a Git folder. If that cell is not allowed in your workspace, use the UI-upload fallback at the bottom.
-- MAGIC
-- MAGIC **Idempotent:** safe to re-run; files already copied are skipped.
-- MAGIC In all later notebooks, table names such as `gold.fact_work_order` mean `<catalog>.<schema_prefix>gold.fact_work_order`.

-- COMMAND ----------

CREATE WIDGET TEXT catalog DEFAULT 'fleet_workshop';
CREATE WIDGET TEXT schema_prefix DEFAULT '';
CREATE WIDGET TEXT create_catalog DEFAULT 'no';

-- COMMAND ----------

-- Guard: a shared catalog needs a prefix, otherwise attendees overwrite each other's tables
SELECT CASE WHEN :schema_prefix = '' THEN 'WARNING: schema_prefix is empty. Use a personal prefix such as alice_ unless you are the only user of this catalog.'
            WHEN :schema_prefix NOT RLIKE '^[a-z][a-z0-9_]*_$' THEN 'WARNING: use lowercase letters, digits and underscores, ending with an underscore (for example alice_).'
            ELSE 'OK: your schemas will be ' || :catalog || '.' || :schema_prefix || 'raw / bronze / silver / gold / docs / security' END AS check_prefix;

-- COMMAND ----------

EXECUTE IMMEDIATE CASE WHEN :create_catalog = 'yes' THEN concat('CREATE CATALOG IF NOT EXISTS `', :catalog, '` COMMENT "FPSO asset data workshop"') ELSE 'SELECT 1' END;

-- COMMAND ----------

CREATE SCHEMA IF NOT EXISTS IDENTIFIER(:catalog || '.' || :schema_prefix || 'raw') COMMENT 'Landing zone: raw files and documents';
CREATE SCHEMA IF NOT EXISTS IDENTIFIER(:catalog || '.' || :schema_prefix || 'bronze') COMMENT 'Bronze: raw ingested tables';
CREATE SCHEMA IF NOT EXISTS IDENTIFIER(:catalog || '.' || :schema_prefix || 'silver') COMMENT 'Silver: cleaned, conformed, history';
CREATE SCHEMA IF NOT EXISTS IDENTIFIER(:catalog || '.' || :schema_prefix || 'gold') COMMENT 'Gold: star schema and metric views';
CREATE SCHEMA IF NOT EXISTS IDENTIFIER(:catalog || '.' || :schema_prefix || 'docs') COMMENT 'Document intelligence: parsed, extracted, chunks, search';
CREATE SCHEMA IF NOT EXISTS IDENTIFIER(:catalog || '.' || :schema_prefix || 'security') COMMENT 'Access mappings, row filters, masks';

-- COMMAND ----------

CREATE VOLUME IF NOT EXISTS IDENTIFIER(:catalog || '.' || :schema_prefix || 'raw.landing') COMMENT 'CSV drops read by Auto Loader';
CREATE VOLUME IF NOT EXISTS IDENTIFIER(:catalog || '.' || :schema_prefix || 'raw.holdback') COMMENT 'Held-back drops for the live Lab 2 exercise';
CREATE VOLUME IF NOT EXISTS IDENTIFIER(:catalog || '.' || :schema_prefix || 'raw.documents') COMMENT 'Engineering documents (PDF, scans, ground truth)';

-- COMMAND ----------

-- MAGIC %md
-- MAGIC ## Copy the sample data into your Volumes (the one Python cell)
-- MAGIC The repo's `data/` folder sits next to this notebook's `notebooks/` folder. The cell finds it from the notebook's own path (nothing hard-coded), then copies `landing/`, `holdback/` and `docs/` into your three Volumes.

-- COMMAND ----------

-- MAGIC %python
-- MAGIC # NON-SQL STEP: binary files (PDFs, JPEGs) cannot be copied out of a Git folder with SQL.
-- MAGIC import os, shutil
-- MAGIC catalog, prefix = dbutils.widgets.get("catalog"), dbutils.widgets.get("schema_prefix")
-- MAGIC nb_path = dbutils.notebook.entry_point.getDbutils().notebook().getContext().notebookPath().get()   # e.g. /Users/you/repo/notebooks/00_setup
-- MAGIC if not nb_path.startswith("/Workspace"): nb_path = "/Workspace" + nb_path
-- MAGIC data_root = os.path.join(os.path.dirname(os.path.dirname(nb_path)), "data")
-- MAGIC assert os.path.isdir(data_root), f"Cannot find the data folder at {data_root}. Is this notebook inside the cloned repo (notebooks/00_setup)?"
-- MAGIC
-- MAGIC def count(path): return sum(len(f) for _, _, f in os.walk(path))
-- MAGIC for src, vol in [("landing", "landing"), ("holdback", "holdback"), ("docs", "documents")]:      # repo folder -> volume
-- MAGIC     s, d = f"{data_root}/{src}", f"/Volumes/{catalog}/{prefix}raw/{vol}"
-- MAGIC     if os.path.isdir(d) and count(d) >= count(s):
-- MAGIC         print(f"skip {vol}: already has {count(d)} files"); continue
-- MAGIC     shutil.copytree(s, d, dirs_exist_ok=True)
-- MAGIC     print(f"copied {src} -> {d}: {count(d)} files")

-- COMMAND ----------

-- Verify: files per volume folder (expected: landing = 6 entity folders, holdback = equipment, documents = datasheets/procedures/inspections/certificates/scans/ground_truth)
SELECT 'landing' AS volume, regexp_extract(path, 'landing/([^/]+)/', 1) AS folder, count(*) AS files
FROM read_files(concat('/Volumes/', :catalog, '/', :schema_prefix, 'raw/landing/'), format => 'binaryFile', recursiveFileLookup => true) GROUP BY ALL
UNION ALL
SELECT 'holdback', regexp_extract(path, 'holdback/([^/]+)/', 1), count(*)
FROM read_files(concat('/Volumes/', :catalog, '/', :schema_prefix, 'raw/holdback/'), format => 'binaryFile', recursiveFileLookup => true) GROUP BY ALL
UNION ALL
SELECT 'documents', regexp_extract(path, 'documents/([^/]+)/', 1), count(*)
FROM read_files(concat('/Volumes/', :catalog, '/', :schema_prefix, 'raw/documents/'), format => 'binaryFile', recursiveFileLookup => true) GROUP BY ALL
ORDER BY 1, 2;

-- COMMAND ----------

-- MAGIC %md
-- MAGIC ## Fallback if the Python cell is blocked
-- MAGIC In **Catalog Explorer**, open your volumes (`<catalog>` > `<prefix>raw` > `landing` / `holdback` / `documents`) and use **Upload to this volume** to upload the folders under the repo's `data/` directory (`data/landing` > landing, `data/holdback` > holdback, `data/docs` > documents). Keep the sub-folder names (`equipment`, `vendors`, ...). Then continue with Lab 2.
