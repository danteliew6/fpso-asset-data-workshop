# Lab 6b: Unity Gateway: govern AI services (15 min)

> **Names in this guide:** every notebook has two widgets, `catalog` and `schema_prefix` (your own prefix, for example `alice_`). A table written `gold.fact_work_order` means `<catalog>.<schema_prefix>gold.fact_work_order`, and a Volume path `raw/landing` means `/Volumes/<catalog>/<schema_prefix>raw/landing`. Run `notebooks/00_setup` first.

**Notebook:** `notebooks/06b_unity_gateway.sql` · **Support files:** `sql/6b_fleet_assistant_service.json`, `sql/6b_rate_limits.json`, `sql/6c_reset.sql`
**Status:** Unity Gateway is **GA** on Azure (since 4 Aug 2026); service policies, agent services and several `system.ai` MCPs are **Beta**.

## Objective
Treat AI services (models, MCP servers) as Unity Catalog securables: see what is exposed by default, create a governed model route, control who can call it, set limits, and know where usage is recorded.

## Prerequisites
| Need | Who provides |
|---|---|
| `USE CATALOG` + `CREATE SCHEMA` on the workshop catalog | workspace/metastore admin |
| `CREATE SERVICE` on the `gateway` schema (own catalog = already owner) | catalog owner |
| `EXECUTE` on the destination model service (default `account users` has it on `system.ai`) | n/a by default |
| Recent Databricks CLI with the `ai-gateway` command group (reference build used v1.28.0) for create/limits | attendee |
| A SQL warehouse (serverless recommended) | admin |

**Admin pre-flight (do before the session):**
| Feature | Setting | Who | How to verify |
|---|---|---|---|
| Model services (system-provided) | none; in `system.ai` | n/a | `SHOW GRANTS ON SCHEMA system.ai` returns rows; `databricks ai-gateway list-model-services` lists `system.ai.*` |
| Custom model services | `CREATE SERVICE` on the schema; Unity Gateway supported region | catalog owner | Lab step 3 returns a service |
| `ai_query` on `system.ai.<model>` | serverless / supported region | workspace admin | `SELECT ai_query('system.ai.<model>', 'hi')` returns text |
| Service policies (Beta) | **Unity Gateway Service Policies** preview | **workspace admin** (Previews page) | Policies tab visible on a service |
| `system.ai.dbsql` / `sandbox` / `web_search` MCPs (Beta) | **Enhanced Unity Gateway** preview | **account admin** (account console Previews) | MCPs usable in AI Playground |
| Usage queries | `USE SCHEMA` on `system.ai_gateway` + `SELECT` on `usage` | **metastore admin** | `SELECT * FROM system.ai_gateway.usage LIMIT 1` works |
| Usage dashboard | account admin creates it (Govern > Create Usage Dashboard) | **account admin** | Dashboard opens |
| GRANT policies by tag | governed tag(s) available (account tag-policy quota!) + DBR 18 LTS+ compute for SQL | account admin / tag owner | `databricks tag-policies list-tag-policies` count; create test tag |
| Budgets | account/workspace admin | admin | Governance Hub > AI page |

## Steps
### CORE (about 12 min)
1. **Setup** (notebook §0): create the `gateway` schema. *Expect:* schema exists.
2. **See the defaults** (§1): `SHOW GRANTS ON SCHEMA system.ai`. *Expect:* a row `account users | EXECUTE | SCHEMA | system.ai`. *Discuss:* everyone can call every system model and Databricks-provided MCP by default; who decides to change that?
3. **List services** (**not SQL**: in the UI open **Unity Gateway > Model services / MCP services**; facilitators can use the CLI): `databricks ai-gateway list-model-services` and `list-mcp-services`. *Reference workspace:* 31 model services, 12 MCP services (including `genie_one_mcp`, `dbsql`, `sandbox`, `github`, `slack`).
4. **Call a system model from SQL** (§2): `ai_query('system.ai.<model>', ...)`. *Expect:* a one-sentence answer. If the model name is not found, pick one from step 3.
5. **Create your model service** (§3, **not SQL**): in the UI (Unity Gateway > Model services > Create) or, for facilitators, `databricks ai-gateway create-model-service schemas/<catalog>.gateway fleet-assistant --json @sql/6b_fleet_assistant_service.json`. *Expect:* JSON echoing `model-services/<catalog>.gateway.fleet-assistant`.
6. **Govern access** (§4, SQL): `GRANT EXECUTE ON MODEL SERVICE ...` then `SHOW GRANTS ...` then `REVOKE ...`. *Expect:* the grant appears, then disappears.
7. **Call the service** (§5, REST, **not SQL**, facilitator demo) with `databricks api post /ai-gateway/mlflow/v1/chat/completions`. *Expect:* a chat completion. *Note:* `ai_query` does **not** support custom model services here (documented limitation).
8. **Rate limits** (§5, **not SQL**): in the UI on the service page, or (facilitator) apply `sql/6b_rate_limits.json`. *Expect:* `get-model-service` shows `rate_limits`.

