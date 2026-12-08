# Lab 6c: Genie Ontology: shared business context (15 min)

> **Names in this guide:** every notebook has two widgets, `catalog` and `schema_prefix` (your own prefix, for example `alice_`). A table written `gold.fact_work_order` means `<catalog>.<schema_prefix>gold.fact_work_order`, and a Volume path `raw/landing` means `/Volumes/<catalog>/<schema_prefix>raw/landing`. Run `notebooks/00_setup` first.

**Notebook:** `notebooks/06c_genie_ontology.sql` · **Reset:** `sql/6c_reset.sql`
**Status:** Genie Ontology reported **GA** on Azure (9 Nov 2026); **Pages = Beta**; **Genie One API = Beta** (workspace-admin preview).
**Depends on:** Module 5 metric views `gold.mv_maintenance`, `gold.mv_assets`.

## Objective
Understand how Genie combines **modeled knowledge** (what you define and certify) with **learned knowledge** (what it extracts from your assets and usage), and do the modeling steps: certify, deprecate, assign a domain, define a Page.

## Prerequisites
| Need | Who provides |
|---|---|
| Metric views from Module 5 | Module 5 |
| `ASSIGN` on governed tag `system.certification_status` | tag/account admin |
| Owner of the objects (or `APPLY TAG` + `USE SCHEMA` + `USE CATALOG`) | catalog owner |
| Genie One access (consumer access entitlement or higher) | workspace admin |
| For a custom domain: a governed tag + domain-curator rights | account admin |

**Admin pre-flight (do before the session):**
| Feature | Setting | Who | How to verify |
|---|---|---|---|
| Genie Ontology | Reported GA / on by default from Nov 2026; confirm in your account | account admin | Genie One answers cite ontology sources; check release notes |
| Certification tag | `ASSIGN` on `system.certification_status` for workshop users | tag owner / account admin | `ALTER VIEW ... SET TAGS ('system.certification_status'='certified')` succeeds |
| Custom domains | a **governed tag** per domain + curator permission; **check the account tag-policy quota** | account admin | `databricks tag-policies create-tag-policy <key>` succeeds; `databricks domains list-domains` |
| Pages (Beta) | curator on a domain; feature availability | domain curator | Create Page button visible in the domain |
| Genie One API (Beta) | **Genie One API** preview | **workspace admin** (Previews page) | `POST /api/2.0/genie/one/responses` not "resource not found" |
| Genie One MCP | `EXECUTE` on `system.ai.genie_one_mcp`; managed MCP preview as needed | workspace/account admin | `databricks ai-gateway list-mcp-services` shows it |
| External BI semantic models (optional) | UC connection with OAuth M2M | admin | out of scope here |

## Steps
### CORE (about 12 min)
1. **Inspect modeled knowledge** (§1): `DESCRIBE TABLE <catalog>.gold.mv_maintenance`. *Expect:* descriptions and `synonyms` JSON per column/measure (e.g. `backlog` for Open Work Orders, `FPSO` for Vessel).
2. **Certify** (§2): set `system.certification_status = 'certified'` on `mv_maintenance` and `mv_assets`. *Expect:* statements succeed; check mark in Catalog Explorer.
3. **Deprecate** (§3): create `gateway.legacy_equipment_extract`, tag it `deprecated`. *Expect:* restricted icon.
4. **Verify with SQL** (§4): query `system.information_schema.table_tags`. *Expect (reference):* the two metric views `certified`, the legacy table `deprecated`.
5. **Domain** (§5): assign the built-in General domain with `SET TAGS ('system.general_domain' = '')`. *(SQL, works.)* Custom domain is **UI/CLI, not SQL** and needs a governed tag.
6. **Create a Page** (§6, **UI, not SQL, Beta**): "Corrective share" with description, synonyms, body, related assets (`mv_maintenance`), source.
7. **Generate usage** (§7): run the two `MEASURE()` queries so Genie has real queries to learn from.
8. **Ask Genie One** (§8, **UI**): the three suggested questions; check citations and the SQL shown.

### STRETCH
9. Genie One API call, Genie One MCP from an external assistant (for example from an in-house assistant), external semantic-model import.

## What we verified (reference workspace, 7 Dec 2026)
- Certify metric views (`ALTER VIEW ... SET TAGS`), deprecate a table, read tags back from `information_schema.table_tags` (both the system and per-catalog forms). ✅
- Assign a table/view to the built-in General domain with `system.general_domain`. ✅
- `UNSET TAGS` reset. ✅ · `MEASURE()` queries on `mv_maintenance` with the notebook's names. ✅
- `databricks domains list-domains` works (Public Preview). ✅
- Create governed tag / custom domain: ❌ **blocked**: *"The maximum number of tag policies allowed is reached for the account"*, then *"Tag policy ... not found"*. (Shared Databricks demo account; a customer account may differ.)
- Pages: ❌ **no SQL/CLI/API surface found**; not created. Documented from the Microsoft Learn Pages and Domains articles.
- Genie One UI answers / ontology snippet behaviour: ❌ **not exercised**.
- Genie One API: ❌ `POST /api/2.0/genie/one/responses` returned *"The requested resource was not found"* (preview not enabled).
- `system.ai.genie_one_mcp` exists as an MCP securable; calling it was not tested. ❌

## Troubleshooting
| Symptom | Cause / fix |
|---|---|
| Tag assignment denied | Need `ASSIGN` on `system.certification_status` and ownership / `APPLY TAG` on the object. |
| `ALTER VIEW` on a metric view | Use `ALTER VIEW`, not `ALTER TABLE`, for views and metric views. |
| Maximum tag policies reached | Account quota; ask the account admin to free quota or reuse an existing domain tag. |
| No "Create Page" | You are not a curator on the domain, or Pages (Beta) is unavailable; use FALLBACK. |
| Genie One ignores your definition | Modeled knowledge outranks learned, but only for assets the asker may see; check permissions, certification and that the Page is **published**. |
| Genie One API "not found" | Genie One API preview is off; ask a workspace admin. |

## Fallback (instructor demo)
Run §1 to §4 live (SQL only), then show a pre-built Page and a Genie One answer with its citation from your own workspace (slides). Be explicit that learned-knowledge behaviour is automatic and not editable per snippet.

## Cleanup
`sql/6c_reset.sql` removes tags and the demo table.

## Docs
- https://learn.microsoft.com/en-us/azure/databricks/genie/genie-ontology
- https://learn.microsoft.com/en-us/azure/databricks/uc-semantics/pages
- https://learn.microsoft.com/en-us/azure/databricks/uc-semantics/domains
- https://learn.microsoft.com/en-us/azure/databricks/data-governance/unity-catalog/certify-deprecate-data
- https://learn.microsoft.com/en-us/azure/databricks/genie-one/api
