-- Databricks notebook source
-- MAGIC %md
-- MAGIC # Module 6b: Unity Gateway (15 min)
-- MAGIC
-- MAGIC **Goal:** govern AI services (models and MCP servers) with the same Unity Catalog model you use for tables: securables, `GRANT`/`REVOKE`, tags, limits, usage.
-- MAGIC
-- MAGIC **Status (Azure, Dec 2026):** Unity Gateway is **GA** (since 4 Aug 2026). **Beta:** service policies, agent services, `system.ai.dbsql` / `sandbox` / `web_search` MCPs (need the *Enhanced Unity Gateway* preview), the `ug` CLI flow for coding agents.
-- MAGIC
-- MAGIC **SQL-first, with exceptions.** Granting, revoking, tagging and querying system-provided models are SQL. *Listing/creating* services and setting rate limits are **not SQL** (CLI, REST or UI). Each non-SQL step is marked **[NOT SQL]**.
-- MAGIC
-- MAGIC | Marker | Meaning |
-- MAGIC |---|---|
-- MAGIC | CORE | do in the room (about 12 min) |
-- MAGIC | STRETCH | after the session / if time |
-- MAGIC | FALLBACK | instructor demo if a preview or privilege is missing |
-- MAGIC
-- MAGIC **Parameters:** `catalog` and `schema_prefix` widgets (your schema here is `<prefix>gateway`).

-- COMMAND ----------

-- MAGIC %md
-- MAGIC ## 0. Setup (CORE)
-- MAGIC Needs `USE CATALOG`, `CREATE SCHEMA` on your catalog. A dedicated schema keeps AI services separate from data.

-- COMMAND ----------

CREATE WIDGET TEXT catalog DEFAULT 'fleet_workshop';
CREATE WIDGET TEXT schema_prefix DEFAULT '';
CREATE WIDGET TEXT schema_prefix DEFAULT '';

-- COMMAND ----------

CREATE SCHEMA IF NOT EXISTS IDENTIFIER(:catalog || '.' || :schema_prefix || 'gateway')
  COMMENT 'Unity Gateway lab: governed model and MCP services';

-- COMMAND ----------

-- MAGIC %md
-- MAGIC ## 1. What is already governed? (CORE)
-- MAGIC Databricks-provided model services and MCP services live in the `system.ai` schema as **Unity Catalog securables**. Check the default grants.

-- COMMAND ----------

SHOW GRANTS ON SCHEMA system.ai;

-- COMMAND ----------

-- MAGIC %md
-- MAGIC **Look for** `account users` with `EXECUTE` on `system.ai`. In the reference workspace this default grant is present: **every user can invoke every system-provided model and Databricks-provided MCP unless an admin restricts it.** That is the first governance decision for the customer (see STRETCH 7 for GRANT policies).
-- MAGIC
-- MAGIC > Listing the services is **[NOT SQL]** (`SHOW MODEL SERVICES` is not supported). Use the UI (**Unity Gateway > Model services / MCPs**) or the CLI:
-- MAGIC > ```
-- MAGIC > databricks ai-gateway list-model-services     # 31 in the reference workspace
-- MAGIC > databricks ai-gateway list-mcp-services       # 12 in the reference workspace (genie_one_mcp, dbsql, sandbox, github, slack, ...)
-- MAGIC > ```

-- COMMAND ----------

-- MAGIC %md
-- MAGIC ## 2. Call a system-provided model service from SQL (CORE)
-- MAGIC `ai_query` accepts `system.ai.<model service>` directly. No endpoint to create.

-- COMMAND ----------

SELECT ai_query('system.ai.qwen35-122b-a10b',
                'In one sentence: why does an FPSO operator track equipment criticality?') AS answer;

-- COMMAND ----------

-- MAGIC %md
-- MAGIC *Model names change. If this fails with a not-found error, pick one from `databricks ai-gateway list-model-services`.*

-- COMMAND ----------

-- MAGIC %md
-- MAGIC ## 3. Create your own governed "virtual model" (CORE) **[NOT SQL]**
-- MAGIC A **custom model service** is a named, governed route to one or more models. Applications call the *service name*; you can swap the model behind it without changing the app, and attach grants, limits and tracking to the name.
-- MAGIC
-- MAGIC **Option A: UI.** Unity Gateway > Model services > **Create** > choose catalog `fleet_workshop`, schema `gateway`, name `fleet-assistant`, destination = a Databricks-hosted model, 100% traffic.
-- MAGIC
-- MAGIC **Option B: CLI** (spec in `sql/6b_fleet_assistant_service.json`):
-- MAGIC ```
-- MAGIC databricks ai-gateway create-model-service schemas/<catalog>.<prefix>gateway fleet-assistant \
-- MAGIC     --json @sql/6b_fleet_assistant_service.json
-- MAGIC ```
-- MAGIC Needs `CREATE SERVICE` + `USE SCHEMA` on the schema, `USE CATALOG`, and `EXECUTE` on every destination model.
-- MAGIC
-- MAGIC **Known limitation (verified):** `ai_query` does **not** support custom model services in this workspace. It returns *"ai_query does not support custom Unity Catalog model services"*. Call custom services over REST (step 5).

