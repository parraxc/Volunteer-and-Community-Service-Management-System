# Principle 2 — audit from day one

See [implementation and verification notes](PRINCIPLE-2.md) for scope, limitations, build integration, and planned live tests.

- `00_infrastructure.sql`: append-only rejection journal and internal logger.
- `generate_history.py`: generates history tables, triggers, timelines and grid view from MySQL metadata.
- `generate_history.sh`: build-manifest entry for the generator.
- `history.generated.sql`: build-time output placeholder; never hand-maintain generated history DDL.
- `02_read_access.sql`: Manager query access through existing entitlement mappings.
- `query_examples.sql`: record-filtered, bounded audit and rejection queries for the future GUI.

Offline checks (no database connection or rebuild):

```sh
python3 -m unittest discover -s tests/audit -v
bash -n build.sh audit/generate_history.sh
```

Read/generate from an installed database without applying SQL (only when connection access is authorized):

```sh
BUILD_CNF=/path/to/local/client.cnf python3 audit/generate_history.py --output /tmp/history-preview.sql
```

The generator reads metadata and writes a SQL file; it does not execute generated DDL. No password belongs in source control or command arguments. Generated schema changes require maintenance-mode installation and live verification. No live database test pass is claimed yet.