### STRETCH
9. GRANT policies by tag (§ STRETCH 7), usage queries (§ STRETCH 8), register an MCP in the UI (§ STRETCH 9), budgets (admin UI).

## What we verified (reference workspace, 7 Dec 2026)
- Listing 31 model services and 12 MCP services via CLI. ✅
- Creating a custom model service via CLI; calling it over REST (15 sequential calls succeeded). ✅
- `GRANT` / `SHOW GRANTS` / `REVOKE` on a model service via SQL (`EXECUTE IMMEDIATE` form). ✅
- `ai_query` against `system.ai.<model>`. ✅ · `ai_query` against the custom service ❌ (documented limitation).
- Rate-limit config accepted and read back (`requests`, `RATE_LIMIT_KEY_SERVICE` / `RATE_LIMIT_KEY_USER_DEFAULT`). ✅ **Enforcement: not observed.** 45 parallel calls vs a 30/min limit and 8 vs a 2/min limit all succeeded (caller was the owner; propagation delay not excluded). Treat as unverified.
- Usage table: `INSUFFICIENT_PERMISSIONS` (no `USE SCHEMA` on `system.ai_gateway`). ❌ untested.
- GRANT policies by tag: not run (new governed tags blocked by the account tag-policy quota; needs DBR 18+). ❌ untested.
- MCP registration, `ug` CLI, service policies, budgets: documentation only, not exercised.

## Troubleshooting
| Symptom | Cause / fix |
|---|---|
| `ai_query does not support custom Unity Catalog model services` | Expected. Call custom services via REST or the AI Playground. |
| `GRANT ... IDENTIFIER(...)` parse error | `GRANT`/`REVOKE`/`SHOW GRANTS` do not accept `IDENTIFIER()`. Use `EXECUTE IMMEDIATE` (as in the notebook) or a literal name. |
| `SHOW MODEL SERVICES` syntax error | Not supported. List via CLI/UI. |
| `Preview is not enabled` / MCP missing | Ask the admin to enable the preview in the table above; use the FALLBACK demo. |
| `INSUFFICIENT_PERMISSIONS` on `system.ai_gateway` | Metastore admin grant needed. Usage tracking is also a **billed** feature. |
| Service name rejected | No periods/spaces; stored lowercase; hyphen needs backticks in SQL. |
| `ug` CLI | Edits local coding-agent config and targets a specific workspace. **Do not run in the workshop**; slide only. |

## Fallback (instructor demo)
Walk through Unity Gateway in the UI (Model services, MCPs, Permissions, Rate limits toggle), run §1, §2 and §4 live, show the rate-limit JSON, and show usage-dashboard screenshots. Say plainly which parts are Beta and which need admin grants.

## Cleanup
`databricks ai-gateway delete-model-service model-services/<catalog>.gateway.fleet-assistant` (no idle cost, but remove it). `sql/6c_reset.sql` resets tags and the demo table.

## Docs
- https://learn.microsoft.com/en-us/azure/databricks/ai-gateway
- https://learn.microsoft.com/en-us/azure/databricks/ai-gateway/register-mcp-service
- https://learn.microsoft.com/en-us/azure/databricks/ai-gateway/govern-mcp-service
- https://learn.microsoft.com/en-us/azure/databricks/ai-gateway/rate-limits
- https://learn.microsoft.com/en-us/azure/databricks/ai-gateway/budgets
- https://learn.microsoft.com/en-us/azure/databricks/ai-gateway/usage-tracking
- https://learn.microsoft.com/en-us/azure/databricks/ai-gateway/govern-access-to-models-with-grant-policies
