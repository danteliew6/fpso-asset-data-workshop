-- Databricks notebook source
-- MAGIC %md
-- MAGIC # Module 6c: Genie Ontology (15 min)
-- MAGIC
-- MAGIC **Goal:** give Genie shared, governed business context. You will certify the metric views, deprecate a stale table, put assets in a domain, and see how that context is used.
-- MAGIC
-- MAGIC **Status (Azure):** Genie Ontology is reported **GA** since 9 Nov 2026. **Pages are Beta.** The **Genie One API** is **Beta** (workspace-admin preview).
-- MAGIC
-- MAGIC **Two kinds of knowledge**
-- MAGIC | | What | Who creates it |
-- MAGIC |---|---|---|
-- MAGIC | **Modeled** | metric views (descriptions, synonyms), domains, **Pages**, certification | you, governed in Unity Catalog |
-- MAGIC | **Learned** | snippets Genie extracts from metric views, dashboards, SQL queries, Genie agents | automatic; gated by the user's UC permissions |
-- MAGIC
-- MAGIC Modeled knowledge **wins** over learned when they conflict. There is **no UI to edit an individual learned snippet** (per the docs); you influence them through your definitions.
-- MAGIC
-- MAGIC **SQL-first:** certification, deprecation and domain tagging are SQL. **Creating domains and Pages is not SQL** (UI/API); marked **[NOT SQL]**. Needs the metric views from Module 5 (`mv_maintenance`, `mv_assets`).
-- MAGIC
-- MAGIC | Marker | Meaning |
-- MAGIC |---|---|
-- MAGIC | CORE | in the room |
-- MAGIC | STRETCH | after the session |
-- MAGIC | FALLBACK | instructor demo |

-- COMMAND ----------

CREATE WIDGET TEXT catalog DEFAULT 'fleet_workshop';
CREATE WIDGET TEXT schema_prefix DEFAULT '';
CREATE WIDGET TEXT schema_prefix DEFAULT '';

-- COMMAND ----------

-- MAGIC %md
-- MAGIC ## 1. Check the modeled knowledge you already have (CORE)
-- MAGIC Genie uses the **descriptions and synonyms** on the metric view. Look at them: this is the context, written once.

-- COMMAND ----------

EXECUTE IMMEDIATE 'DESCRIBE TABLE ' || :catalog || '.' || :schema_prefix || 'gold.mv_maintenance';

-- COMMAND ----------

-- MAGIC %md
-- MAGIC Notice the synonyms (`backlog` = Open Work Orders, `downtime` = Downtime Hours, `FPSO`/`ship` = Vessel). A user who asks "how big is the backlog on ships in Southeast Asia?" is matched through these.

-- COMMAND ----------

-- MAGIC %md
-- MAGIC ## 2. Certify the trusted assets (CORE)
-- MAGIC `system.certification_status` is a system governed tag with two values: `certified` and `deprecated`. Certified assets show a check mark and are **prioritised by Genie One**. You need `ASSIGN` on the tag and (as owner, or `APPLY TAG` + `USE SCHEMA` + `USE CATALOG`) on the object. Supported on catalogs, schemas, tables, views, **metric views**, volumes, functions, dashboards, Genie agents, apps, notebooks and Pages.

-- COMMAND ----------

ALTER VIEW IDENTIFIER(:catalog || '.' || :schema_prefix || 'gold.mv_maintenance') SET TAGS ('system.certification_status' = 'certified');

-- COMMAND ----------

ALTER VIEW IDENTIFIER(:catalog || '.' || :schema_prefix || 'gold.mv_assets') SET TAGS ('system.certification_status' = 'certified');

-- COMMAND ----------

-- MAGIC %md
-- MAGIC ## 3. Deprecate a stale asset (CORE)
-- MAGIC Create a throwaway "legacy extract" and mark it deprecated. Deprecated assets show a restricted icon, and users and Genie are steered away from them.

-- COMMAND ----------

CREATE SCHEMA IF NOT EXISTS IDENTIFIER(:catalog || '.' || :schema_prefix || 'gateway');

