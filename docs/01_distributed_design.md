# Real-Time Driver Dispatch, Route Matching & Food Delivery System
**BIW 33103 Distributed Database — Group Project, Sem I 2026/2027**
Reference systems: Grab / Foodpanda · DBMS: MySQL 8.0

This document is the design material for **Chapter 2** of the report. It covers the ERD, the fragmentation design and its justification, allocation, replication and transparency. Each section maps to a rubric item.

---

## 1. Distributed architecture

The system serves two operating regions. Each region has its own site, and a third site runs HQ.

| Site | MySQL schema | Location / role | Stores |
|---|---|---|---|
| **A** | `grab_site_a` | Johor region (Parit Raja, Batu Pahat, Ayer Hitam, Kluang, Yong Peng, Sri Gading) | Johor fragments + replicas |
| **B** | `grab_site_b` | Klang Valley region (Bangsar, PJ, Subang Jaya, Cheras, Shah Alam, Bukit Bintang) | Klang Valley fragments + replicas |
| **C** | `grab_hq` | HQ / central data centre | Primary copies of replicated tables, full customer accounts, driver KYC data, all payments, replication log |
| global | `grab_global` | Global schema (no business data) | Views that rebuild each global table from its fragments + the fragment catalogue |

In the project the three sites are separate schemas on one MySQL server. That is enough to show fragmentation, allocation, replication and transparency. In production each site would be a separate MySQL server, and the replication triggers would be replaced by MySQL source–replica replication.

**Global keys without a central sequence.** Every key generated at a site starts with the site's digit: Site A uses `1…` (orders 1100001+, rides 1200001+, merchants 1001+) and Site B uses `2…` (orders 2100001+, …). So keys never collide across sites, and `grab_global.fn_site_of_id(id)` can tell which site owns a row from the key alone.

---

## 2. Entity Relationship Diagram (global conceptual schema, 3NF)

