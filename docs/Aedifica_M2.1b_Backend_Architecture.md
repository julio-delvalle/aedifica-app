# Aedifica — M2.1b Backend Architecture and Security Record

**Status:** completed and deployed  
**Completion date:** 2026-09-07  
**Repository:** `julio-delvalle/aedifica-app`  
**Implementation commit:** `aa620d5` — `feat(backend): add Supabase core schema`  
**Supabase project:** `aedifica`  
**Project ref:** `vtpwtwdesevdvmhvryzp`  
**Project URL:** `https://vtpwtwdesevdvmhvryzp.supabase.co`

## 1. Purpose and scope

M2.1b establishes a clean, normalized and reproducible backend for Aedifica in a **new Supabase/PostgreSQL project**. The previous backend was not restored. Its insecure or incomplete structures were not copied.

The work delivered:

- a versioned SQL migration structure in the application repository;
- ten normalized application tables;
- referential, range and state-consistency constraints;
- indexes for foreign keys, common access paths and idempotency;
- automatic profile provisioning from Supabase Auth;
- automatic `updated_at` maintenance;
- least-privilege table grants and Row Level Security (RLS);
- two authenticated, transactional inventory RPCs;
- local and remote validation, including two-user isolation and concurrency tests.

This milestone deliberately excludes legacy data import, seed assets, Flutter configuration and UI work. Those belong to M2.1c and later tasks.

## 2. Reproducible migration structure

The deployed schema is fully represented by these files:

| Order | Migration | Responsibility |
| --- | --- | --- |
| 1 | `20260906064438_01_core_schema.sql` | Tables, keys, constraints and base indexes |
| 2 | `20260906064439_02_profile_trigger.sql` | Profile provisioning and `updated_at` triggers |
| 3 | `20260906064440_03_rls_policies_and_grants.sql` | Schema/table privileges and RLS policies |
| 4 | `20260906064441_04_inventory_functions.sql` | Transactional inventory RPCs and confirmation idempotency index |

The migration history was applied locally from an empty database and then pushed to the linked remote project. All four local timestamps match the four remote timestamps.

## 3. Data model overview

### 3.1 Identity, catalog and detector model

```mermaid
erDiagram
    AUTH_USERS ||--|| PROFILES : provisions
    BUILDS ||--o{ BUILD_PARTS : requires
    PARTS ||--o{ BUILD_PARTS : appears_in
    DETECTOR_MODELS ||--o{ DETECTOR_CLASSES : defines
    PARTS o|--o{ DETECTOR_CLASSES : maps_to

    AUTH_USERS {
        uuid id PK
    }
    PROFILES {
        uuid id PK_FK
        text display_name
        timestamptz created_at
        timestamptz updated_at
    }
    PARTS {
        text part_number PK
        text name
        text image_path
    }
    BUILDS {
        uuid id PK
        bigint legacy_id UK
        text name
        text cover_image_path
        text manual_path
        text source_url
    }
    BUILD_PARTS {
        uuid build_id PK_FK
        text part_number PK_FK
        int quantity_required
    }
    DETECTOR_MODELS {
        uuid id PK
        text provider
        text model_name
        text model_version
        boolean is_active
    }
    DETECTOR_CLASSES {
        uuid detector_model_id PK_FK
        int class_id PK
        text raw_label
        text part_number FK
        boolean is_supported
    }
```

### 3.2 Scans, detections and inventory

```mermaid
erDiagram
    PROFILES ||--o{ SCANS : owns
    DETECTOR_MODELS o|--o{ SCANS : executes_with
    SCANS ||--o{ DETECTIONS : contains
    PARTS o|--o{ DETECTIONS : predicted_as
    PARTS o|--o{ DETECTIONS : resolved_as
    PROFILES ||--o{ USER_INVENTORY : owns
    PARTS ||--o{ USER_INVENTORY : balances
    PROFILES ||--o{ INVENTORY_TRANSACTIONS : owns
    PARTS ||--o{ INVENTORY_TRANSACTIONS : changes
    SCANS o|--o{ INVENTORY_TRANSACTIONS : originates
    INVENTORY_TRANSACTIONS o|--o| INVENTORY_TRANSACTIONS : reverses

    SCANS {
        uuid id PK
        uuid user_id FK
        uuid detector_model_id FK
        text source
        text status
        text image_path
        timestamptz confirmed_at
    }
    DETECTIONS {
        uuid id PK
        uuid scan_id FK
        int class_id
        text raw_class
        float confidence
        float bbox_x
        float bbox_y
        float bbox_width
        float bbox_height
        text predicted_part_number FK
        text resolved_part_number FK
        text review_status
    }
    USER_INVENTORY {
        uuid user_id PK_FK
        text part_number PK_FK
        int quantity
        timestamptz updated_at
    }
    INVENTORY_TRANSACTIONS {
        uuid id PK
        uuid user_id FK
        uuid scan_id FK
        text part_number FK
        int quantity_change
        text source
        uuid reversal_of FK
        jsonb metadata
    }
```

