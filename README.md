# BIW 33103 Distributed Database Project
## Real-Time Driver Dispatch, Route Matching & Food Delivery System (Grab / Foodpanda) · MySQL 8.0

### What is here

| Path | Contents |
|---|---|
| `sql/01_schema_sites.sql` | DDL for the 3 sites (`grab_hq` = Site C, `grab_site_a` = Johor, `grab_site_b` = Klang Valley), with every PK, FK, CHECK and DEFAULT |
| `sql/02_replication.sql` | Replication triggers (HQ primary copy → Site A/B replicas), replication log, `sp_resync_replicas` |
| `sql/03_global_transparency.sql` | `grab_global` schema: transparency views, `fragment_catalog`, `fn_site_of_id`, `replica_status` |
| `sql/04_sample_data.sql` | Realistic sample data for all sites (Parit Raja / Batu Pahat / Kluang and KL / PJ / Subang) |
| `docs/01_distributed_design.md` | Chapter 2 material: ERD, fragmentation + justification, allocation, replication, transparency, demo script |
| `build_full_script.ps1` | Joins every `sql/NN_*.sql` file into `grab_full_script.sql` (the single script for the presentation) |
| `tests/test_distributed.sql` | 51 automated PASS/FAIL tests: fragmentation, transparency, replication, integrity constraints, cross-site consistency |

### How to run
**MySQL Workbench:** open `grab_full_script.sql` → Execute (⚡). It drops and recreates the `grab_*` databases, so it can be rerun as often as needed.

**Command line:**
```powershell
cmd /c '"C:\Program Files\MySQL\MySQL Server 8.0\bin\mysql.exe" -u root -p < grab_full_script.sql'
```

After changing any file in `sql\`, rebuild the single script:
```powershell
powershell -ExecutionPolicy Bypass -File .\build_full_script.ps1
```

### How to test
1. Run `grab_full_script.sql` first (see above).
2. In Workbench, open `tests\test_distributed.sql` and run the whole file (Ctrl+Shift+Enter).
3. Two result tabs appear: one row per test with **PASS/FAIL**, and a summary per area. All 51 should pass.

The tests leave the sample data unchanged: every change is rolled back or repaired. They can be rerun at any time. Run them again after adding your own files. A FAIL tells you what broke: its `actual` column shows the real value or the MySQL error.

### Rules for team members adding their work
1. Put your work in a new numbered file, so the build picks it up in order:
   `05_member1_….sql`, `06_member2_….sql`, `07_member3_….sql`, then shared work such as `08_transactions.sql`, `09_serializability.sql`, `10_2pc.sql`, `11_security_optimization.sql`.
2. Read through `grab_global` (e.g. `grab_global.food_order`) in queries and reports. This shows transparency.
3. Write to the correct site. Use `grab_global.fn_site_of_region()` / `fn_site_of_id()` inside procedures to pick `grab_site_a` or `grab_site_b`.
4. Name objects with your prefix, e.g. `sp_m1_place_order`, `trg_m2_…`, `rpt_m3_…`, so the marker can see who did what.
5. Rebuild and run the whole `grab_full_script.sql` before committing. It must run from top to bottom with no errors. Then run `tests\test_distributed.sql`; all tests must still pass.
6. If you create a new table, add it to `grab_global.fragment_catalog` (in file 03), or test #24 will fail.

### Rubric checklist (development part)
Each member: 2 decision-making queries, 2 stored procedures, 2 triggers, 2 cursor-based report procedures.

- [x] ERD (3NF) + fragmentation design + justification → `docs/01_distributed_design.md`
- [x] DDL for sites A/B/C with constraints, checks, defaults, replication/placement scripts → files 01–03
- [x] Distributed data population following the fragmentation rules → file 04
- [ ] Decision-making queries: 2 per member, multi-table + aggregates + views, strategic/tactical/operational
- [ ] Stored procedures: 2 per member, with parameters, validation and error handling (`SIGNAL`)
- [ ] Triggers: 2 per member, enforcing business rules
- [ ] Reports: 2 per member, procedures with parameters that **use a cursor**
- [ ] Distributed transaction control: shared/exclusive locks, deadlock + recovery, isolation levels
- [ ] Serializability testing: conflict/view serializability, schedules, screenshots
- [ ] 2PC simulation: coordinator + participants, commit/abort, failure + recovery, logs (MySQL `XA` transactions)
- [ ] Extra: indexes, functions, custom exceptions, roles/privileges, integration
