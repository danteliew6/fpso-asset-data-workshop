-- Facilitator: reset the Module 6b/6c demo state for ONE prefix (certification tags, demo table). Named parameters: :catalog, :schema_prefix.
-- SQL editor: define both in the parameter bar. CLI: WAREHOUSE_ID=<id> python3 scripts/run_sql.py facilitator/reset_ontology_demo.sql --vars catalog=<c> schema_prefix=<p>
EXECUTE IMMEDIATE replace(replace('-- Reset Module 6b/6c demo state (run before the workshop to give attendees a clean start)
ALTER VIEW  __CAT__.__P__gold.mv_maintenance UNSET TAGS (\'system.certification_status\', \'system.general_domain\')', '__CAT__', :catalog), '__P__', :schema_prefix);

EXECUTE IMMEDIATE replace(replace('ALTER VIEW  __CAT__.__P__gold.mv_assets      UNSET TAGS (\'system.certification_status\')', '__CAT__', :catalog), '__P__', :schema_prefix);

EXECUTE IMMEDIATE replace(replace('ALTER TABLE __CAT__.__P__gold.dim_vessel     UNSET TAGS (\'system.certification_status\', \'system.general_domain\')', '__CAT__', :catalog), '__P__', :schema_prefix);

EXECUTE IMMEDIATE replace(replace('DROP TABLE IF EXISTS __CAT__.__P__gateway.legacy_equipment_extract', '__CAT__', :catalog), '__P__', :schema_prefix);