## 4. Table definitions and business rules

### `profiles`

One public application profile per `auth.users` record.

- `id` is both the primary key and an FK to `auth.users(id)` with cascade deletion.
- No email, password, credential or duplicated authentication data is stored.
- `display_name` is the only column editable by the authenticated client.
- `created_at` and `updated_at` are server timestamps.

### `parts`

Canonical part catalog keyed by manufacturer part number.

- `part_number` and `name` must be nonblank.
- `image_path` is optional and will be populated during the seed/assets stage.
- A part referenced by a BOM, inventory balance or ledger entry cannot be deleted.

### `builds`

Buildable models or sets.

- UUID application primary key.
- Optional, unique and positive `legacy_id` preserves traceability to the former dataset.
- Supports cover image, manual and external source URL paths.
- `name` must be nonblank.

### `build_parts`

Normalized bill of materials (BOM).

- Composite primary key: `(build_id, part_number)`.
- `quantity_required` must be strictly positive.
- Deleting a build cascades its BOM rows; deleting a referenced part is restricted.

### `detector_models`

Registry of ML detector versions.

- `(provider, model_name, model_version)` is unique.
- Provider, model name and version cannot be blank.
- A partial unique index permits **at most one active detector model**.

### `detector_classes`

Maps detector output classes to supported catalog parts.

- Composite primary key: `(detector_model_id, class_id)`.
- Class IDs are nonnegative and raw labels cannot be blank.
- A class marked `is_supported = true` must reference a catalog part.
- Deleting a detector model cascades its class mappings.

### `scans`

One camera, gallery or physical-sorter detection run belonging to one user.

- Valid sources: `camera`, `gallery`, `sorter`.
- Valid states: `pending_review`, `confirmed`, `cancelled`, `failed`.
- `confirmed_at` must be populated only when status is `confirmed`.
- The client cannot directly transition a scan to `confirmed`; only `confirm_scan()` can do so.
- Indexes support owner/date history and detector-model lookup.

### `detections`

One row per bounding-box prediction within a scan.

- `class_id` is nonnegative; `raw_class` cannot be blank.
- Confidence is normalized to `[0, 1]`.
- Bounding-box coordinates use normalized center coordinates: `bbox_x` and `bbox_y` are in `[0, 1]`.
- Width and height are strictly positive and no greater than 1: `(0, 1]`.
- Edge-containment constraints are intentionally not enforced at the database layer, allowing later clipping of predictions that slightly cross an image boundary.
- Review states: `pending`, `accepted`, `rejected`, `corrected`.
- `accepted` and `corrected` require `resolved_part_number`; `pending` and `rejected` require it to be null.
- One detection corresponds to one physical piece when a scan is confirmed.

### `user_inventory`

Current on-hand balance per user and part.

- Composite primary key: `(user_id, part_number)`.
- Quantity can never be negative.
- Direct client writes are forbidden; all mutations pass through authenticated RPCs.
- This table is the current balance, not the history.

### `inventory_transactions`

Append-only audit ledger of inventory changes.

- `quantity_change` must be nonzero.
- Sources: `manual`, `scan`, `sorter`, `reversal`, `system`.
- Only `reversal` rows may have `reversal_of`, and each transaction can be reversed at most once.
- A partial unique index permits at most one `scan`/`sorter` transaction per `(scan_id, part_number)`, preventing duplicate scan application.
- Direct client INSERT, UPDATE and DELETE are forbidden.

## 5. Referential behavior

| Parent → child/reference | Delete behavior | Reason |
| --- | --- | --- |
| `auth.users` → `profiles` | CASCADE | Remove the application profile with the Auth identity |
| `profiles` → user-owned rows | CASCADE | Remove scans, balances and ledger ownership with the profile |
| `builds` → `build_parts` | CASCADE | BOM rows have no meaning without their build |
| `detector_models` → `detector_classes` | CASCADE | Class mappings belong to a detector version |
| `scans` → `detections` | CASCADE | Raw detections belong to their scan |
| `parts` → BOM/inventory/ledger | RESTRICT/NO ACTION | Preserve historical and inventory integrity |
| `scans` → ledger | RESTRICT | Preserve the source of applied inventory changes |
| ledger → `reversal_of` | RESTRICT | Preserve the audit chain |