```mermaid
erDiagram
    REGION ||--o{ ZONE : contains
    REGION ||--o{ FARE_RATE : prices
    VEHICLE_TYPE ||--o{ FARE_RATE : prices
    REGION ||--o{ CUSTOMER : "home region"
    REGION ||--o{ DRIVER : "home region"
    CUSTOMER ||--o{ CUSTOMER_ADDRESS : has
    ZONE ||--o{ CUSTOMER_ADDRESS : "located in"
    ZONE ||--o{ MERCHANT : "located in"
    MERCHANT ||--o{ MENU_ITEM : sells
    ZONE ||--o{ DRIVER : "home / current zone"
    DRIVER ||--o{ VEHICLE : owns
    VEHICLE_TYPE ||--o{ VEHICLE : "is of"
    CUSTOMER ||--o{ FOOD_ORDER : places
    MERCHANT ||--o{ FOOD_ORDER : receives
    CUSTOMER_ADDRESS ||--o{ FOOD_ORDER : "delivered to"
    DRIVER |o--o{ FOOD_ORDER : delivers
    PROMO |o--o{ FOOD_ORDER : "applied to"
    FOOD_ORDER ||--|{ ORDER_ITEM : contains
    MENU_ITEM ||--o{ ORDER_ITEM : "ordered as"
    CUSTOMER ||--o{ RIDE_BOOKING : books
    DRIVER |o--o{ RIDE_BOOKING : drives
    VEHICLE_TYPE ||--o{ RIDE_BOOKING : requests
    ZONE ||--o{ RIDE_BOOKING : "pickup / dropoff"
    PROMO |o--o{ RIDE_BOOKING : "applied to"
    FOOD_ORDER |o--o{ DISPATCH_OFFER : "offered as"
    RIDE_BOOKING |o--o{ DISPATCH_OFFER : "offered as"
    DRIVER ||--o{ DISPATCH_OFFER : receives
    FOOD_ORDER |o--o| RATING : "rated by"
    RIDE_BOOKING |o--o| RATING : "rated by"
    CUSTOMER ||--o{ PAYMENT : pays

    REGION {
        char region_id PK
        varchar region_name
        varchar state_name
        char site_code
    }
    ZONE {
        smallint zone_id PK
        char region_id FK
        varchar zone_name
        char postcode
        decimal latitude
        decimal longitude
        decimal surge_multiplier
    }
    VEHICLE_TYPE {
        tinyint vehicle_type_id PK
        varchar type_name
        enum service_scope
        tinyint seat_capacity
    }
    FARE_RATE {
        int fare_id PK
        char region_id FK
        tinyint vehicle_type_id FK
        decimal base_fare
        decimal per_km
        decimal per_min
        decimal min_fare
        date effective_from
    }
    PROMO {
        varchar promo_code PK
        enum service_scope
        enum discount_type
        decimal discount_value
        decimal max_discount
        decimal min_spend
        date valid_from
        date valid_to
        tinyint usage_limit_per_customer
    }
    CUSTOMER {
        int customer_id PK
        varchar full_name
        varchar phone UK
        varchar email UK
        char password_hash
        char home_region_id FK
        decimal wallet_balance
        enum account_status
    }
    CUSTOMER_ADDRESS {
        int address_id PK
        int customer_id FK
        smallint zone_id FK
        enum label
        varchar address_line
    }
    DRIVER {
        int driver_id PK
        varchar full_name
        char ic_no UK
        varchar licence_no UK
        date licence_expiry
        varchar bank_account
        enum account_status
        smallint home_zone_id FK
        smallint current_zone_id FK
        enum availability
        decimal rating_avg
        int total_jobs
    }
    VEHICLE {
        int vehicle_id PK
        int driver_id FK
        tinyint vehicle_type_id FK
        varchar plate_no UK
        varchar make_model
    }
    MERCHANT {
        int merchant_id PK
        smallint zone_id FK
        varchar merchant_name
        varchar cuisine
        time open_time
        time close_time
        tinyint is_open
        decimal commission_rate
    }
    MENU_ITEM {
        int item_id PK
        int merchant_id FK
        varchar item_name
        decimal price
        tinyint is_available
    }
    FOOD_ORDER {
        int order_id PK
        int customer_id FK
        int merchant_id FK
        int address_id FK
        int driver_id FK
        varchar promo_code FK
        decimal subtotal
        decimal delivery_fee
        decimal discount_amount
        enum status
    }
    ORDER_ITEM {
        int order_id PK, FK
        int item_id PK, FK
        smallint quantity
        decimal unit_price
    }
    RIDE_BOOKING {
        int ride_id PK
        int customer_id FK
        int driver_id FK
        tinyint vehicle_type_id FK
        smallint pickup_zone_id FK
        smallint dropoff_zone_id FK
        decimal distance_km
        decimal surge_multiplier
        decimal fare_amount
        enum status
    }
    DISPATCH_OFFER {
        int dispatch_id PK
        int order_id FK
        int ride_id FK
        int driver_id FK
        decimal distance_to_pickup_km
        enum response
    }
    RATING {
        int rating_id PK
        int order_id FK
        int ride_id FK
        tinyint driver_score
        tinyint merchant_score
    }
    PAYMENT {
        int payment_id PK
        enum job_type
        int job_id
        int customer_id FK
        decimal amount
        enum method
        enum status
        varchar txn_ref UK
    }
```

**Normalisation notes (3NF)**
- Each non-key attribute depends only on its table's key. For example, the merchant's zone and region are reached through `zone_id → region_id` rather than stored again on the order.
- `ORDER_ITEM.unit_price` is the price **at the time of ordering**. It is a historical fact, not a copy of `MENU_ITEM.price`, which can change later.
- `total_amount` and `line_total` are MySQL generated columns calculated from other columns in the same row, so they can never disagree with those columns.
- `rating_avg` and `total_jobs` (driver, merchant) are summary values kept for fast dispatch decisions and recalculated from `RATING` and the job tables.
- `RATING` stores no customer or driver ID: both come from the rated order or ride. Storing them would create a transitive dependency.
- To find a full table list with every column, constraint and key, see `sql/01_schema_sites.sql`.

