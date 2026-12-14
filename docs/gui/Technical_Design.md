# GUI technical design supplement

## Architecture

![Application and reporting flow](architecture.svg)

Editable source: [architecture.drawio](architecture.drawio). This diagram shows the application service boundary, operational path, metadata/form generation, temporal history path and separately loaded reporting path. It assumes the latest main/v2.0 ODS, local classroom deployment and individual database-backed staff sessions. The existing ODS and warehouse ER diagrams remain under `docs/er/`; the GUI metadata extension is depicted below the flow.

The browser renders plain HTML/CSS/JavaScript. Flask owns authentication, session credentials, validation, role checks, bounded SQL and job orchestration. PyMySQL opens a short-lived connection for each database operation using the authenticated staff login. `GuiSession` resolves `USER()` to StaffMember and returns role entitlements, visible entity/field definitions, statuses and role-specific transitions. A separate caller-context `CURRENT_ROLE()` query confirms the expected active MySQL role; checking it inside a DEFINER routine would inspect the wrong context. Session identifier quoting is explicitly enabled so role parsing is stable. See the [MySQL role documentation](https://dev.mysql.com/doc/refman/26.7/en/roles.html).

## Metadata extension

`GuiEntity(EntityName PK, Label, Description, DisplayOrder, AllowCreate, AllowUpdate)` describes nine exposed entity screens. `GuiField(EntityName PK/FK, FieldName PK, Label, InputType, IsRequired, IsKey, IsGenerated, IsWritable, MaxLength, DomainName, LookupEntity, DisplayOrder, MinValue)` describes their controls. `GuiEntity 1 → N GuiField`; the only new physical FK is `GuiField.EntityName → GuiEntity.EntityName`. DomainName and LookupEntity describe renderer lookups, not physical foreign keys.

The installer derives field types/length/nullability/keys from `information_schema` and attaches existing IndicatorBinding domains. The renderer uses one maintenance form implementation, rather than separate hand-written screens. Status and role choices use the generic reference view. Assignment controls additionally use workflow flags and transitions. Searchable code/entity selectors load at most 100 matches per request; users refine searches to reach later entries. New model columns need a metadata regeneration, and a new whole entity needs a GuiEntity entry plus entitlements; the generic renderer then handles it.

## Reads, writes and errors

All table/entity identifiers are allowlisted by session metadata and checked for valid SQL identifier syntax. Search terms, filter values, keys and limits use bound parameters. ODS grids count matching rows then fetch one deterministic primary-key page, capped at 100. Warehouse grids independently page DuckDB reporting tables. Counts may still scan matching records; bounded response size is not a claim of constant-time querying. Audit uses a descending composite keyset cursor instead of an ever-growing OFFSET; its base view remains the temporal audit implementation.

Maintenance calls `GuiSaveRecord`: it resolves the actor in MySQL, checks existing role-to-asset business entitlements, checks editable/required fields and complete immutable primary keys, and constructs SQL using only metadata identifiers and bound JSON values. It starts/commits the business transaction. On SQL failure it rolls back and calls the existing rejected-attempt helper, which commits the rejection separately. Existing SaveAssignment/ApproveHours retain capacity, overlap, attendance and ownership authority. The app never retries writes automatically, avoiding an ambiguous second submission; retryable lock errors are presented for explicit user retry.

Structured JSON errors distinguish invalid/conflict/not-found/forbidden/critical/retry categories. Stored-procedure warnings are shown after a successful save. CSRF, same-origin mutation checks, strict cookies, one-hour server-memory sessions, payload limits and a restrictive content security policy protect the local service. Credentials and SQL traces are not returned to the browser. A future multi-worker deployment needs shared protected session storage.

## Reporting and incremental loading

Manager reporting reads `reporting.duckdb`, never substitutes ODS queries for warehouse results. An explicitly configured background action performs the existing non-destructive incremental load and reporting refresh. In-process locking serializes local reporting/refresh access and prevents duplicate GUI load jobs. Existing external CLI jobs need separate coordination.

The incremental selection now includes persisted assignments whose status, seat flag, attendance, approval, event or date differs from the warehouse, in addition to the approval watermark and new assignment keys. This fixes a missed-update case in the prior loader when a previously loaded unapproved assignment changed. The comparison sweep scans current source rows; it is not change-data-capture or a measured high-scale optimization. Deletes of assignments are outside the current protected workflow. Dimensions are still refreshed by the existing upsert strategy.

## Compatibility and limitations

This is an additive install on current main: the original build/tagged manifest is preserved, and the GUI installer is run after it. The addon adds no hours-approval flag and uses the current StatusName/ApprovedBy/ApprovedAt/VolunteerHours model. It regenerates audit objects for GuiEntity and GuiField without dropping history rows. GUI routine comments target schema version 2. Future core migrations should update/revalidate the extension accordingly.

The interface preserves current main's per-human MySQL authentication and direct maintenance grants; it does not implement the handout's stronger separate service identity/EXECUTE-only architecture. See the explicit gap and live acceptance requirements in [Testing and traceability](Testing_and_Traceability.md). Installation/real ODS paths remain unverified on MySQL in this workspace.