## 6. Authentication and automatic triggers

### Profile provisioning

`public.handle_new_user()` is a `SECURITY DEFINER` trigger function with an empty `search_path`. After a row is inserted in `auth.users`, it creates the matching `public.profiles` row.

Display-name metadata is selected in this priority order:

1. `display_name`
2. `full_name`
3. `name`
4. `username`

Whitespace is trimmed and a blank value becomes `NULL`. `ON CONFLICT (id) DO NOTHING` makes provisioning safe against an existing matching profile. The current Flutter registration flow sends the `name` key.

### Timestamp maintenance

`public.set_updated_at()` updates `NEW.updated_at` before updates on:

- `profiles`
- `parts`
- `builds`
- `user_inventory`

It is not `SECURITY DEFINER`. PUBLIC execute permission is revoked from both helper functions.

## 7. RLS and least-privilege access

RLS is enabled on all ten public tables. It is intentionally **not forced**, allowing table-owner `SECURITY DEFINER` functions to perform tightly controlled server-side mutations.

`CREATE` on schema `public` is revoked from the `PUBLIC` pseudo-role. `anon` and `authenticated` receive only schema `USAGE`, never `CREATE`. Table privileges are first revoked and then selectively granted.

| Table group | Anonymous | Authenticated client | Server-controlled behavior |
| --- | --- | --- | --- |
| `parts`, `builds`, `build_parts`, `detector_models`, `detector_classes` | SELECT all | SELECT all | Client mutation denied |
| `profiles` | No access | SELECT own; UPDATE own `display_name` only | Created by Auth trigger |
| `scans` | No access | SELECT own; INSERT own pending; limited UPDATE while pending | Confirmation reserved for RPC |
| `detections` | No access | SELECT through own scan; INSERT pending; update review fields while scan pending | Prediction fields immutable after insert |
| `user_inventory` | No access | SELECT own | Mutated by inventory RPCs only |
| `inventory_transactions` | No access | SELECT own | Append-only writes from RPCs only |

Ownership is always derived from `auth.uid()`; no privileged function accepts a caller-supplied `user_id`.

## 8. Inventory RPCs

### `adjust_inventory`

```sql
public.adjust_inventory(
    p_part_number text,
    p_quantity_change integer
)
returns table (
    transaction_id uuid,
    new_quantity integer
)
```

Rules:

- authenticated callers only;
- rejects null/blank or unknown part numbers;
- rejects a null or zero change;
- positive adjustments use an atomic upsert;
- negative adjustments use a conditional atomic update and cannot make inventory negative;
- inserts one `manual` ledger row in the same database transaction;
- any failure rolls back both balance and ledger changes.

### `confirm_scan`

```sql
public.confirm_scan(p_scan_id uuid)
returns table (
    confirmed_scan_id uuid,
    applied_transaction_count integer,
    total_quantity_added integer,
    already_confirmed boolean
)
```

```mermaid
flowchart TD
    A["Lock caller-owned scan"] --> B{"Current status"}
    B -->|confirmed| C["Return prior totals; no mutation"]
    B -->|not pending| D["Reject"]
    B -->|pending| E{"Pending detections?"}
    E -->|yes| D
    E -->|no| F["Aggregate accepted/corrected by part"]
    F --> G["Update balances + append ledger"]
    G --> H["Mark scan confirmed"]
```

Rules:

- authenticated callers only;
- the ownership predicate is part of the `SELECT ... FOR UPDATE`, so one user cannot lock another user's scan;
- only a caller-owned `pending_review` scan can be newly confirmed;
- every detection must already be reviewed;
- accepted/corrected detections are grouped by resolved part; rejected detections add nothing;
- current balances and one ledger row per resolved part are written atomically;
- sorter scans produce `sorter` transactions; camera/gallery scans produce `scan` transactions;
- a scan with all detections rejected can confirm with zero applied transactions;
- repeated or concurrent calls are idempotent and cannot double-add inventory.

## 9. Validation evidence

### Schema and migration validation

- Repeated clean local database resets applied all four migrations without SQL errors.
- Exactly ten expected public tables were present.
- Expected primary keys, foreign keys, checks, indexes, partial unique indexes, triggers and functions were inspected directly in PostgreSQL.
- `supabase db lint --local` reported `No schema errors found`.
- Remote `supabase db push --linked` applied all four migrations successfully.
- `supabase migration list --linked` showed matching local and remote timestamps for all four migrations.
- `supabase db lint --linked` reported `No schema errors found`.