-- COMMAND ----------

-- MAGIC %md
-- MAGIC ## 4. Govern access with GRANT / REVOKE (CORE)
-- MAGIC Same privileges as tables. The securable keyword is `MODEL SERVICE` (`MCP SERVICE` for MCPs). Replace the group with one of your **account-level** groups.

-- COMMAND ----------

EXECUTE IMMEDIATE 'GRANT EXECUTE ON MODEL SERVICE ' || :catalog || '.' || :schema_prefix || 'gateway.`fleet-assistant` TO `account users`';

-- COMMAND ----------

EXECUTE IMMEDIATE 'SHOW GRANTS ON MODEL SERVICE ' || :catalog || '.' || :schema_prefix || 'gateway.`fleet-assistant`';

-- COMMAND ----------

EXECUTE IMMEDIATE 'REVOKE EXECUTE ON MODEL SERVICE ' || :catalog || '.' || :schema_prefix || 'gateway.`fleet-assistant` FROM `account users`';

-- COMMAND ----------

-- MAGIC %md
-- MAGIC > `GRANT`/`REVOKE`/`SHOW GRANTS` do not accept `IDENTIFIER()`, so the cells use `EXECUTE IMMEDIATE` (tested). The service name contains a hyphen so it needs backticks.
-- MAGIC
-- MAGIC **Callers need:** `EXECUTE` on the service, plus `USE CATALOG` and `USE SCHEMA` on its parents. Do **not** give end users `USE CONNECTION` on MCP connections (it bypasses tool selection and policies).

-- COMMAND ----------

-- MAGIC %md
-- MAGIC ## 5. Call the service and set limits (CORE) **[NOT SQL]**
-- MAGIC **Call (REST).** The caller must have `EXECUTE`:
-- MAGIC ```
-- MAGIC databricks api post /ai-gateway/mlflow/v1/chat/completions --json '{
-- MAGIC   "model": "<catalog>.<prefix>gateway.fleet-assistant",
-- MAGIC   "max_tokens": 50,
-- MAGIC   "messages": [{"role": "user", "content": "Name two FPSO safety-critical systems."}]}'
-- MAGIC ```
-- MAGIC Verified in the reference workspace (returns a normal chat completion).
-- MAGIC
-- MAGIC **Rate limits** are part of the service config: UI (**Rate limits** toggle) or CLI. Verified accepted shape (`sql/6b_rate_limits.json`):
-- MAGIC ```
-- MAGIC databricks ai-gateway update-model-service model-services/<catalog>.<prefix>gateway.fleet-assistant \
-- MAGIC     config.rate_limits --json @sql/6b_rate_limits.json
-- MAGIC ```
-- MAGIC Keys: `RATE_LIMIT_KEY_SERVICE` (whole service), `RATE_LIMIT_KEY_USER_DEFAULT` (per user), `RATE_LIMIT_KEY_USER` (+`principal`), renewal `RATE_LIMIT_RENEWAL_PERIOD_MINUTE`, with `requests` (QPM) or `tokens` (TPM). MCP services support QPM only.
-- MAGIC
-- MAGIC **Honest caveat:** in the reference workspace the limits were **stored and read back correctly, but throttling was not observed** (45 parallel calls against a 30/min service limit, and 8 against a 2/min limit, all succeeded; the caller was the service owner and propagation delay was not ruled out). Treat enforcement as **unverified**; show the configuration and the docs, and test in your workspace before promising behaviour.

-- COMMAND ----------

-- MAGIC %md
-- MAGIC ## 6. Where the controls live (CORE, discussion)
-- MAGIC | Control | Where | Notes |
-- MAGIC |---|---|---|
-- MAGIC | Who may call | `GRANT EXECUTE` (SQL) | verified |
-- MAGIC | Which models/tools | custom service destinations; MCP tool selection | tool selection is a UI/API setting at registration |
-- MAGIC | Per-call rules | **service policies** | **Beta**, needs the *Unity Gateway Service Policies* preview (workspace admin) |
-- MAGIC | How much | rate limits (QPM/TPM), **budgets** | budgets are set by account/workspace admins (Governance Hub or Budget API) |
-- MAGIC | What happened | `system.ai_gateway.usage`, usage dashboard | **billed** feature; see STRETCH 8 |
-- MAGIC
-- MAGIC **Important boundary:** workspace **managed MCP endpoints** (AI Search, UC functions, Genie agent) **bypass** Unity Gateway tracing, grants, policies and guardrails; they rely on the underlying resource's permissions. Unity Gateway-governed MCPs are the ones registered as `system.ai.*` or in your own schema.

-- COMMAND ----------

