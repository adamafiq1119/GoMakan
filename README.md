# GoMakan: Distributed Food Delivery & Ride-Hailing Database
**BIW 33103 Distributed Database · UTHM · Semester I 2026/2027**
Real-Time Driver Dispatch, Route Matching & Food Delivery System (reference systems: Grab / Foodpanda) · MySQL 8.0

GoMakan is a distributed database spread over three sites:

| Site | Database | Holds |
|---|---|---|
| **A** | `grab_site_a` | Johor region: Parit Raja, Batu Pahat, Ayer Hitam, Kluang, Yong Peng, Sri Gading |
| **B** | `grab_site_b` | Klang Valley region: Bangsar, Petaling Jaya, Subang Jaya, Cheras, Shah Alam, Bukit Bintang |
| **C** | `grab_hq` | HQ: master copies of shared tables, full customer accounts, driver IC/bank data, all payments |
| global | `grab_global` | Views that rebuild every table from its fragments (transparency), no stored data |

It demonstrates horizontal, derived, vertical and hybrid fragmentation; synchronous replication from HQ to both sites; and fragmentation, location and replication transparency.

---

## Contents
1. [Requirements](#1-requirements)
2. [Installation](#2-installation)
3. [Check the installation](#3-check-the-installation)
4. [Run the automated tests](#4-run-the-automated-tests)
5. [Web interface (PHP + Laragon)](#5-web-interface-php--laragon)
6. [Troubleshooting](#6-troubleshooting)
7. [Project structure](#7-project-structure)
8. [Working as a team](#8-working-as-a-team)
9. [Rubric checklist](#9-rubric-checklist)

---

## 1. Requirements

| Software | Version | Notes |
|---|---|---|
| **MySQL Server** | **8.0.16 or newer** (tested on 8.0.46) | Needs CHECK constraints, which MySQL only enforces from 8.0.16 |
| **MySQL Workbench** | 8.0 | To open and run the scripts. The command line also works |
| **Git** | any | Only needed to download the project with `git clone` |

> ⚠️ **XAMPP is not supported.** XAMPP ships **MariaDB**, not MySQL, and the scripts use MySQL 8 features. Use the official MySQL Server, or Laragon with MySQL 8.0.

To check your version, run this in Workbench: `SELECT VERSION();`. The answer must start with `8.`.

---

## 2. Installation

### Step 1: Install MySQL (skip if you already have it)
1. Download **MySQL Installer for Windows** from https://dev.mysql.com/downloads/installer/.
2. Choose the **Developer Default** setup, or at least *MySQL Server* + *MySQL Workbench*.
3. When asked, set a **root password**, and remember it.
4. Finish the installer. MySQL then runs as a Windows service named **MySQL80**.

### Step 2: Get the project
**Option A, with Git:**
```powershell
git clone https://github.com/adamafiq1119/GoMakan.git
```

**Option B, without Git:** on the GitHub page, click **Code → Download ZIP**, then extract it.

### Step 3: Create the databases
1. Open **MySQL Workbench**.
2. Click **Local instance MySQL80** and enter your root password.
3. Go to **File → Open SQL Script…** and choose **`grab_full_script.sql`** from the project folder.
   Use this combined file, not the separate files in `sql\`.
4. Run the whole file: click the **⚡ lightning bolt** with nothing selected, or press **Ctrl + Shift + Enter**.
5. Wait a few seconds. The **Output** panel should show only green ticks.
6. In the **Schemas** panel on the left, click **↻ refresh**. You should see four databases:
   `grab_global`, `grab_hq`, `grab_site_a`, `grab_site_b`.

The script deletes and recreates only these four `grab_*` databases, so you can run it again at any time to reset the data. Your other databases are not touched.

**Command-line alternative** (run in PowerShell from the project folder; it asks for the root password):
```powershell
cmd /c '"C:\Program Files\MySQL\MySQL Server 8.0\bin\mysql.exe" -u root -p < grab_full_script.sql'
```

---

## 3. Check the installation

Open a new query tab (**File → New Query Tab**), paste the lines below and run them:

```sql
SELECT * FROM grab_global.replica_status;     -- 5 rows, all IN SYNC
SELECT COUNT(*) FROM grab_global.food_order;  -- 37 orders (17 at Site A + 20 at Site B)
SELECT * FROM grab_global.driver;             -- 16 drivers rebuilt from HQ + Site A + Site B
SELECT * FROM grab_global.fragment_catalog;   -- where every fragment is stored
```

Sample data loaded:

| | Site A (Johor) | Site B (Klang Valley) | HQ |
|---|---|---|---|
| Zones / merchants / menu items | 6 / 9 / 35 | 6 / 9 / 35 | |
| Drivers / vehicles | 8 / 8 | 8 / 8 | 16 driver profiles |
| Food orders / rides | 17 / 12 | 20 / 15 | |
| Customers / payments | | | 21 / 61 |

Every sample account uses the demo password `Password@123`, stored as a SHA-256 hash.

---

## 4. Run the automated tests

1. Make sure Step 3 of the installation has been run.
2. In Workbench, open **`tests\test_distributed.sql`** and run the whole file (**Ctrl + Shift + Enter**).
3. Two result tabs appear:
   - **test list**: one row per test with `expected`, `actual` and **PASS / FAIL**
   - **summary**: passed and failed per area. The last row should read **51 passed, 0 failed**.

| Area | Tests | What is checked |
|---|---|---|
| Fragmentation | 10 | each site holds only its own region; completeness and disjointness; wrong-site inserts are rejected; sensitive columns stay at HQ |
| Transparency | 14 | each `grab_global` view returns Site A + Site B rows; `fn_site_of_id()` finds the right site |
| Replication | 11 | INSERT, UPDATE and DELETE at HQ reach both sites; rollback and failure atomicity; damage is detected and repaired |
| Integrity | 9 | CHECK, UNIQUE and FOREIGN KEY business rules reject bad data |
| Consistency | 7 | totals add up; every delivered order or completed ride has a matching payment at HQ |

The tests leave the sample data unchanged: every change is rolled back or repaired. They can be rerun at any time. When a test fails, its `actual` column shows the real value or the MySQL error message.

A step-by-step **presentation demo** (fragmentation, transparency, replication, failure and recovery) is in section 8 of [`docs/01_distributed_design.md`](docs/01_distributed_design.md).

---

## 5. Web interface (PHP + Laragon)

The `web/` folder is a small PHP website on top of the same databases. Use it in the presentation to show the distributed design working in a real app.

| Page | What it shows |
|---|---|
| **Dashboard** | Figures from each site side by side, the latest jobs from both regions, replica health |
| **Order food** | Act as a customer, browse restaurants by region, order, cancel. The message says which site stored the order |
| **Book a ride** | Fare quote from the region's replicated fare rate, then booking. Rides are stored at the pickup site |
| **Driver jobs** | Act as a driver: the profile joins HQ and site fragments; go online, accept a job (row lock), move it to delivered or completed. Payment is then recorded at HQ |
| **Fragmentation** | Each table's Site A and Site B fragments, their predicates, the allocation catalogue, and buttons that try to insert a row at the wrong site (rolled back) |
| **Transparency** | Global queries that never name a site, and a "where is this record stored?" lookup |
| **Replication** | Change a promo at HQ and watch both copies follow; damage a replica, see it detected, then resync |
| **Procedures, views & triggers** | Lists every procedure, function, view and trigger in the `grab_*` databases and runs them with a form. Each member's work appears here automatically once loaded |

### Setup
1. Install **Laragon** (https://laragon.org/download/). The *Full* edition includes Apache, PHP 8 and MySQL 8.
2. Make sure the databases exist: run `grab_full_script.sql` as in [Step 3](#step-3-create-the-databases).
3. **Use only one MySQL.** The MySQL80 service and Laragon's own MySQL both use port 3306.
   - If you installed MySQL80 (section 2), keep it and **don't start MySQL in Laragon**: only Apache is needed.
   - Or use Laragon's MySQL: stop the MySQL80 service in `services.msc`, click **Start All** in Laragon, then load `grab_full_script.sql` into Laragon's MySQL. Its root password is empty by default.
4. Enter your MySQL password: in `web\`, copy **`config.local.sample.php`** to **`config.local.php`** and set `db_pass`.
   This file is in `.gitignore`, so your password is never pushed to GitHub. If root has no password, you can skip this step.
5. Put the site where Laragon can see it. Either copy the `web` folder to `C:\laragon\www\gomakan`, or link it so your edits show up straight away (run in PowerShell, changing the first path to your project folder):
   ```powershell
   New-Item -ItemType Junction -Path C:\laragon\www\gomakan -Target "C:\path\to\GoMakan\web"
   ```
6. In Laragon, click **Start All** (or just Apache), then **Menu → Apache → Reload**.
7. Open **http://gomakan.test**. If that address does not work, use **http://localhost/gomakan/**.

> If the site says it cannot reach the database, the page shows the reason. Usually the password in `config.local.php` is wrong, or MySQL is not running.

### Demo walk-through (about 3 minutes)
1. **Order food** → act as *Muhammad Haziq* → order from *Pizza Kampus Parit Raja* with promo `MAKANJIMAT`. The message shows the order stored at Site A and its payment at HQ.
2. **Driver jobs** → act as *Rahim bin Osman* (Johor) → accept the new order → click through to *Delivered*.
3. **Book a ride** → try Petaling Jaya → Parit Raja: refused, because a ride must stay in one region.
4. **Replication** → change a promo at HQ → both site copies update. Click **Damage Site B** → status shows OUT OF SYNC → **Resync Site B** → back IN SYNC.
5. **Fragmentation** → **Insert a KLV zone into Site A** → rejected by `ck_zone_fragment`.

To reset all the data after a demo, run `grab_full_script.sql` again.

---

## 6. Troubleshooting

| Problem | Fix |
|---|---|
| `Access denied for user 'root'` | Wrong password. Use the root password set when MySQL was installed |
| `Can't connect to MySQL server on 'localhost'` | The MySQL service is stopped. Open **Services** (`services.msc`), find **MySQL80** and click **Start** |
| `Error Code: 1418 … DETERMINISTIC, NO SQL, or READS SQL DATA` | Run `SET GLOBAL log_bin_trust_function_creators = 1;` once, then run the script again |
| `Error Code: 1175 … safe update mode` | The scripts already turn this off. If you run a single statement by hand, first run `SET SQL_SAFE_UPDATES = 0;` |
| `Error Code: 3819 Check constraint … is violated` while running your own SQL | A business rule blocked bad data. Read the constraint name (e.g. `ck_fo_discount`) to see which rule |
| Syntax errors near `CHECK` or `REGEXP` | You are on MySQL older than 8.0.16, or on MariaDB/XAMPP. Install MySQL 8.0 |
| Workbench stops partway through | Make sure you ran the whole file (Ctrl+Shift+Enter) and not just the selected line (Ctrl+Enter) |
| The new databases don't show up | Click **↻ refresh** in the Schemas panel |

---

## 7. Project structure

```
GoMakan/
├── grab_full_script.sql            ← run this one (generated, all sql/ files joined)
├── build_full_script.ps1           ← rebuilds grab_full_script.sql
├── sql/
│   ├── 01_schema_sites.sql         DDL for Site A, B, C (PK, FK, CHECK, DEFAULT)
│   ├── 02_replication.sql          replication triggers, replication log, sp_resync_replicas
│   ├── 03_global_transparency.sql  grab_global views, fragment_catalog, fn_site_of_id, replica_status
│   └── 04_sample_data.sql          sample data for both regions + HQ payments
├── tests/
│   └── test_distributed.sql        51 automated PASS/FAIL tests
├── web/                            PHP web interface (section 5)
│   ├── index.php … procedures.php  one file per page
│   ├── lib/                        database helpers, layout, business logic
│   ├── assets/style.css
│   └── config.local.sample.php     copy to config.local.php for your password
└── docs/
    └── 01_distributed_design.md    ERD, fragmentation + justification, allocation,
                                    replication, transparency, presentation demo
```

---

## 8. Working as a team

### Daily routine
```powershell
git pull
```
… make your changes, then rebuild, run and test (see below) …
```powershell
git add -A
```
```powershell
git commit -m "Member 2: stored procedures and triggers"
```
```powershell
git push
```

### Adding your work
1. Put your work in a **new numbered file** in `sql\`, so it runs in the right order:
   `05_member1_….sql`, `06_member2_….sql`, `07_member3_….sql`, then shared work such as `08_transactions.sql`, `09_serializability.sql`, `10_2pc.sql`, `11_security_optimization.sql`.
2. **Rebuild** the single script after changing anything in `sql\`:
   ```powershell
   powershell -ExecutionPolicy Bypass -File .\build_full_script.ps1
   ```
3. Run `grab_full_script.sql`. It must run from top to bottom with no errors. Then run `tests\test_distributed.sql`; all tests must still pass.
4. **Read through `grab_global`** (e.g. `grab_global.food_order`) in queries and reports. This demonstrates transparency.
5. **Write to the correct site.** Inside procedures, use `grab_global.fn_site_of_region()` / `fn_site_of_id()` to choose `grab_site_a` or `grab_site_b`.
6. **Prefix your objects** so the marker can see who did what: `sp_m1_place_order`, `trg_m2_…`, `rpt_m3_…`.
7. If you create a **new table**, add it to `grab_global.fragment_catalog` in `sql/03_global_transparency.sql`, or test #24 will fail.
8. If two people change `grab_full_script.sql` at the same time, don't merge it by hand: rebuild it with `build_full_script.ps1` and commit again.

---

## 9. Rubric checklist

Each member: 2 decision-making queries, 2 stored procedures, 2 triggers, 2 cursor-based report procedures.

- [x] ERD (3NF) + fragmentation design + justification → `docs/01_distributed_design.md`
- [x] DDL for sites A/B/C with constraints, checks, defaults, replication/placement scripts → files 01–03
- [x] Distributed data population following the fragmentation rules → file 04
- [x] Automated tests for fragmentation, transparency and replication → `tests/test_distributed.sql`
- [x] Web interface for the live demo, which runs each member's procedures and views → `web/` (section 5)
- [ ] Decision-making queries: 2 per member, multi-table + aggregates + views, strategic/tactical/operational
- [ ] Stored procedures: 2 per member, with parameters, validation and error handling (`SIGNAL`)
- [ ] Triggers: 2 per member, enforcing business rules
- [ ] Reports: 2 per member, procedures with parameters that **use a cursor**
- [ ] Distributed transaction control: shared/exclusive locks, deadlock + recovery, isolation levels
- [ ] Serializability testing: conflict/view serializability, schedules, screenshots
- [ ] 2PC simulation: coordinator + participants, commit/abort, failure + recovery, logs (MySQL `XA` transactions)
- [ ] Extra: indexes, functions, custom exceptions, roles/privileges, integration