### Authentication and trigger validation

- Creating a local Auth user created exactly one matching profile.
- The current Flutter `data: {'name': name}` payload produced the trimmed display name.
- Blank metadata produced a null display name.
- Updating a profile advanced `updated_at`.
- Test identities and records were removed with a final clean reset.

### RLS and privilege validation

A 31-check, two-user REST test suite passed:

- anonymous catalog reads allowed;
- anonymous access to private tables denied;
- anonymous catalog writes denied;
- users saw only their own profile, scans, detections, balances and ledger entries;
- cross-user reads and writes were denied or affected zero rows;
- clients could not confirm scans directly;
- prediction confidence and bounding-box fields were immutable after insert;
- inventory balances and ledger rows were client-read-only;
- all ten tables had RLS enabled and not forced;
- `anon` and `authenticated` had schema `USAGE` but not `CREATE`.

### RPC and concurrency validation

- Manual `+5` then `-2` produced balance `3` and two ledger rows.
- An attempted `-4` was rejected without changing balance or history.
- Unknown parts and zero adjustments were rejected.
- User inventories remained isolated.
- Scan confirmation rejected unreviewed, failed and cancelled scans.
- Accepted/corrected detections aggregated correctly; rejected detections were ignored.
- Repeating confirmation returned `already_confirmed = true` with no additional mutation.
- All-rejected and physical-sorter scans behaved correctly.
- Two overlapping confirmation sessions serialized on the scan row; the second returned the already-confirmed result.
- The unique partial index independently rejected a duplicate scan ledger row.

### Remote API smoke test

Using only the remote publishable key as the anonymous role:

| Request | Result | Interpretation |
| --- | --- | --- |
| `GET /rest/v1/parts` | `HTTP 200`, `[]` | Public catalog access works; seed is intentionally pending |
| `GET /rest/v1/profiles` | `HTTP 401`, PostgreSQL `42501` | Anonymous profile access is denied |
| `POST /rest/v1/rpc/adjust_inventory` | `HTTP 401`, PostgreSQL `42501` | Anonymous inventory mutation is denied |

No secret/service-role key was used or committed.

## 10. Deployment and source-control record

- Backend commit: `aa620d5` (`feat(backend): add Supabase core schema`).
- Pushed successfully to `origin/main` in `julio-delvalle/aedifica-app`.
- The same four committed migrations were deployed manually with the Supabase CLI; Supabase was not connected directly to GitHub.
- `supabase/.temp` is ignored and the linked project reference is not committed.
- `supabase/config.toml` contains local project configuration and environment-variable placeholders, not credentials.
- Existing unrelated Flutter/macOS work remained unstaged and outside the backend commit.

## 11. Operational commands

### Local development

```bash
supabase start --network-id aedifica-local
supabase db reset --network-id aedifica-local
supabase db lint --local
supabase stop
```

The explicit `aedifica-local` Docker network is required for this project environment. Without it, the Supabase CLI version used during M2.1b could move the database container to the default network during reset while other services remained on the custom network, producing internal DNS/health-check failures. This was an infrastructure issue, not a schema failure.

### Remote deployment verification

```bash
supabase migration list --linked
supabase db push --linked --dry-run
supabase db push --linked
supabase db lint --linked
```

Always inspect the dry run before a production push. Do not place database passwords, secret/service-role keys or access tokens in commands, source files or Todoist comments.

## 12. Deliberate exclusions and next work

The following were **not** part of M2.1b:

- restoration of the previous Supabase project or its old schema;
- legacy SQL import or `seed.sql` creation;
- upload of piece/build images or PDF manuals;
- insertion of catalog, BOM or detector-model rows;
- Flutter Supabase URL/key configuration;
- authenticated remote-user smoke tests;
- UI implementation or redesign;
- reversal RPC implementation.

M2.1c should transform and import the audited legacy extracts, prepare assets and seed data, configure Flutter safely through build/environment variables, and execute the first end-to-end authenticated smoke tests against the new backend.

## 13. Acceptance conclusion

M2.1b meets its intended acceptance criteria: the new backend is normalized, migration-driven, deployed, lint-clean, protected by tested least-privilege RLS, and provides transactional/idempotent inventory operations. It is ready for controlled seed import and application integration in M2.1c without restoring the former backend or advancing prematurely to UI work.
