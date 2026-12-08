-- Put the data assets behind the Genie agents into ONE domain (default 'General' domain: tag system.general_domain).
-- A custom domain (e.g. "Fleet Maintenance") needs a governed tag + domain created first (UI/CLI); then replace the tag key below.
-- Genie agents themselves cannot be tagged by SQL/API: add them to the domain in the UI (Catalog > Domains > <domain> > Add assets).
-- Parameters (named markers): :catalog, :schema_prefix  (use '' for unprefixed schemas).
-- SQL editor: define parameters `catalog` and `schema_prefix` in the parameter bar. CLI: python3 scripts/run_sql.py sql/06a_domain_tag_assets.sql --vars catalog=<c> schema_prefix=<p>
ALTER VIEW IDENTIFIER(:catalog || '.' || :schema_prefix || 'gold.mv_maintenance') SET TAGS ('system.general_domain' = '');
ALTER VIEW IDENTIFIER(:catalog || '.' || :schema_prefix || 'gold.mv_assets') SET TAGS ('system.general_domain' = '');
ALTER MATERIALIZED VIEW IDENTIFIER(:catalog || '.' || :schema_prefix || 'gold.dim_equipment') SET TAGS ('system.general_domain' = '');
ALTER MATERIALIZED VIEW IDENTIFIER(:catalog || '.' || :schema_prefix || 'gold.dim_vessel') SET TAGS ('system.general_domain' = '');
ALTER MATERIALIZED VIEW IDENTIFIER(:catalog || '.' || :schema_prefix || 'gold.dim_vendor') SET TAGS ('system.general_domain' = '');
ALTER MATERIALIZED VIEW IDENTIFIER(:catalog || '.' || :schema_prefix || 'gold.dim_part') SET TAGS ('system.general_domain' = '');
ALTER MATERIALIZED VIEW IDENTIFIER(:catalog || '.' || :schema_prefix || 'gold.dim_task') SET TAGS ('system.general_domain' = '');
ALTER MATERIALIZED VIEW IDENTIFIER(:catalog || '.' || :schema_prefix || 'gold.fact_work_order') SET TAGS ('system.general_domain' = '');
ALTER TABLE IDENTIFIER(:catalog || '.' || :schema_prefix || 'docs.extracted_datasheets') SET TAGS ('system.general_domain' = '');
ALTER TABLE IDENTIFIER(:catalog || '.' || :schema_prefix || 'docs.extracted_inspections') SET TAGS ('system.general_domain' = '');
ALTER TABLE IDENTIFIER(:catalog || '.' || :schema_prefix || 'docs.extracted_inspection_findings') SET TAGS ('system.general_domain' = '');
ALTER TABLE IDENTIFIER(:catalog || '.' || :schema_prefix || 'docs.extracted_certificates') SET TAGS ('system.general_domain' = '')