---

## 3. Fragmentation design

### 3.1 Primary horizontal fragmentation: ZONE
```
ZONE_JHR = σ region_id = 'JHR' (ZONE)   → Site A
ZONE_KLV = σ region_id = 'KLV' (ZONE)   → Site B
```
**Completeness:** every zone belongs to exactly one region. **Disjointness:** the predicates do not overlap. **Reconstruction:** `ZONE = ZONE_JHR ∪ ZONE_KLV`. The predicate is enforced at each site by `CHECK (region_id = 'JHR')` / `CHECK (region_id = 'KLV')`, so a row cannot be stored at the wrong site.

### 3.2 Derived horizontal fragmentation
Every region-specific table follows the zone fragment through its foreign key (a semijoin ⋉):

| Fragment | Definition | Owner |
|---|---|---|
| MERCHANT_JHR / _KLV | MERCHANT ⋉ ZONE_x | zone of the merchant |
| MENU_ITEM_x | MENU_ITEM ⋉ MERCHANT_x | merchant |
| CUSTOMER_ADDRESS_x | CUSTOMER_ADDRESS ⋉ ZONE_x | zone of the address |
| FOOD_ORDER_x | FOOD_ORDER ⋉ MERCHANT_x | merchant that prepares the order |
| ORDER_ITEM_x | ORDER_ITEM ⋉ FOOD_ORDER_x | order |
| RIDE_BOOKING_x | RIDE_BOOKING ⋉ ZONE_x (pickup zone) | pickup zone |
| DISPATCH_OFFER_x | DISPATCH_OFFER ⋉ (FOOD_ORDER_x ∪ RIDE_BOOKING_x) | job |
| RATING_x | RATING ⋉ (FOOD_ORDER_x ∪ RIDE_BOOKING_x) | job |
| VEHICLE_x | VEHICLE ⋉ DRIVER_OPS_x | driver |

Because each child fragment sits at the same site as its parent fragment, every foreign key is a **local** key. Placing an order, matching a driver and rating a job never need a cross-site join.

### 3.3 Vertical fragmentation: CUSTOMER
```
CUSTOMER_CONTACT = π customer_id, full_name, phone, account_status (CUSTOMER)   → replicated to A and B
CUSTOMER (full)  = all columns                                                  → Site C only
```
Riders and merchants only need a customer's name and phone number. Email, password hash, date of birth and wallet balance are personal or financial data, so they stay at HQ. The primary key is included in the fragment, so `CUSTOMER` can be rebuilt by joining on `customer_id`.

### 3.4 Hybrid (mixed) fragmentation: DRIVER
```
DRIVER_PROFILE = π driver_id, name, ic_no, phone, email, licence, bank, account_status (DRIVER)   → Site C
DRIVER_OPS     = π driver_id, home_zone_id, current_zone_id, availability, location,
                   rating_avg, total_jobs, acceptance_rate (DRIVER)
DRIVER_OPS_JHR = DRIVER_OPS ⋉ ZONE_JHR (home zone)   → Site A
DRIVER_OPS_KLV = DRIVER_OPS ⋉ ZONE_KLV (home zone)   → Site B
Reconstruction: DRIVER = DRIVER_PROFILE ⋈ (DRIVER_OPS_JHR ∪ DRIVER_OPS_KLV)
```