-- MAGIC %md
-- MAGIC ## STRETCH 7. GRANT policies by tag (untested here)
-- MAGIC Instead of per-object grants, one ABAC policy per securable type matches services by **governed tag**. Needs: `MANAGE` on the schema, a compute running **DBR 18 LTS or above** for SQL, and a governed tag. Docs: *Govern models and MCPs with GRANT policies*.
-- MAGIC
-- MAGIC **Do not run these against `system.ai` in a shared account without admin sign-off.** Scope to your own schema:
-- MAGIC ```sql
-- MAGIC CREATE POLICY grant_approved_models
-- MAGIC ON SCHEMA <catalog>.<prefix>gateway
-- MAGIC COMMENT 'EXECUTE on model services tagged approved'
-- MAGIC TO `account users`
-- MAGIC GRANT EXECUTE FOR MODEL SERVICES
-- MAGIC WHEN has_tag_value('access_status', 'approved');
-- MAGIC
-- MAGIC CREATE POLICY grant_approved_mcps
-- MAGIC ON SCHEMA <catalog>.<prefix>gateway
-- MAGIC COMMENT 'EXECUTE on MCP services tagged approved'
-- MAGIC TO `account users`
-- MAGIC GRANT EXECUTE FOR MCP SERVICES
-- MAGIC WHEN has_tag_value('access_status', 'approved');
-- MAGIC ```
-- MAGIC The `access_status` governed tag must exist first. **In the reference account the tag-policy quota was already reached, so a new governed tag could not be created. Not tested.** System-provided models carry an automatic `ai.model_family` system tag you can reference without creating anything.

-- COMMAND ----------

-- MAGIC %md
-- MAGIC ## STRETCH 8. Usage tracking (needs a system-table grant)
-- MAGIC Usage is logged to `system.ai_gateway.usage` (columns include `endpoint_name`, `requester`, `destination_model`, `latency_ms`, `event_time`). **Usage tracking is a billed Unity Gateway feature.** A metastore admin must grant you `USE SCHEMA` on `system.ai_gateway` and `SELECT` on the table. In the reference workspace this returned `INSUFFICIENT_PERMISSIONS`, so the query below is **untested**.

-- COMMAND ----------

-- Run only if you have been granted access (otherwise skip; see FALLBACK).
SELECT date_trunc('hour', event_time) AS hr,
       endpoint_name,
       requester,
       count(*)           AS calls,
       avg(latency_ms)    AS avg_latency_ms
FROM system.ai_gateway.usage
WHERE event_time >= current_timestamp() - INTERVAL 1 DAY
GROUP BY ALL
ORDER BY hr DESC
LIMIT 50;

-- COMMAND ----------

-- MAGIC %md
-- MAGIC ## STRETCH 9. Register an MCP server **[NOT SQL]**, and `ug`
-- MAGIC **Register (UI):** Unity Gateway > MCPs > **+ MCP** > *Connect an existing MCP server* > pick catalog/schema, name (immutable), HTTP connection (URL + auth) > **Create & load tools** > choose tools (`get_*` style prefixes are supported; `!delete_*` exclusions are not) > **Create MCP Service**. Needs `CREATE SERVICE` on the schema and `CREATE CONNECTION` (or `USE CONNECTION`). Server must support **Streamable HTTP** and be reachable from the workspace.
-- MAGIC
-- MAGIC **Share:** callers need `EXECUTE` on the MCP + `USE CATALOG`/`USE SCHEMA`.
-- MAGIC
-- MAGIC **`ug` CLI:** launches/configures *coding agents* through the gateway (`ug claude`, `ug mcp add|list|remove`). It edits local coding-agent configuration, so we **do not run it in the workshop**; show it as a slide only. Not tested for this lab.
-- MAGIC
-- MAGIC **Link to an in-house assistant:** an assistant could call governed data through the **Genie One MCP** (`system.ai.genie_one_mcp`). It exists as a securable in the reference workspace; the *Genie One API* is Beta and needs a workspace-admin preview (not enabled there). This is a possible follow-up, not a workshop deliverable.

-- COMMAND ----------

-- MAGIC %md
-- MAGIC ## FALLBACK: instructor demo path
-- MAGIC Use when previews/privileges are missing in your workspace:
-- MAGIC 1. Show **Unity Gateway > Model services** and **MCPs** in the UI (list, permissions tab, rate-limit toggle).
-- MAGIC 2. Run sections 1, 2 and 4 live (these only need standard UC privileges + a SQL warehouse).
-- MAGIC 3. Show the `rate_limits` JSON and the usage dashboard screenshots from the pre-read; state clearly that usage tables need an admin grant.
-- MAGIC 4. Skip STRETCH 7 if no governed tag can be created.

-- COMMAND ----------

-- MAGIC %md
-- MAGIC ## Cleanup
-- MAGIC ```
-- MAGIC databricks ai-gateway delete-model-service model-services/<catalog>.<prefix>gateway.fleet-assistant
-- MAGIC ```
-- MAGIC (the service costs nothing when idle, but remove it after the workshop).

-- COMMAND ----------

DROP TABLE IF EXISTS IDENTIFIER(:catalog || '.' || :schema_prefix || 'gateway.legacy_equipment_extract');
