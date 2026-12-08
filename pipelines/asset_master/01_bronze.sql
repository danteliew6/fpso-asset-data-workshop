-- =====================================================================
-- BRONZE: raw ingestion with Auto Loader (read_files) into streaming tables.
-- Pipeline Parameters (only two): catalog, schema_prefix. Tables are created in <catalog>.<schema_prefix>bronze / silver / gold.
-- NEMO swap: change the concat('/Volumes/', :catalog, '/', :schema_prefix, 'raw/landing/<entity>') paths below to your own landing Volume; change the folder
-- names / read options below (or the entity mapping in config/) to match.
-- All columns land as STRING (CSV) + lineage columns; typing happens in silver.
-- =====================================================================

-- Default catalog and schema for every object in this file (pipeline parameters :catalog and :schema_prefix).
-- AUTO CDC targets and FOREIGN KEY references cannot take IDENTIFIER(<concatenation>), so they use the default schema set here.
USE CATALOG IDENTIFIER(:catalog);
USE SCHEMA IDENTIFIER(:schema_prefix || 'bronze');

CREATE OR REFRESH STREAMING TABLE vessels
  COMMENT 'Raw vessel register drops (Auto Loader, CSV)'
AS SELECT *, _metadata.file_path AS _source_file, current_timestamp() AS _ingested_at
FROM STREAM read_files(concat('/Volumes/', :catalog, '/', :schema_prefix, 'raw/landing/vessels'), format => 'csv', header => true);

CREATE OR REFRESH STREAMING TABLE vendors
  COMMENT 'Raw vendor master drops (Auto Loader, CSV)'
AS SELECT *, _metadata.file_path AS _source_file, current_timestamp() AS _ingested_at
FROM STREAM read_files(concat('/Volumes/', :catalog, '/', :schema_prefix, 'raw/landing/vendors'), format => 'csv', header => true);

CREATE OR REFRESH STREAMING TABLE equipment
  COMMENT 'Raw equipment register drops: weekly snapshots/deltas incl. is_deleted flag (Auto Loader, CSV)'
AS SELECT *, _metadata.file_path AS _source_file, current_timestamp() AS _ingested_at
FROM STREAM read_files(concat('/Volumes/', :catalog, '/', :schema_prefix, 'raw/landing/equipment'), format => 'csv', header => true);

CREATE OR REFRESH STREAMING TABLE parts
  COMMENT 'Raw spare-parts catalogue drops incl. later price updates (Auto Loader, CSV)'
AS SELECT *, _metadata.file_path AS _source_file, current_timestamp() AS _ingested_at
FROM STREAM read_files(concat('/Volumes/', :catalog, '/', :schema_prefix, 'raw/landing/parts'), format => 'csv', header => true);

CREATE OR REFRESH STREAMING TABLE tasks
  COMMENT 'Raw maintenance task library drops (Auto Loader, CSV)'
AS SELECT *, _metadata.file_path AS _source_file, current_timestamp() AS _ingested_at
FROM STREAM read_files(concat('/Volumes/', :catalog, '/', :schema_prefix, 'raw/landing/tasks'), format => 'csv', header => true);

CREATE OR REFRESH STREAMING TABLE work_orders
  COMMENT 'Raw maintenance work-order history, monthly files; contains deliberately dirty rows (Auto Loader, CSV)'
AS SELECT *, _metadata.file_path AS _source_file, current_timestamp() AS _ingested_at
FROM STREAM read_files(concat('/Volumes/', :catalog, '/', :schema_prefix, 'raw/landing/work_orders'), format => 'csv', header => true);