### 3.5 Justification
1. **Locality of access.** Almost every transaction is local to one region: a Parit Raja customer orders from a Parit Raja merchant and is served by a Johor rider. Splitting by region keeps the busiest tables (`food_order`, `ride_booking`, `dispatch_offer`, `driver_ops`) at the site where they are used.
2. **Real-time dispatch.** Matching the nearest available driver reads and updates `driver_ops` many times a minute. Keeping a region's drivers at that region's site avoids a network round trip on the most time-critical step.
3. **Availability.** If Site B goes down, Johor keeps taking orders, because Site A has its own fragments and its own replicas of the reference tables.
4. **Security and privacy (vertical split).** Driver IC numbers and bank accounts, plus customer emails, password hashes and wallet balances, never leave HQ. Each regional site gets only the operational columns it needs.
5. **Centralised payments.** Payments must be reconciled across regions and audited in one place, so `PAYMENT` stays at HQ. This also makes "update the order at a site and record the payment at HQ" a natural **distributed transaction** for the 2PC simulation.

---

## 4. Allocation & replication

| Table | Site A | Site B | Site C (HQ) | Method |
|---|:-:|:-:|:-:|---|
| region, vehicle_type, fare_rate, promo | replica | replica | **primary** | Full replication |
| customer_contact (vertical fragment of customer) | replica | replica | **primary** (in `customer`) | Partial replication |
| customer (all columns) | | | ✔ | Centralised |
| driver_profile | | | ✔ | Vertical fragment |
| zone, customer_address, merchant, menu_item, driver_ops, vehicle, food_order, order_item, ride_booking, dispatch_offer, rating | JHR fragment | KLV fragment | | Horizontal / derived / hybrid |
| payment, replication_log | | | ✔ | Centralised |

**Why these tables are replicated.** They are small, read on almost every order or ride (fare calculation, promo validation, customer lookup) and rarely changed. A local copy at each site saves a remote read on every transaction, and the cost of updating three copies is low.

**How replication works** (`sql/02_replication.sql`). It is **synchronous primary-copy replication**: all changes are made at HQ. `AFTER INSERT/UPDATE/DELETE` triggers apply the same change to the Site A and Site B replicas **in the same transaction**, so either all three copies change or none do. Each propagated change is written to `grab_hq.replication_log`. The customer trigger only replicates when a replicated column changes: a wallet top-up stays at HQ.

**Recovery.** `CALL grab_hq.sp_resync_replicas('A'|'B')` rebuilds a site's replicas from HQ. `SELECT * FROM grab_global.replica_status` compares the row count and checksum of every copy and reports `IN SYNC` / `OUT OF SYNC`.

---

## 5. Transparency (`sql/03_global_transparency.sql`)

| Level | How it is achieved | Demo query |
|---|---|---|
| **Fragmentation transparency** | `grab_global.food_order` etc. are `UNION ALL` views over the fragments; `grab_global.driver` re-joins the hybrid fragments | `SELECT * FROM grab_global.driver;` |
| **Location transparency** | the user never names a site; `fn_site_of_id()` and `fragment_catalog` record where data lives | `SELECT order_id, grab_global.fn_site_of_id(order_id) FROM grab_global.food_order;` |
| **Replication transparency** | replicated tables are read through one view; the user never picks a copy | `SELECT * FROM grab_global.promo;` |

`grab_global.fragment_catalog` is the distribution data dictionary. It lists every fragment, its site, type and predicate, which is useful as a table in the report.

Views built with `UNION ALL` are read-only in MySQL. Inserts and updates go through stored procedures that choose the correct site, for example by looking up `fn_site_of_region(region_id)`. These procedures belong in the team members' stored-procedure work.

---

## 6. Integrity constraints & business rules in the DDL

| Rule | Where |
|---|---|
| A row can only be stored in its own region's site | `ck_zone_fragment` + local FKs |
| Malaysian phone format, 12-digit IC, 5-digit postcode, plate format | `REGEXP` CHECKs |
| Prices > 0, quantity 1–50, delivery distance ≤ 30 km, surge 1.00–3.00 | CHECKs |
| Discount can never exceed the bill | `ck_fo_discount`, `ck_rb_discount` |
| An order beyond PLACED must have a driver; a delivered order must have a delivery time | `ck_fo_driver_status`, `ck_fo_delivered` |
| A cancellation must have a reason | `ck_fo_cancel_reason`, `ck_rb_cancel_reason` |
| Timestamps happen in order (order → pickup → delivery) | `ck_fo_time_*`, `ck_rb_time_*` |
| A dispatch offer or rating belongs to exactly one job (food XOR ride) | `ck_do_one_job`, `ck_rating_one_job` |
| Only food ratings may include a merchant score | `ck_rating_merch_food` |
| Wallet balance is never negative; a successful payment has a paid time | `ck_customer_wallet`, `ck_payment_paid` |
| Defaults: order status PLACED, driver OFFLINE, rating 5.00, commission 30 %, join date today | `DEFAULT` clauses |