-- COMMAND ----------

CREATE OR REPLACE TABLE IDENTIFIER(:catalog || '.' || :schema_prefix || 'gateway.legacy_equipment_extract') AS
SELECT * FROM IDENTIFIER(:catalog || '.' || :schema_prefix || 'gold.dim_vessel');

-- COMMAND ----------

ALTER TABLE IDENTIFIER(:catalog || '.' || :schema_prefix || 'gateway.legacy_equipment_extract') SET TAGS ('system.certification_status' = 'deprecated');

-- COMMAND ----------

-- MAGIC %md
-- MAGIC ## 4. Verify (CORE)
-- MAGIC Certification is just a tag, so you can audit it with SQL.

-- COMMAND ----------

SELECT catalog_name, schema_name, table_name, tag_value AS certification
FROM system.information_schema.table_tags
WHERE tag_name = 'system.certification_status'
  AND catalog_name = :catalog
ORDER BY certification, table_name;

-- COMMAND ----------

-- MAGIC %md
-- MAGIC *Reference-workspace result (tested):* `mv_maintenance` and `mv_assets` = certified; `legacy_equipment_extract` = deprecated. Both the `system.information_schema.table_tags` and the per-catalog `<catalog>.information_schema.table_tags` forms work.

-- COMMAND ----------

SELECT table_name, tag_value AS certification
FROM IDENTIFIER(:catalog || '.information_schema.table_tags')
WHERE tag_name = 'system.certification_status'
ORDER BY certification, table_name;

-- COMMAND ----------

-- MAGIC %md
-- MAGIC ## 5. Domains (CORE) **[partly NOT SQL]**
-- MAGIC A **domain** groups assets by business area through a **governed tag**; **Pages** (business definitions) live inside a domain.
-- MAGIC
-- MAGIC **Always works (SQL):** every account has the default domain `system.general_domain` ("General"). Add an asset by applying the tag (tested):

-- COMMAND ----------

ALTER VIEW IDENTIFIER(:catalog || '.' || :schema_prefix || 'gold.mv_maintenance') SET TAGS ('system.general_domain' = '');

-- COMMAND ----------

-- MAGIC %md
-- MAGIC **Custom domain (e.g. "Fleet Maintenance")** needs a *governed tag* first and then the domain **[NOT SQL: UI or `databricks domains create-domain <TAG_KEY>`]**:
-- MAGIC 1. Create governed tag, e.g. key `fleet_maintenance` (needs permission to create governed tags).
-- MAGIC 2. Catalog > **Discover** > **Domains** > **Create domain**, link the tag; or CLI: `databricks domains create-domain fleet_maintenance --description "..."` *(Public Preview)*.
-- MAGIC 3. Tag the assets: `ALTER VIEW ... SET TAGS ('fleet_maintenance')`.
-- MAGIC
-- MAGIC **Reference-workspace result: blocked.** `create-tag-policy` returned *"The maximum number of tag policies allowed is reached for the account"*, and `create-domain` failed because the tag policy did not exist. In the **customer** account check the tag-policy quota first (pre-flight checklist). The `domains` CLI itself works (it listed existing domains).

-- COMMAND ----------

-- MAGIC %md
-- MAGIC ## 6. Create a Page **[NOT SQL, Beta]** (CORE)
-- MAGIC A **Page** is the authoritative definition of a business term. When Genie One answers a question about a concept a Page defines, it **uses the Page's definition and cites it**. Pages inherit access from their domain.
-- MAGIC
-- MAGIC In the UI (**Discover > your domain > Create Page**) create **"Corrective share"**:
-- MAGIC | Field | Suggested value |
-- MAGIC |---|---|
-- MAGIC | Description | Share of work orders that are unplanned repairs (type CM) out of all work orders. |
-- MAGIC | Synonyms | CM share, unplanned work ratio, reactive maintenance share |
-- MAGIC | Body | Definition; why it matters (high share = reactive maintenance); how it is computed (`MEASURE(\`Corrective Share\`)` in `mv_maintenance`); known exclusions. |
-- MAGIC | Related assets | `mv_maintenance`, the Genie agent |
-- MAGIC | Sources | the metric view |
-- MAGIC
-- MAGIC *Pages have no SQL or CLI/API surface in the reference workspace (the Databricks CLI has no pages command), and creating one needs a domain you curate, so this step was **not performed** there.* Curators must publish; consumers can only draft/suggest.

-- COMMAND ----------

-- MAGIC %md
-- MAGIC ## 7. Let Genie learn by use (CORE)
-- MAGIC Learned knowledge comes from real queries on governed assets. Run a few representative questions through the metric view so the usage is visible in query history:

-- COMMAND ----------

SELECT Vessel, MEASURE(`Corrective Share`) AS corrective_share, MEASURE(`Downtime Hours`) AS downtime_hours
FROM IDENTIFIER(:catalog || '.' || :schema_prefix || 'gold.mv_maintenance')
GROUP BY Vessel
ORDER BY downtime_hours DESC;

-- COMMAND ----------

SELECT `Opened Quarter`, MEASURE(`Open Work Orders`) AS backlog
FROM IDENTIFIER(:catalog || '.' || :schema_prefix || 'gold.mv_maintenance')
WHERE Criticality = 'A'
GROUP BY `Opened Quarter`
ORDER BY `Opened Quarter`;

-- COMMAND ----------

-- MAGIC %md
-- MAGIC ## 8. See the ontology working (CORE, UI) **[NOT SQL]**
-- MAGIC Open **Genie One** (home) and ask, in business language:
-- MAGIC 1. *"Which FPSO has the highest corrective share?"* (synonym FPSO/ship, measure from the metric view)
-- MAGIC 2. *"How big is the backlog on criticality A equipment?"* (synonym backlog)
-- MAGIC 3. *"Define corrective share."* (should cite the Page, if you created it)
-- MAGIC
-- MAGIC Check the **citations/SQL** it shows. Ask the same question as a user **without** access to the metric view: they should not get an answer derived from it (snippets are gated by UC permissions).
-- MAGIC
-- MAGIC *Not verified in the reference workspace: Genie One interactions are UI-only and were not exercised there.*

-- COMMAND ----------

-- MAGIC %md
-- MAGIC ## STRETCH 9. Genie One API and MCP (Beta) **[NOT SQL]**
-- MAGIC - **Genie One API:** `POST /api/2.0/genie/one/responses` (SSE stream). Needs the **Genie One API** preview enabled by a workspace admin, OAuth with `genie` scope, and `SELECT` on the data. In the reference workspace the call returned *"The requested resource was not found"* (preview not enabled), so it is **untested**.
-- MAGIC - **Genie One MCP:** `system.ai.genie_one_mcp` exists as a securable (listed with `databricks ai-gateway list-mcp-services`) and answers questions grounded in the ontology, with the caller's UC permissions. This is how an external assistant (for example an in-house assistant) could use it; a possible follow-up, not part of this lab. Calling it was not tested.
-- MAGIC - External BI semantic models can feed learned knowledge through a Unity Catalog connection (OAuth M2M); out of scope for this workshop.

-- COMMAND ----------

-- MAGIC %md
-- MAGIC ## FALLBACK: instructor demo
-- MAGIC If Pages, domains or Genie One are not enabled for attendees:
-- MAGIC 1. Run sections 1 to 4 (pure SQL, standard UC privileges).
-- MAGIC 2. Show the certification check marks in Catalog Explorer and the SQL editor.
-- MAGIC 3. Show a pre-created Page and a Genie One answer with a citation from your own workspace (screenshots in the slide deck).
-- MAGIC 4. State plainly which parts are Beta and which need admin enablement.

-- COMMAND ----------

-- MAGIC %md
-- MAGIC ## Cleanup (optional)
-- MAGIC Remove the demo table and tags:

-- COMMAND ----------

DROP TABLE IF EXISTS IDENTIFIER(:catalog || '.' || :schema_prefix || 'gateway.legacy_equipment_extract');