---

## 7. Sample data summary (`sql/04_sample_data.sql`)

| | Site A (Johor) | Site B (Klang Valley) | HQ |
|---|---|---|---|
| Zones | 6 | 6 | |
| Merchants / menu items | 9 / 35 | 9 / 35 | |
| Drivers (ops) / vehicles | 8 / 8 | 8 / 8 | 16 driver profiles |
| Customer addresses | 12 | 12 | 21 customers |
| Food orders / order lines | 17 / 39 | 20 / 45 | |
| Rides | 12 | 15 | |
| Dispatch offers / ratings | 33 / 19 | 39 / 23 | |
| Payments | | | 61 |

The data includes deliberate edge cases for triggers and reports:
- a **suspended customer** (21)
- a **pending driver** (7) and a **suspended driver with an expired licence** (8)
- a **driver whose licence expires on 5 Jan 2027** (16)
- a **closed merchant** (1009) and **unavailable menu items** (10031, 20027)
- an **expired promo** (MERDEKA69)
- a **UTHM student who also orders and rides in Klang Valley** (customer 1). Their promo usage is spread across both sites.
- cancelled, refunded and failed payments
- jobs still in progress: PLACED, PREPARING, PICKED_UP, ACCEPTED, IN_PROGRESS, REQUESTED
- a **premium ride waiting for a driver** (2200015)

---

## 8. Presentation demo script (fragmentation, transparency, replication)

```sql
-- 1. Fragmentation: same table, different rows at each site
SELECT 'Site A' AS site, COUNT(*) FROM grab_site_a.food_order
UNION ALL SELECT 'Site B', COUNT(*) FROM grab_site_b.food_order;

-- 2. Fragment predicate protects allocation (this fails)
INSERT INTO grab_site_a.zone (region_id, zone_name, postcode, latitude, longitude)
VALUES ('KLV', 'Ampang', '68000', 3.15, 101.76);

-- 3. Transparency: one query over both regions, no site named
SELECT r.region_name, COUNT(*) AS delivered_orders, SUM(o.total_amount) AS revenue
FROM grab_global.food_order o
JOIN grab_global.merchant m USING (merchant_id)
JOIN grab_global.zone z     USING (zone_id)
JOIN grab_global.region r   USING (region_id)
WHERE o.status = 'DELIVERED'
GROUP BY r.region_name;

SELECT * FROM grab_global.driver;            -- hybrid fragments rebuilt
SELECT * FROM grab_global.fragment_catalog;  -- where everything lives

-- 4. Replication: change once at HQ, appears at both sites
UPDATE grab_hq.promo SET discount_value = 6.00 WHERE promo_code = 'MAKANJIMAT';
SELECT 'A', discount_value FROM grab_site_a.promo WHERE promo_code = 'MAKANJIMAT'
UNION ALL SELECT 'B', discount_value FROM grab_site_b.promo WHERE promo_code = 'MAKANJIMAT';
SELECT * FROM grab_hq.replication_log ORDER BY log_id DESC LIMIT 5;

-- 5. Replica failure and recovery
DELETE FROM grab_site_b.promo WHERE promo_code = 'MERDEKA69';   -- simulate damage
SELECT * FROM grab_global.replica_status;                        -- OUT OF SYNC
CALL grab_hq.sp_resync_replicas('B');
SELECT * FROM grab_global.replica_status;                        -- IN SYNC
```
