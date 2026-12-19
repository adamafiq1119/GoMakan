-- =====================================================================
-- GENERATED FILE - do not edit by hand.
-- Built from sql\*.sql by build_full_script.ps1 on 2026-12-19 12:28
-- =====================================================================

-- >>>>>>>>>>>>>>>>>>>> 01_schema_sites.sql <<<<<<<<<<<<<<<<<<<<
-- =====================================================================
-- BIW 33103 Distributed Database - Group Project (Sem I 2026/2027)
-- Real-Time Driver Dispatch, Route Matching & Food Delivery System
-- (reference systems: Grab / Foodpanda)              DBMS: MySQL 8.0
--
-- FILE 01 : Distributed site schemas (DDL)
-- ---------------------------------------------------------------------
-- The three sites are simulated as three schemas on one MySQL server:
--
--   grab_hq      Site C  HQ / central data centre (Kuala Lumpur)
--                        master copies of replicated tables, full customer
--                        accounts, driver KYC data, all payments
--   grab_site_a  Site A  Johor region (Parit Raja, Batu Pahat, Kluang ...)
--   grab_site_b  Site B  Klang Valley region (KL, PJ, Subang, Shah Alam ...)
--
--   grab_global  global schema (no stored data) - views that hide where
--                each fragment lives (see file 03)
--
-- Global ID ranges: every site-generated key starts with the site digit
-- (Site A = 1..., Site B = 2...), so keys are unique across the whole
-- distributed database without any central sequence.
-- =====================================================================

-- MySQL Workbench turns on "Safe Updates" by default, which blocks the
-- UPDATE ... JOIN statements used to calculate amounts in file 04.
SET SQL_SAFE_UPDATES = 0;

DROP DATABASE IF EXISTS grab_global;
DROP DATABASE IF EXISTS grab_site_a;
DROP DATABASE IF EXISTS grab_site_b;
DROP DATABASE IF EXISTS grab_hq;

CREATE DATABASE grab_hq     CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
CREATE DATABASE grab_site_a CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
CREATE DATABASE grab_site_b CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
CREATE DATABASE grab_global CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;


-- =====================================================================
-- SITE C : grab_hq  (HQ / central)
-- =====================================================================
USE grab_hq;

-- ---------- Master copies of fully replicated tables -----------------

CREATE TABLE region (
    region_id    CHAR(3)      NOT NULL,
    region_name  VARCHAR(50)  NOT NULL,
    state_name   VARCHAR(60)  NOT NULL,
    site_code    CHAR(1)      NOT NULL,          -- site that stores this region's fragments
    is_active    TINYINT(1)   NOT NULL DEFAULT 1,
    CONSTRAINT pk_region        PRIMARY KEY (region_id),
    CONSTRAINT uq_region_name   UNIQUE (region_name),
    CONSTRAINT ck_region_site   CHECK (site_code IN ('A','B')),
    CONSTRAINT ck_region_active CHECK (is_active IN (0,1))
) ENGINE=InnoDB;

CREATE TABLE vehicle_type (
    vehicle_type_id TINYINT UNSIGNED NOT NULL,
    type_name       VARCHAR(30)      NOT NULL,
    service_scope   ENUM('FOOD','RIDE','BOTH') NOT NULL DEFAULT 'BOTH',
    seat_capacity   TINYINT UNSIGNED NOT NULL,
    CONSTRAINT pk_vehicle_type    PRIMARY KEY (vehicle_type_id),
    CONSTRAINT uq_vehicle_type    UNIQUE (type_name),
    CONSTRAINT ck_vt_capacity     CHECK (seat_capacity BETWEEN 1 AND 10)
) ENGINE=InnoDB;

CREATE TABLE fare_rate (
    fare_id          INT UNSIGNED     NOT NULL AUTO_INCREMENT,
    region_id        CHAR(3)          NOT NULL,
    vehicle_type_id  TINYINT UNSIGNED NOT NULL,
    base_fare        DECIMAL(6,2)     NOT NULL,
    per_km           DECIMAL(5,2)     NOT NULL,
    per_min          DECIMAL(5,2)     NOT NULL DEFAULT 0.00,
    min_fare         DECIMAL(6,2)     NOT NULL,
    effective_from   DATE             NOT NULL,
    CONSTRAINT pk_fare_rate        PRIMARY KEY (fare_id),
    CONSTRAINT uq_fare_rate        UNIQUE (region_id, vehicle_type_id, effective_from),
    CONSTRAINT fk_fare_region      FOREIGN KEY (region_id)       REFERENCES region (region_id),
    CONSTRAINT fk_fare_vtype       FOREIGN KEY (vehicle_type_id) REFERENCES vehicle_type (vehicle_type_id),
    CONSTRAINT ck_fare_positive    CHECK (base_fare >= 0 AND per_km > 0 AND per_min >= 0),
    CONSTRAINT ck_fare_min         CHECK (min_fare >= base_fare)
) ENGINE=InnoDB;

CREATE TABLE promo (
    promo_code               VARCHAR(20)   NOT NULL,
    description              VARCHAR(150)  NOT NULL,
    service_scope            ENUM('FOOD','RIDE','ALL') NOT NULL DEFAULT 'ALL',
    discount_type            ENUM('PERCENT','FIXED')   NOT NULL,
    discount_value           DECIMAL(6,2)  NOT NULL,
    max_discount             DECIMAL(6,2)  NULL,           -- cap for PERCENT promos
    min_spend                DECIMAL(7,2)  NOT NULL DEFAULT 0.00,
    valid_from               DATE          NOT NULL,
    valid_to                 DATE          NOT NULL,
    usage_limit_per_customer TINYINT UNSIGNED NOT NULL DEFAULT 1,
    is_active                TINYINT(1)    NOT NULL DEFAULT 1,
    CONSTRAINT pk_promo          PRIMARY KEY (promo_code),
    CONSTRAINT ck_promo_value    CHECK (discount_value > 0),
    CONSTRAINT ck_promo_percent  CHECK (discount_type <> 'PERCENT' OR discount_value <= 100),
    CONSTRAINT ck_promo_dates    CHECK (valid_to >= valid_from),
    CONSTRAINT ck_promo_limit    CHECK (usage_limit_per_customer >= 1),
    CONSTRAINT ck_promo_minspend CHECK (min_spend >= 0)
) ENGINE=InnoDB;

-- ---------- Customer: full account (the sites only get a vertical
--            fragment CUSTOMER_CONTACT = id, name, phone, status) -------
CREATE TABLE customer (
    customer_id     INT UNSIGNED  NOT NULL AUTO_INCREMENT,
    full_name       VARCHAR(100)  NOT NULL,
    phone           VARCHAR(15)   NOT NULL,
    email           VARCHAR(100)  NOT NULL,
    password_hash   CHAR(64)      NOT NULL,          -- SHA-256 hex
    date_of_birth   DATE          NULL,
    home_region_id  CHAR(3)       NOT NULL,
    wallet_balance  DECIMAL(10,2) NOT NULL DEFAULT 0.00,
    account_status  ENUM('ACTIVE','SUSPENDED','DELETED') NOT NULL DEFAULT 'ACTIVE',
    created_at      DATETIME      NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT pk_customer        PRIMARY KEY (customer_id),
    CONSTRAINT uq_customer_phone  UNIQUE (phone),
    CONSTRAINT uq_customer_email  UNIQUE (email),
    CONSTRAINT fk_customer_region FOREIGN KEY (home_region_id) REFERENCES region (region_id),
    CONSTRAINT ck_customer_wallet CHECK (wallet_balance >= 0),
    CONSTRAINT ck_customer_phone  CHECK (phone REGEXP '^01[0-9]{8,9}$'),
    CONSTRAINT ck_customer_email  CHECK (email LIKE '%_@_%._%')
) ENGINE=InnoDB;

-- ---------- Driver: vertical fragment 1 (sensitive KYC / bank data).
--            Operational columns live in DRIVER_OPS at Site A / B. ------
CREATE TABLE driver_profile (
    driver_id       INT UNSIGNED NOT NULL AUTO_INCREMENT,
    full_name       VARCHAR(100) NOT NULL,
    ic_no           CHAR(12)     NOT NULL,
    phone           VARCHAR(15)  NOT NULL,
    email           VARCHAR(100) NOT NULL,
    licence_no      VARCHAR(20)  NOT NULL,
    licence_expiry  DATE         NOT NULL,
    bank_name       VARCHAR(40)  NOT NULL,
    bank_account    VARCHAR(20)  NOT NULL,
    home_region_id  CHAR(3)      NOT NULL,
    account_status  ENUM('PENDING','ACTIVE','SUSPENDED') NOT NULL DEFAULT 'PENDING',
    join_date       DATE         NOT NULL DEFAULT (CURRENT_DATE),
    CONSTRAINT pk_driver_profile   PRIMARY KEY (driver_id),
    CONSTRAINT uq_driver_ic        UNIQUE (ic_no),
    CONSTRAINT uq_driver_phone     UNIQUE (phone),
    CONSTRAINT uq_driver_licence   UNIQUE (licence_no),
    CONSTRAINT fk_driver_region    FOREIGN KEY (home_region_id) REFERENCES region (region_id),
    CONSTRAINT ck_driver_ic        CHECK (ic_no REGEXP '^[0-9]{12}$'),
    CONSTRAINT ck_driver_phone     CHECK (phone REGEXP '^01[0-9]{8,9}$'),
    CONSTRAINT ck_driver_bankacc   CHECK (bank_account REGEXP '^[0-9]{8,16}$')
) ENGINE=InnoDB;

-- ---------- Payment: centralised at HQ for all regions ----------------
-- job_id points to food_order.order_id or ride_booking.ride_id at the
-- site whose digit starts the id (1... = Site A, 2... = Site B). This is
-- a global (cross-site) reference, so it is checked by procedures and
-- triggers instead of a local FOREIGN KEY.
CREATE TABLE payment (
    payment_id   INT UNSIGNED  NOT NULL AUTO_INCREMENT,
    job_type     ENUM('FOOD','RIDE') NOT NULL,
    job_id       INT UNSIGNED  NOT NULL,
    customer_id  INT UNSIGNED  NOT NULL,
    amount       DECIMAL(10,2) NOT NULL,
    method       ENUM('CASH','CARD','EWALLET') NOT NULL,
    status       ENUM('PENDING','SUCCESS','FAILED','REFUNDED') NOT NULL DEFAULT 'PENDING',
    txn_ref      VARCHAR(30)   NOT NULL,
    created_at   DATETIME      NOT NULL DEFAULT CURRENT_TIMESTAMP,
    paid_at      DATETIME      NULL,
    CONSTRAINT pk_payment          PRIMARY KEY (payment_id),
    CONSTRAINT uq_payment_txn      UNIQUE (txn_ref),
    CONSTRAINT fk_payment_customer FOREIGN KEY (customer_id) REFERENCES customer (customer_id),
    CONSTRAINT ck_payment_amount   CHECK (amount > 0),
    CONSTRAINT ck_payment_paid     CHECK (status NOT IN ('SUCCESS','REFUNDED') OR paid_at IS NOT NULL),
    INDEX idx_payment_job (job_type, job_id)
) ENGINE=InnoDB;

-- ---------- Replication log (written by the replication triggers) -----
CREATE TABLE replication_log (
    log_id       BIGINT UNSIGNED NOT NULL AUTO_INCREMENT,
    table_name   VARCHAR(40)  NOT NULL,
    operation    ENUM('INSERT','UPDATE','DELETE','RESYNC') NOT NULL,
    row_key      VARCHAR(40)  NOT NULL,
    target_sites VARCHAR(10)  NOT NULL DEFAULT 'A,B',
    logged_at    DATETIME(3)  NOT NULL DEFAULT CURRENT_TIMESTAMP(3),
    CONSTRAINT pk_replication_log PRIMARY KEY (log_id)
) ENGINE=InnoDB;


-- =====================================================================
-- SITE A : grab_site_a  (Johor region, region_id = 'JHR')
-- =====================================================================
USE grab_site_a;

-- ---------- Replicas (full replication, read-only copies from HQ) -----

CREATE TABLE region (
    region_id    CHAR(3)      NOT NULL,
    region_name  VARCHAR(50)  NOT NULL,
    state_name   VARCHAR(60)  NOT NULL,
    site_code    CHAR(1)      NOT NULL,
    is_active    TINYINT(1)   NOT NULL DEFAULT 1,
    CONSTRAINT pk_region      PRIMARY KEY (region_id),
    CONSTRAINT uq_region_name UNIQUE (region_name)
) ENGINE=InnoDB;

CREATE TABLE vehicle_type (
    vehicle_type_id TINYINT UNSIGNED NOT NULL,
    type_name       VARCHAR(30)      NOT NULL,
    service_scope   ENUM('FOOD','RIDE','BOTH') NOT NULL DEFAULT 'BOTH',
    seat_capacity   TINYINT UNSIGNED NOT NULL,
    CONSTRAINT pk_vehicle_type PRIMARY KEY (vehicle_type_id),
    CONSTRAINT uq_vehicle_type UNIQUE (type_name)
) ENGINE=InnoDB;

CREATE TABLE fare_rate (
    fare_id          INT UNSIGNED     NOT NULL,     -- value copied from HQ
    region_id        CHAR(3)          NOT NULL,
    vehicle_type_id  TINYINT UNSIGNED NOT NULL,
    base_fare        DECIMAL(6,2)     NOT NULL,
    per_km           DECIMAL(5,2)     NOT NULL,
    per_min          DECIMAL(5,2)     NOT NULL DEFAULT 0.00,
    min_fare         DECIMAL(6,2)     NOT NULL,
    effective_from   DATE             NOT NULL,
    CONSTRAINT pk_fare_rate   PRIMARY KEY (fare_id),
    CONSTRAINT uq_fare_rate   UNIQUE (region_id, vehicle_type_id, effective_from),
    CONSTRAINT fk_fare_region FOREIGN KEY (region_id)       REFERENCES region (region_id),
    CONSTRAINT fk_fare_vtype  FOREIGN KEY (vehicle_type_id) REFERENCES vehicle_type (vehicle_type_id)
) ENGINE=InnoDB;

CREATE TABLE promo (
    promo_code               VARCHAR(20)   NOT NULL,
    description              VARCHAR(150)  NOT NULL,
    service_scope            ENUM('FOOD','RIDE','ALL') NOT NULL DEFAULT 'ALL',
    discount_type            ENUM('PERCENT','FIXED')   NOT NULL,
    discount_value           DECIMAL(6,2)  NOT NULL,
    max_discount             DECIMAL(6,2)  NULL,
    min_spend                DECIMAL(7,2)  NOT NULL DEFAULT 0.00,
    valid_from               DATE          NOT NULL,
    valid_to                 DATE          NOT NULL,
    usage_limit_per_customer TINYINT UNSIGNED NOT NULL DEFAULT 1,
    is_active                TINYINT(1)    NOT NULL DEFAULT 1,
    CONSTRAINT pk_promo PRIMARY KEY (promo_code)
) ENGINE=InnoDB;

-- Vertical fragment of HQ.customer (no email / password / wallet),
-- replicated to every site so orders can reference customers locally.
CREATE TABLE customer_contact (
    customer_id     INT UNSIGNED NOT NULL,
    full_name       VARCHAR(100) NOT NULL,
    phone           VARCHAR(15)  NOT NULL,
    account_status  ENUM('ACTIVE','SUSPENDED','DELETED') NOT NULL DEFAULT 'ACTIVE',
    CONSTRAINT pk_customer_contact PRIMARY KEY (customer_id),
    CONSTRAINT uq_cc_phone         UNIQUE (phone)
) ENGINE=InnoDB;

-- ---------- Horizontal fragments (region_id = 'JHR') -----------------

-- Primary horizontal fragment: ZONE where region_id = 'JHR'
CREATE TABLE zone (
    zone_id          SMALLINT UNSIGNED NOT NULL AUTO_INCREMENT,
    region_id        CHAR(3)       NOT NULL,
    zone_name        VARCHAR(50)   NOT NULL,
    postcode         CHAR(5)       NOT NULL,
    latitude         DECIMAL(9,6)  NOT NULL,
    longitude        DECIMAL(9,6)  NOT NULL,
    surge_multiplier DECIMAL(3,2)  NOT NULL DEFAULT 1.00,
    CONSTRAINT pk_zone          PRIMARY KEY (zone_id),
    CONSTRAINT uq_zone_name     UNIQUE (zone_name),
    CONSTRAINT fk_zone_region   FOREIGN KEY (region_id) REFERENCES region (region_id),
    CONSTRAINT ck_zone_fragment CHECK (region_id = 'JHR'),        -- fragment predicate
    CONSTRAINT ck_zone_surge    CHECK (surge_multiplier BETWEEN 1.00 AND 3.00),
    CONSTRAINT ck_zone_postcode CHECK (postcode REGEXP '^[0-9]{5}$'),
    CONSTRAINT ck_zone_latlng   CHECK (latitude BETWEEN -90 AND 90 AND longitude BETWEEN -180 AND 180)
) ENGINE=InnoDB AUTO_INCREMENT=101;

-- Derived horizontal fragment of CUSTOMER_ADDRESS (by zone)
CREATE TABLE customer_address (
    address_id    INT UNSIGNED  NOT NULL AUTO_INCREMENT,
    customer_id   INT UNSIGNED  NOT NULL,
    zone_id       SMALLINT UNSIGNED NOT NULL,
    label         ENUM('HOME','WORK','OTHER') NOT NULL DEFAULT 'HOME',
    address_line  VARCHAR(200)  NOT NULL,
    latitude      DECIMAL(9,6)  NOT NULL,
    longitude     DECIMAL(9,6)  NOT NULL,
    is_default    TINYINT(1)    NOT NULL DEFAULT 0,
    CONSTRAINT pk_customer_address PRIMARY KEY (address_id),
    CONSTRAINT fk_addr_customer    FOREIGN KEY (customer_id) REFERENCES customer_contact (customer_id),
    CONSTRAINT fk_addr_zone        FOREIGN KEY (zone_id)     REFERENCES zone (zone_id),
    CONSTRAINT ck_addr_default     CHECK (is_default IN (0,1))
) ENGINE=InnoDB AUTO_INCREMENT=10001;

-- Derived horizontal fragment of MERCHANT (by zone)
CREATE TABLE merchant (
    merchant_id      INT UNSIGNED  NOT NULL AUTO_INCREMENT,
    zone_id          SMALLINT UNSIGNED NOT NULL,
    merchant_name    VARCHAR(100)  NOT NULL,
    cuisine          VARCHAR(40)   NOT NULL,
    phone            VARCHAR(15)   NOT NULL,
    address_line     VARCHAR(200)  NOT NULL,
    latitude         DECIMAL(9,6)  NOT NULL,
    longitude        DECIMAL(9,6)  NOT NULL,
    open_time        TIME          NOT NULL,
    close_time       TIME          NOT NULL,
    is_open          TINYINT(1)    NOT NULL DEFAULT 1,     -- merchant's online toggle
    commission_rate  DECIMAL(4,2)  NOT NULL DEFAULT 0.30,
    rating_avg       DECIMAL(3,2)  NULL,                   -- maintained from RATING
    joined_date      DATE          NOT NULL DEFAULT (CURRENT_DATE),
    CONSTRAINT pk_merchant            PRIMARY KEY (merchant_id),
    CONSTRAINT uq_merchant_name_zone  UNIQUE (merchant_name, zone_id),
    CONSTRAINT fk_merchant_zone       FOREIGN KEY (zone_id) REFERENCES zone (zone_id),
    CONSTRAINT ck_merchant_hours      CHECK (open_time <> close_time),
    CONSTRAINT ck_merchant_commission CHECK (commission_rate BETWEEN 0.00 AND 0.50),
    CONSTRAINT ck_merchant_rating     CHECK (rating_avg IS NULL OR rating_avg BETWEEN 1.00 AND 5.00)
) ENGINE=InnoDB AUTO_INCREMENT=1001;

-- Derived horizontal fragment of MENU_ITEM (by merchant)
CREATE TABLE menu_item (
    item_id       INT UNSIGNED NOT NULL AUTO_INCREMENT,
    merchant_id   INT UNSIGNED NOT NULL,
    item_name     VARCHAR(100) NOT NULL,
    category      VARCHAR(40)  NOT NULL,
    price         DECIMAL(7,2) NOT NULL,
    is_available  TINYINT(1)   NOT NULL DEFAULT 1,
    CONSTRAINT pk_menu_item      PRIMARY KEY (item_id),
    CONSTRAINT uq_menu_item_name UNIQUE (merchant_id, item_name),
    CONSTRAINT fk_menu_merchant  FOREIGN KEY (merchant_id) REFERENCES merchant (merchant_id),
    CONSTRAINT ck_menu_price     CHECK (price > 0 AND price <= 1000)
) ENGINE=InnoDB AUTO_INCREMENT=10001;

-- Hybrid fragment of DRIVER: vertical fragment 2 (operational columns),
-- then horizontally fragmented by home zone's region.
-- driver_id is the same key as grab_hq.driver_profile.driver_id.
CREATE TABLE driver_ops (
    driver_id        INT UNSIGNED  NOT NULL,
    home_zone_id     SMALLINT UNSIGNED NOT NULL,
    current_zone_id  SMALLINT UNSIGNED NULL,
    availability     ENUM('OFFLINE','AVAILABLE','ON_JOB') NOT NULL DEFAULT 'OFFLINE',
    current_lat      DECIMAL(9,6)  NULL,
    current_lng      DECIMAL(9,6)  NULL,
    last_ping        DATETIME      NULL,
    rating_avg       DECIMAL(3,2)  NOT NULL DEFAULT 5.00,
    total_jobs       INT UNSIGNED  NOT NULL DEFAULT 0,
    acceptance_rate  DECIMAL(5,2)  NOT NULL DEFAULT 100.00,
    CONSTRAINT pk_driver_ops        PRIMARY KEY (driver_id),
    CONSTRAINT fk_dops_home_zone    FOREIGN KEY (home_zone_id)    REFERENCES zone (zone_id),
    CONSTRAINT fk_dops_current_zone FOREIGN KEY (current_zone_id) REFERENCES zone (zone_id),
    CONSTRAINT ck_dops_rating       CHECK (rating_avg BETWEEN 1.00 AND 5.00),
    CONSTRAINT ck_dops_acceptance   CHECK (acceptance_rate BETWEEN 0 AND 100),
    CONSTRAINT ck_dops_online_loc   CHECK (availability = 'OFFLINE' OR current_zone_id IS NOT NULL)
) ENGINE=InnoDB;

-- Derived horizontal fragment of VEHICLE (by driver)
CREATE TABLE vehicle (
    vehicle_id        INT UNSIGNED     NOT NULL AUTO_INCREMENT,
    driver_id         INT UNSIGNED     NOT NULL,
    vehicle_type_id   TINYINT UNSIGNED NOT NULL,
    plate_no          VARCHAR(10)      NOT NULL,
    make_model        VARCHAR(50)      NOT NULL,
    colour            VARCHAR(20)      NOT NULL,
    manufacture_year  SMALLINT UNSIGNED NOT NULL,
    is_active         TINYINT(1)       NOT NULL DEFAULT 1,
    CONSTRAINT pk_vehicle        PRIMARY KEY (vehicle_id),
    CONSTRAINT uq_vehicle_plate  UNIQUE (plate_no),
    CONSTRAINT fk_vehicle_driver FOREIGN KEY (driver_id)       REFERENCES driver_ops (driver_id),
    CONSTRAINT fk_vehicle_type   FOREIGN KEY (vehicle_type_id) REFERENCES vehicle_type (vehicle_type_id),
    CONSTRAINT ck_vehicle_year   CHECK (manufacture_year BETWEEN 2010 AND 2030),
    CONSTRAINT ck_vehicle_plate  CHECK (plate_no REGEXP '^[A-Z]{1,3} ?[0-9]{1,4}[A-Z]?$')
) ENGINE=InnoDB AUTO_INCREMENT=1001;

-- Derived horizontal fragment of FOOD_ORDER (by merchant)
CREATE TABLE food_order (
    order_id         INT UNSIGNED  NOT NULL AUTO_INCREMENT,
    customer_id      INT UNSIGNED  NOT NULL,
    merchant_id      INT UNSIGNED  NOT NULL,
    address_id       INT UNSIGNED  NOT NULL,
    driver_id        INT UNSIGNED  NULL,
    order_time       DATETIME      NOT NULL DEFAULT CURRENT_TIMESTAMP,
    distance_km      DECIMAL(5,2)  NOT NULL,
    subtotal         DECIMAL(9,2)  NOT NULL DEFAULT 0.00,   -- sum of ORDER_ITEM lines
    delivery_fee     DECIMAL(7,2)  NOT NULL DEFAULT 0.00,
    discount_amount  DECIMAL(7,2)  NOT NULL DEFAULT 0.00,
    total_amount     DECIMAL(9,2)  AS (subtotal + delivery_fee - discount_amount) STORED,
    promo_code       VARCHAR(20)   NULL,
    payment_method   ENUM('CASH','CARD','EWALLET') NOT NULL DEFAULT 'EWALLET',
    status           ENUM('PLACED','ACCEPTED','PREPARING','PICKED_UP','DELIVERED','CANCELLED')
                     NOT NULL DEFAULT 'PLACED',
    accepted_time    DATETIME      NULL,
    picked_up_time   DATETIME      NULL,
    delivered_time   DATETIME      NULL,
    cancel_reason    VARCHAR(150)  NULL,
    CONSTRAINT pk_food_order        PRIMARY KEY (order_id),
    CONSTRAINT fk_fo_customer       FOREIGN KEY (customer_id) REFERENCES customer_contact (customer_id),
    CONSTRAINT fk_fo_merchant       FOREIGN KEY (merchant_id) REFERENCES merchant (merchant_id),
    CONSTRAINT fk_fo_address        FOREIGN KEY (address_id)  REFERENCES customer_address (address_id),
    CONSTRAINT fk_fo_driver         FOREIGN KEY (driver_id)   REFERENCES driver_ops (driver_id),
    CONSTRAINT fk_fo_promo          FOREIGN KEY (promo_code)  REFERENCES promo (promo_code),
    CONSTRAINT ck_fo_distance       CHECK (distance_km > 0 AND distance_km <= 30),
    CONSTRAINT ck_fo_amounts        CHECK (subtotal >= 0 AND delivery_fee >= 0 AND discount_amount >= 0),
    CONSTRAINT ck_fo_discount       CHECK (discount_amount <= subtotal + delivery_fee),
    CONSTRAINT ck_fo_driver_status  CHECK (status IN ('PLACED','CANCELLED') OR driver_id IS NOT NULL),
    CONSTRAINT ck_fo_delivered      CHECK ((status = 'DELIVERED') = (delivered_time IS NOT NULL)),
    CONSTRAINT ck_fo_cancel_reason  CHECK (status <> 'CANCELLED' OR cancel_reason IS NOT NULL),
    CONSTRAINT ck_fo_time_order     CHECK (picked_up_time IS NULL OR picked_up_time >= order_time),
    CONSTRAINT ck_fo_time_deliver   CHECK (delivered_time IS NULL OR delivered_time >= picked_up_time)
) ENGINE=InnoDB AUTO_INCREMENT=1100001;

-- Derived horizontal fragment of ORDER_ITEM (by food_order)
CREATE TABLE order_item (
    order_id      INT UNSIGNED      NOT NULL,
    item_id       INT UNSIGNED      NOT NULL,
    quantity      SMALLINT UNSIGNED NOT NULL DEFAULT 1,
    unit_price    DECIMAL(7,2)      NOT NULL,           -- price snapshot at order time
    line_total    DECIMAL(9,2)      AS (quantity * unit_price) STORED,
    special_note  VARCHAR(150)      NULL,
    CONSTRAINT pk_order_item     PRIMARY KEY (order_id, item_id),
    CONSTRAINT fk_oi_order       FOREIGN KEY (order_id) REFERENCES food_order (order_id) ON DELETE CASCADE,
    CONSTRAINT fk_oi_item        FOREIGN KEY (item_id)  REFERENCES menu_item (item_id),
    CONSTRAINT ck_oi_quantity    CHECK (quantity BETWEEN 1 AND 50),
    CONSTRAINT ck_oi_price       CHECK (unit_price > 0)
) ENGINE=InnoDB;

-- Derived horizontal fragment of RIDE_BOOKING (by pickup zone)
CREATE TABLE ride_booking (
    ride_id           INT UNSIGNED     NOT NULL AUTO_INCREMENT,
    customer_id       INT UNSIGNED     NOT NULL,
    driver_id         INT UNSIGNED     NULL,
    vehicle_type_id   TINYINT UNSIGNED NOT NULL,
    pickup_zone_id    SMALLINT UNSIGNED NOT NULL,
    dropoff_zone_id   SMALLINT UNSIGNED NOT NULL,
    pickup_address    VARCHAR(200)     NOT NULL,
    dropoff_address   VARCHAR(200)     NOT NULL,
    distance_km       DECIMAL(5,2)     NOT NULL,
    duration_min      SMALLINT UNSIGNED NOT NULL,
    surge_multiplier  DECIMAL(3,2)     NOT NULL DEFAULT 1.00,
    fare_amount       DECIMAL(8,2)     NOT NULL DEFAULT 0.00,
    discount_amount   DECIMAL(7,2)     NOT NULL DEFAULT 0.00,
    total_amount      DECIMAL(8,2)     AS (fare_amount - discount_amount) STORED,
    promo_code        VARCHAR(20)      NULL,
    payment_method    ENUM('CASH','CARD','EWALLET') NOT NULL DEFAULT 'EWALLET',
    status            ENUM('REQUESTED','ACCEPTED','ARRIVED','IN_PROGRESS','COMPLETED','CANCELLED')
                      NOT NULL DEFAULT 'REQUESTED',
    request_time      DATETIME         NOT NULL DEFAULT CURRENT_TIMESTAMP,
    accepted_time     DATETIME         NULL,
    pickup_time       DATETIME         NULL,
    dropoff_time      DATETIME         NULL,
    cancel_reason     VARCHAR(150)     NULL,
    CONSTRAINT pk_ride_booking       PRIMARY KEY (ride_id),
    CONSTRAINT fk_rb_customer        FOREIGN KEY (customer_id)     REFERENCES customer_contact (customer_id),
    CONSTRAINT fk_rb_driver          FOREIGN KEY (driver_id)       REFERENCES driver_ops (driver_id),
    CONSTRAINT fk_rb_vtype           FOREIGN KEY (vehicle_type_id) REFERENCES vehicle_type (vehicle_type_id),
    CONSTRAINT fk_rb_pickup_zone     FOREIGN KEY (pickup_zone_id)  REFERENCES zone (zone_id),
    CONSTRAINT fk_rb_dropoff_zone    FOREIGN KEY (dropoff_zone_id) REFERENCES zone (zone_id),
    CONSTRAINT fk_rb_promo           FOREIGN KEY (promo_code)      REFERENCES promo (promo_code),
    CONSTRAINT ck_rb_distance        CHECK (distance_km > 0 AND distance_km <= 150),
    CONSTRAINT ck_rb_surge           CHECK (surge_multiplier BETWEEN 1.00 AND 3.00),
    CONSTRAINT ck_rb_discount        CHECK (discount_amount >= 0 AND discount_amount <= fare_amount),
    CONSTRAINT ck_rb_driver_status   CHECK (status IN ('REQUESTED','CANCELLED') OR driver_id IS NOT NULL),
    CONSTRAINT ck_rb_completed       CHECK ((status = 'COMPLETED') = (dropoff_time IS NOT NULL)),
    CONSTRAINT ck_rb_cancel_reason   CHECK (status <> 'CANCELLED' OR cancel_reason IS NOT NULL),
    CONSTRAINT ck_rb_time_pickup     CHECK (pickup_time IS NULL OR pickup_time >= request_time),
    CONSTRAINT ck_rb_time_dropoff    CHECK (dropoff_time IS NULL OR (pickup_time IS NOT NULL AND dropoff_time > pickup_time))
) ENGINE=InnoDB AUTO_INCREMENT=1200001;

-- Derived horizontal fragment of DISPATCH_OFFER (job offers sent to
-- drivers by the matching engine; exactly one of order_id / ride_id)
CREATE TABLE dispatch_offer (
    dispatch_id            INT UNSIGNED NOT NULL AUTO_INCREMENT,
    order_id               INT UNSIGNED NULL,
    ride_id                INT UNSIGNED NULL,
    driver_id              INT UNSIGNED NOT NULL,
    distance_to_pickup_km  DECIMAL(5,2) NOT NULL,
    offered_at             DATETIME     NOT NULL DEFAULT CURRENT_TIMESTAMP,
    response               ENUM('PENDING','ACCEPTED','REJECTED','EXPIRED') NOT NULL DEFAULT 'PENDING',
    responded_at           DATETIME     NULL,
    CONSTRAINT pk_dispatch_offer  PRIMARY KEY (dispatch_id),
    CONSTRAINT fk_do_order        FOREIGN KEY (order_id)  REFERENCES food_order (order_id),
    CONSTRAINT fk_do_ride         FOREIGN KEY (ride_id)   REFERENCES ride_booking (ride_id),
    CONSTRAINT fk_do_driver       FOREIGN KEY (driver_id) REFERENCES driver_ops (driver_id),
    CONSTRAINT ck_do_one_job      CHECK ((order_id IS NULL) <> (ride_id IS NULL)),
    CONSTRAINT ck_do_distance     CHECK (distance_to_pickup_km >= 0 AND distance_to_pickup_km <= 15),
    CONSTRAINT ck_do_responded    CHECK ((response = 'PENDING') = (responded_at IS NULL))
) ENGINE=InnoDB AUTO_INCREMENT=100001;

-- Derived horizontal fragment of RATING (by food_order / ride_booking)
CREATE TABLE rating (
    rating_id       INT UNSIGNED NOT NULL AUTO_INCREMENT,
    order_id        INT UNSIGNED NULL,
    ride_id         INT UNSIGNED NULL,
    driver_score    TINYINT UNSIGNED NOT NULL,
    merchant_score  TINYINT UNSIGNED NULL,
    comment         VARCHAR(255) NULL,
    rated_at        DATETIME     NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT pk_rating             PRIMARY KEY (rating_id),
    CONSTRAINT uq_rating_order       UNIQUE (order_id),
    CONSTRAINT uq_rating_ride        UNIQUE (ride_id),
    CONSTRAINT fk_rating_order       FOREIGN KEY (order_id) REFERENCES food_order (order_id),
    CONSTRAINT fk_rating_ride        FOREIGN KEY (ride_id)  REFERENCES ride_booking (ride_id),
    CONSTRAINT ck_rating_one_job     CHECK ((order_id IS NULL) <> (ride_id IS NULL)),
    CONSTRAINT ck_rating_driver      CHECK (driver_score BETWEEN 1 AND 5),
    CONSTRAINT ck_rating_merchant    CHECK (merchant_score IS NULL OR merchant_score BETWEEN 1 AND 5),
    CONSTRAINT ck_rating_merch_food  CHECK (merchant_score IS NULL OR order_id IS NOT NULL)
) ENGINE=InnoDB AUTO_INCREMENT=10001;


-- =====================================================================
-- SITE B : grab_site_b  (Klang Valley region, region_id = 'KLV')
-- Same structure as Site A; only the fragment predicate and the
-- global ID ranges (2...) differ.
-- =====================================================================
USE grab_site_b;

-- ---------- Replicas (full replication, read-only copies from HQ) -----

CREATE TABLE region (
    region_id    CHAR(3)      NOT NULL,
    region_name  VARCHAR(50)  NOT NULL,
    state_name   VARCHAR(60)  NOT NULL,
    site_code    CHAR(1)      NOT NULL,
    is_active    TINYINT(1)   NOT NULL DEFAULT 1,
    CONSTRAINT pk_region      PRIMARY KEY (region_id),
    CONSTRAINT uq_region_name UNIQUE (region_name)
) ENGINE=InnoDB;

CREATE TABLE vehicle_type (
    vehicle_type_id TINYINT UNSIGNED NOT NULL,
    type_name       VARCHAR(30)      NOT NULL,
    service_scope   ENUM('FOOD','RIDE','BOTH') NOT NULL DEFAULT 'BOTH',
    seat_capacity   TINYINT UNSIGNED NOT NULL,
    CONSTRAINT pk_vehicle_type PRIMARY KEY (vehicle_type_id),
    CONSTRAINT uq_vehicle_type UNIQUE (type_name)
) ENGINE=InnoDB;

CREATE TABLE fare_rate (
    fare_id          INT UNSIGNED     NOT NULL,     -- value copied from HQ
    region_id        CHAR(3)          NOT NULL,
    vehicle_type_id  TINYINT UNSIGNED NOT NULL,
    base_fare        DECIMAL(6,2)     NOT NULL,
    per_km           DECIMAL(5,2)     NOT NULL,
    per_min          DECIMAL(5,2)     NOT NULL DEFAULT 0.00,
    min_fare         DECIMAL(6,2)     NOT NULL,
    effective_from   DATE             NOT NULL,
    CONSTRAINT pk_fare_rate   PRIMARY KEY (fare_id),
    CONSTRAINT uq_fare_rate   UNIQUE (region_id, vehicle_type_id, effective_from),
    CONSTRAINT fk_fare_region FOREIGN KEY (region_id)       REFERENCES region (region_id),
    CONSTRAINT fk_fare_vtype  FOREIGN KEY (vehicle_type_id) REFERENCES vehicle_type (vehicle_type_id)
) ENGINE=InnoDB;

CREATE TABLE promo (
    promo_code               VARCHAR(20)   NOT NULL,
    description              VARCHAR(150)  NOT NULL,
    service_scope            ENUM('FOOD','RIDE','ALL') NOT NULL DEFAULT 'ALL',
    discount_type            ENUM('PERCENT','FIXED')   NOT NULL,
    discount_value           DECIMAL(6,2)  NOT NULL,
    max_discount             DECIMAL(6,2)  NULL,
    min_spend                DECIMAL(7,2)  NOT NULL DEFAULT 0.00,
    valid_from               DATE          NOT NULL,
    valid_to                 DATE          NOT NULL,
    usage_limit_per_customer TINYINT UNSIGNED NOT NULL DEFAULT 1,
    is_active                TINYINT(1)    NOT NULL DEFAULT 1,
    CONSTRAINT pk_promo PRIMARY KEY (promo_code)
) ENGINE=InnoDB;

-- Vertical fragment of HQ.customer (no email / password / wallet),
-- replicated to every site so orders can reference customers locally.
CREATE TABLE customer_contact (
    customer_id     INT UNSIGNED NOT NULL,
    full_name       VARCHAR(100) NOT NULL,
    phone           VARCHAR(15)  NOT NULL,
    account_status  ENUM('ACTIVE','SUSPENDED','DELETED') NOT NULL DEFAULT 'ACTIVE',
    CONSTRAINT pk_customer_contact PRIMARY KEY (customer_id),
    CONSTRAINT uq_cc_phone         UNIQUE (phone)
) ENGINE=InnoDB;

-- ---------- Horizontal fragments (region_id = 'KLV') -----------------

-- Primary horizontal fragment: ZONE where region_id = 'KLV'
CREATE TABLE zone (
    zone_id          SMALLINT UNSIGNED NOT NULL AUTO_INCREMENT,
    region_id        CHAR(3)       NOT NULL,
    zone_name        VARCHAR(50)   NOT NULL,
    postcode         CHAR(5)       NOT NULL,
    latitude         DECIMAL(9,6)  NOT NULL,
    longitude        DECIMAL(9,6)  NOT NULL,
    surge_multiplier DECIMAL(3,2)  NOT NULL DEFAULT 1.00,
    CONSTRAINT pk_zone          PRIMARY KEY (zone_id),
    CONSTRAINT uq_zone_name     UNIQUE (zone_name),
    CONSTRAINT fk_zone_region   FOREIGN KEY (region_id) REFERENCES region (region_id),
    CONSTRAINT ck_zone_fragment CHECK (region_id = 'KLV'),        -- fragment predicate
    CONSTRAINT ck_zone_surge    CHECK (surge_multiplier BETWEEN 1.00 AND 3.00),
    CONSTRAINT ck_zone_postcode CHECK (postcode REGEXP '^[0-9]{5}$'),
    CONSTRAINT ck_zone_latlng   CHECK (latitude BETWEEN -90 AND 90 AND longitude BETWEEN -180 AND 180)
) ENGINE=InnoDB AUTO_INCREMENT=201;

-- Derived horizontal fragment of CUSTOMER_ADDRESS (by zone)
CREATE TABLE customer_address (
    address_id    INT UNSIGNED  NOT NULL AUTO_INCREMENT,
    customer_id   INT UNSIGNED  NOT NULL,
    zone_id       SMALLINT UNSIGNED NOT NULL,
    label         ENUM('HOME','WORK','OTHER') NOT NULL DEFAULT 'HOME',
    address_line  VARCHAR(200)  NOT NULL,
    latitude      DECIMAL(9,6)  NOT NULL,
    longitude     DECIMAL(9,6)  NOT NULL,
    is_default    TINYINT(1)    NOT NULL DEFAULT 0,
    CONSTRAINT pk_customer_address PRIMARY KEY (address_id),
    CONSTRAINT fk_addr_customer    FOREIGN KEY (customer_id) REFERENCES customer_contact (customer_id),
    CONSTRAINT fk_addr_zone        FOREIGN KEY (zone_id)     REFERENCES zone (zone_id),
    CONSTRAINT ck_addr_default     CHECK (is_default IN (0,1))
) ENGINE=InnoDB AUTO_INCREMENT=20001;

-- Derived horizontal fragment of MERCHANT (by zone)
CREATE TABLE merchant (
    merchant_id      INT UNSIGNED  NOT NULL AUTO_INCREMENT,
    zone_id          SMALLINT UNSIGNED NOT NULL,
    merchant_name    VARCHAR(100)  NOT NULL,
    cuisine          VARCHAR(40)   NOT NULL,
    phone            VARCHAR(15)   NOT NULL,
    address_line     VARCHAR(200)  NOT NULL,
    latitude         DECIMAL(9,6)  NOT NULL,
    longitude        DECIMAL(9,6)  NOT NULL,
    open_time        TIME          NOT NULL,
    close_time       TIME          NOT NULL,
    is_open          TINYINT(1)    NOT NULL DEFAULT 1,     -- merchant's online toggle
    commission_rate  DECIMAL(4,2)  NOT NULL DEFAULT 0.30,
    rating_avg       DECIMAL(3,2)  NULL,                   -- maintained from RATING
    joined_date      DATE          NOT NULL DEFAULT (CURRENT_DATE),
    CONSTRAINT pk_merchant            PRIMARY KEY (merchant_id),
    CONSTRAINT uq_merchant_name_zone  UNIQUE (merchant_name, zone_id),
    CONSTRAINT fk_merchant_zone       FOREIGN KEY (zone_id) REFERENCES zone (zone_id),
    CONSTRAINT ck_merchant_hours      CHECK (open_time <> close_time),
    CONSTRAINT ck_merchant_commission CHECK (commission_rate BETWEEN 0.00 AND 0.50),
    CONSTRAINT ck_merchant_rating     CHECK (rating_avg IS NULL OR rating_avg BETWEEN 1.00 AND 5.00)
) ENGINE=InnoDB AUTO_INCREMENT=2001;

-- Derived horizontal fragment of MENU_ITEM (by merchant)
CREATE TABLE menu_item (
    item_id       INT UNSIGNED NOT NULL AUTO_INCREMENT,
    merchant_id   INT UNSIGNED NOT NULL,
    item_name     VARCHAR(100) NOT NULL,
    category      VARCHAR(40)  NOT NULL,
    price         DECIMAL(7,2) NOT NULL,
    is_available  TINYINT(1)   NOT NULL DEFAULT 1,
    CONSTRAINT pk_menu_item      PRIMARY KEY (item_id),
    CONSTRAINT uq_menu_item_name UNIQUE (merchant_id, item_name),
    CONSTRAINT fk_menu_merchant  FOREIGN KEY (merchant_id) REFERENCES merchant (merchant_id),
    CONSTRAINT ck_menu_price     CHECK (price > 0 AND price <= 1000)
) ENGINE=InnoDB AUTO_INCREMENT=20001;

-- Hybrid fragment of DRIVER: vertical fragment 2 (operational columns),
-- then horizontally fragmented by home zone's region.
-- driver_id is the same key as grab_hq.driver_profile.driver_id.
CREATE TABLE driver_ops (
    driver_id        INT UNSIGNED  NOT NULL,
    home_zone_id     SMALLINT UNSIGNED NOT NULL,
    current_zone_id  SMALLINT UNSIGNED NULL,
    availability     ENUM('OFFLINE','AVAILABLE','ON_JOB') NOT NULL DEFAULT 'OFFLINE',
    current_lat      DECIMAL(9,6)  NULL,
    current_lng      DECIMAL(9,6)  NULL,
    last_ping        DATETIME      NULL,
    rating_avg       DECIMAL(3,2)  NOT NULL DEFAULT 5.00,
    total_jobs       INT UNSIGNED  NOT NULL DEFAULT 0,
    acceptance_rate  DECIMAL(5,2)  NOT NULL DEFAULT 100.00,
    CONSTRAINT pk_driver_ops        PRIMARY KEY (driver_id),
    CONSTRAINT fk_dops_home_zone    FOREIGN KEY (home_zone_id)    REFERENCES zone (zone_id),
    CONSTRAINT fk_dops_current_zone FOREIGN KEY (current_zone_id) REFERENCES zone (zone_id),
    CONSTRAINT ck_dops_rating       CHECK (rating_avg BETWEEN 1.00 AND 5.00),
    CONSTRAINT ck_dops_acceptance   CHECK (acceptance_rate BETWEEN 0 AND 100),
    CONSTRAINT ck_dops_online_loc   CHECK (availability = 'OFFLINE' OR current_zone_id IS NOT NULL)
) ENGINE=InnoDB;

-- Derived horizontal fragment of VEHICLE (by driver)
CREATE TABLE vehicle (
    vehicle_id        INT UNSIGNED     NOT NULL AUTO_INCREMENT,
    driver_id         INT UNSIGNED     NOT NULL,
    vehicle_type_id   TINYINT UNSIGNED NOT NULL,
    plate_no          VARCHAR(10)      NOT NULL,
    make_model        VARCHAR(50)      NOT NULL,
    colour            VARCHAR(20)      NOT NULL,
    manufacture_year  SMALLINT UNSIGNED NOT NULL,
    is_active         TINYINT(1)       NOT NULL DEFAULT 1,
    CONSTRAINT pk_vehicle        PRIMARY KEY (vehicle_id),
    CONSTRAINT uq_vehicle_plate  UNIQUE (plate_no),
    CONSTRAINT fk_vehicle_driver FOREIGN KEY (driver_id)       REFERENCES driver_ops (driver_id),
    CONSTRAINT fk_vehicle_type   FOREIGN KEY (vehicle_type_id) REFERENCES vehicle_type (vehicle_type_id),
    CONSTRAINT ck_vehicle_year   CHECK (manufacture_year BETWEEN 2010 AND 2030),
    CONSTRAINT ck_vehicle_plate  CHECK (plate_no REGEXP '^[A-Z]{1,3} ?[0-9]{1,4}[A-Z]?$')
) ENGINE=InnoDB AUTO_INCREMENT=2001;

-- Derived horizontal fragment of FOOD_ORDER (by merchant)
CREATE TABLE food_order (
    order_id         INT UNSIGNED  NOT NULL AUTO_INCREMENT,
    customer_id      INT UNSIGNED  NOT NULL,
    merchant_id      INT UNSIGNED  NOT NULL,
    address_id       INT UNSIGNED  NOT NULL,
    driver_id        INT UNSIGNED  NULL,
    order_time       DATETIME      NOT NULL DEFAULT CURRENT_TIMESTAMP,
    distance_km      DECIMAL(5,2)  NOT NULL,
    subtotal         DECIMAL(9,2)  NOT NULL DEFAULT 0.00,   -- sum of ORDER_ITEM lines
    delivery_fee     DECIMAL(7,2)  NOT NULL DEFAULT 0.00,
    discount_amount  DECIMAL(7,2)  NOT NULL DEFAULT 0.00,
    total_amount     DECIMAL(9,2)  AS (subtotal + delivery_fee - discount_amount) STORED,
    promo_code       VARCHAR(20)   NULL,
    payment_method   ENUM('CASH','CARD','EWALLET') NOT NULL DEFAULT 'EWALLET',
    status           ENUM('PLACED','ACCEPTED','PREPARING','PICKED_UP','DELIVERED','CANCELLED')
                     NOT NULL DEFAULT 'PLACED',
    accepted_time    DATETIME      NULL,
    picked_up_time   DATETIME      NULL,
    delivered_time   DATETIME      NULL,
    cancel_reason    VARCHAR(150)  NULL,
    CONSTRAINT pk_food_order        PRIMARY KEY (order_id),
    CONSTRAINT fk_fo_customer       FOREIGN KEY (customer_id) REFERENCES customer_contact (customer_id),
    CONSTRAINT fk_fo_merchant       FOREIGN KEY (merchant_id) REFERENCES merchant (merchant_id),
    CONSTRAINT fk_fo_address        FOREIGN KEY (address_id)  REFERENCES customer_address (address_id),
    CONSTRAINT fk_fo_driver         FOREIGN KEY (driver_id)   REFERENCES driver_ops (driver_id),
    CONSTRAINT fk_fo_promo          FOREIGN KEY (promo_code)  REFERENCES promo (promo_code),
    CONSTRAINT ck_fo_distance       CHECK (distance_km > 0 AND distance_km <= 30),
    CONSTRAINT ck_fo_amounts        CHECK (subtotal >= 0 AND delivery_fee >= 0 AND discount_amount >= 0),
    CONSTRAINT ck_fo_discount       CHECK (discount_amount <= subtotal + delivery_fee),
    CONSTRAINT ck_fo_driver_status  CHECK (status IN ('PLACED','CANCELLED') OR driver_id IS NOT NULL),
    CONSTRAINT ck_fo_delivered      CHECK ((status = 'DELIVERED') = (delivered_time IS NOT NULL)),
    CONSTRAINT ck_fo_cancel_reason  CHECK (status <> 'CANCELLED' OR cancel_reason IS NOT NULL),
    CONSTRAINT ck_fo_time_order     CHECK (picked_up_time IS NULL OR picked_up_time >= order_time),
    CONSTRAINT ck_fo_time_deliver   CHECK (delivered_time IS NULL OR delivered_time >= picked_up_time)
) ENGINE=InnoDB AUTO_INCREMENT=2100001;

-- Derived horizontal fragment of ORDER_ITEM (by food_order)
CREATE TABLE order_item (
    order_id      INT UNSIGNED      NOT NULL,
    item_id       INT UNSIGNED      NOT NULL,
    quantity      SMALLINT UNSIGNED NOT NULL DEFAULT 1,
    unit_price    DECIMAL(7,2)      NOT NULL,           -- price snapshot at order time
    line_total    DECIMAL(9,2)      AS (quantity * unit_price) STORED,
    special_note  VARCHAR(150)      NULL,
    CONSTRAINT pk_order_item     PRIMARY KEY (order_id, item_id),
    CONSTRAINT fk_oi_order       FOREIGN KEY (order_id) REFERENCES food_order (order_id) ON DELETE CASCADE,
    CONSTRAINT fk_oi_item        FOREIGN KEY (item_id)  REFERENCES menu_item (item_id),
    CONSTRAINT ck_oi_quantity    CHECK (quantity BETWEEN 1 AND 50),
    CONSTRAINT ck_oi_price       CHECK (unit_price > 0)
) ENGINE=InnoDB;

-- Derived horizontal fragment of RIDE_BOOKING (by pickup zone)
CREATE TABLE ride_booking (
    ride_id           INT UNSIGNED     NOT NULL AUTO_INCREMENT,
    customer_id       INT UNSIGNED     NOT NULL,
    driver_id         INT UNSIGNED     NULL,
    vehicle_type_id   TINYINT UNSIGNED NOT NULL,
    pickup_zone_id    SMALLINT UNSIGNED NOT NULL,
    dropoff_zone_id   SMALLINT UNSIGNED NOT NULL,
    pickup_address    VARCHAR(200)     NOT NULL,
    dropoff_address   VARCHAR(200)     NOT NULL,
    distance_km       DECIMAL(5,2)     NOT NULL,
    duration_min      SMALLINT UNSIGNED NOT NULL,
    surge_multiplier  DECIMAL(3,2)     NOT NULL DEFAULT 1.00,
    fare_amount       DECIMAL(8,2)     NOT NULL DEFAULT 0.00,
    discount_amount   DECIMAL(7,2)     NOT NULL DEFAULT 0.00,
    total_amount      DECIMAL(8,2)     AS (fare_amount - discount_amount) STORED,
    promo_code        VARCHAR(20)      NULL,
    payment_method    ENUM('CASH','CARD','EWALLET') NOT NULL DEFAULT 'EWALLET',
    status            ENUM('REQUESTED','ACCEPTED','ARRIVED','IN_PROGRESS','COMPLETED','CANCELLED')
                      NOT NULL DEFAULT 'REQUESTED',
    request_time      DATETIME         NOT NULL DEFAULT CURRENT_TIMESTAMP,
    accepted_time     DATETIME         NULL,
    pickup_time       DATETIME         NULL,
    dropoff_time      DATETIME         NULL,
    cancel_reason     VARCHAR(150)     NULL,
    CONSTRAINT pk_ride_booking       PRIMARY KEY (ride_id),
    CONSTRAINT fk_rb_customer        FOREIGN KEY (customer_id)     REFERENCES customer_contact (customer_id),
    CONSTRAINT fk_rb_driver          FOREIGN KEY (driver_id)       REFERENCES driver_ops (driver_id),
    CONSTRAINT fk_rb_vtype           FOREIGN KEY (vehicle_type_id) REFERENCES vehicle_type (vehicle_type_id),
    CONSTRAINT fk_rb_pickup_zone     FOREIGN KEY (pickup_zone_id)  REFERENCES zone (zone_id),
    CONSTRAINT fk_rb_dropoff_zone    FOREIGN KEY (dropoff_zone_id) REFERENCES zone (zone_id),
    CONSTRAINT fk_rb_promo           FOREIGN KEY (promo_code)      REFERENCES promo (promo_code),
    CONSTRAINT ck_rb_distance        CHECK (distance_km > 0 AND distance_km <= 150),
    CONSTRAINT ck_rb_surge           CHECK (surge_multiplier BETWEEN 1.00 AND 3.00),
    CONSTRAINT ck_rb_discount        CHECK (discount_amount >= 0 AND discount_amount <= fare_amount),
    CONSTRAINT ck_rb_driver_status   CHECK (status IN ('REQUESTED','CANCELLED') OR driver_id IS NOT NULL),
    CONSTRAINT ck_rb_completed       CHECK ((status = 'COMPLETED') = (dropoff_time IS NOT NULL)),
    CONSTRAINT ck_rb_cancel_reason   CHECK (status <> 'CANCELLED' OR cancel_reason IS NOT NULL),
    CONSTRAINT ck_rb_time_pickup     CHECK (pickup_time IS NULL OR pickup_time >= request_time),
    CONSTRAINT ck_rb_time_dropoff    CHECK (dropoff_time IS NULL OR (pickup_time IS NOT NULL AND dropoff_time > pickup_time))
) ENGINE=InnoDB AUTO_INCREMENT=2200001;

-- Derived horizontal fragment of DISPATCH_OFFER (job offers sent to
-- drivers by the matching engine; exactly one of order_id / ride_id)
CREATE TABLE dispatch_offer (
    dispatch_id            INT UNSIGNED NOT NULL AUTO_INCREMENT,
    order_id               INT UNSIGNED NULL,
    ride_id                INT UNSIGNED NULL,
    driver_id              INT UNSIGNED NOT NULL,
    distance_to_pickup_km  DECIMAL(5,2) NOT NULL,
    offered_at             DATETIME     NOT NULL DEFAULT CURRENT_TIMESTAMP,
    response               ENUM('PENDING','ACCEPTED','REJECTED','EXPIRED') NOT NULL DEFAULT 'PENDING',
    responded_at           DATETIME     NULL,
    CONSTRAINT pk_dispatch_offer  PRIMARY KEY (dispatch_id),
    CONSTRAINT fk_do_order        FOREIGN KEY (order_id)  REFERENCES food_order (order_id),
    CONSTRAINT fk_do_ride         FOREIGN KEY (ride_id)   REFERENCES ride_booking (ride_id),
    CONSTRAINT fk_do_driver       FOREIGN KEY (driver_id) REFERENCES driver_ops (driver_id),
    CONSTRAINT ck_do_one_job      CHECK ((order_id IS NULL) <> (ride_id IS NULL)),
    CONSTRAINT ck_do_distance     CHECK (distance_to_pickup_km >= 0 AND distance_to_pickup_km <= 15),
    CONSTRAINT ck_do_responded    CHECK ((response = 'PENDING') = (responded_at IS NULL))
) ENGINE=InnoDB AUTO_INCREMENT=200001;

-- Derived horizontal fragment of RATING (by food_order / ride_booking)
CREATE TABLE rating (
    rating_id       INT UNSIGNED NOT NULL AUTO_INCREMENT,
    order_id        INT UNSIGNED NULL,
    ride_id         INT UNSIGNED NULL,
    driver_score    TINYINT UNSIGNED NOT NULL,
    merchant_score  TINYINT UNSIGNED NULL,
    comment         VARCHAR(255) NULL,
    rated_at        DATETIME     NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT pk_rating             PRIMARY KEY (rating_id),
    CONSTRAINT uq_rating_order       UNIQUE (order_id),
    CONSTRAINT uq_rating_ride        UNIQUE (ride_id),
    CONSTRAINT fk_rating_order       FOREIGN KEY (order_id) REFERENCES food_order (order_id),
    CONSTRAINT fk_rating_ride        FOREIGN KEY (ride_id)  REFERENCES ride_booking (ride_id),
    CONSTRAINT ck_rating_one_job     CHECK ((order_id IS NULL) <> (ride_id IS NULL)),
    CONSTRAINT ck_rating_driver      CHECK (driver_score BETWEEN 1 AND 5),
    CONSTRAINT ck_rating_merchant    CHECK (merchant_score IS NULL OR merchant_score BETWEEN 1 AND 5),
    CONSTRAINT ck_rating_merch_food  CHECK (merchant_score IS NULL OR order_id IS NOT NULL)
) ENGINE=InnoDB AUTO_INCREMENT=20001;


-- >>>>>>>>>>>>>>>>>>>> 02_replication.sql <<<<<<<<<<<<<<<<<<<<
-- =====================================================================
-- FILE 02 : Replication setup
-- ---------------------------------------------------------------------
-- Strategy : synchronous (eager) primary-copy replication.
--   * The PRIMARY copy of every replicated table is at Site C (grab_hq).
--   * Site A and Site B hold read-only REPLICAS.
--   * AFTER INSERT / UPDATE / DELETE triggers on the primary copy apply
--     the same change to both replicas inside the SAME transaction, so a
--     change is either applied at all three sites or at none of them.
--   * Every propagated change is written to grab_hq.replication_log.
--   * sp_resync_replicas() rebuilds a replica after a site failure
--     (used in the presentation demo).
--
-- Replicated tables (primary @ HQ -> replicas @ Site A, Site B)
--   region, vehicle_type, fare_rate, promo        : full replication
--   customer -> customer_contact                   : vertical fragment
--                                                    (id, name, phone,
--                                                    status) replicated
-- =====================================================================
USE grab_hq;

DELIMITER $$

-- ---------------------------------------------------------------- REGION
CREATE TRIGGER trg_rep_region_ai AFTER INSERT ON region FOR EACH ROW
BEGIN
    INSERT INTO grab_site_a.region VALUES (NEW.region_id, NEW.region_name, NEW.state_name, NEW.site_code, NEW.is_active);
    INSERT INTO grab_site_b.region VALUES (NEW.region_id, NEW.region_name, NEW.state_name, NEW.site_code, NEW.is_active);
    INSERT INTO replication_log (table_name, operation, row_key) VALUES ('region', 'INSERT', NEW.region_id);
END$$

CREATE TRIGGER trg_rep_region_au AFTER UPDATE ON region FOR EACH ROW
BEGIN
    UPDATE grab_site_a.region
       SET region_id = NEW.region_id, region_name = NEW.region_name, state_name = NEW.state_name,
           site_code = NEW.site_code, is_active = NEW.is_active
     WHERE region_id = OLD.region_id;
    UPDATE grab_site_b.region
       SET region_id = NEW.region_id, region_name = NEW.region_name, state_name = NEW.state_name,
           site_code = NEW.site_code, is_active = NEW.is_active
     WHERE region_id = OLD.region_id;
    INSERT INTO replication_log (table_name, operation, row_key) VALUES ('region', 'UPDATE', NEW.region_id);
END$$

CREATE TRIGGER trg_rep_region_ad AFTER DELETE ON region FOR EACH ROW
BEGIN
    DELETE FROM grab_site_a.region WHERE region_id = OLD.region_id;
    DELETE FROM grab_site_b.region WHERE region_id = OLD.region_id;
    INSERT INTO replication_log (table_name, operation, row_key) VALUES ('region', 'DELETE', OLD.region_id);
END$$

-- ---------------------------------------------------------- VEHICLE_TYPE
CREATE TRIGGER trg_rep_vtype_ai AFTER INSERT ON vehicle_type FOR EACH ROW
BEGIN
    INSERT INTO grab_site_a.vehicle_type VALUES (NEW.vehicle_type_id, NEW.type_name, NEW.service_scope, NEW.seat_capacity);
    INSERT INTO grab_site_b.vehicle_type VALUES (NEW.vehicle_type_id, NEW.type_name, NEW.service_scope, NEW.seat_capacity);
    INSERT INTO replication_log (table_name, operation, row_key) VALUES ('vehicle_type', 'INSERT', NEW.vehicle_type_id);
END$$

CREATE TRIGGER trg_rep_vtype_au AFTER UPDATE ON vehicle_type FOR EACH ROW
BEGIN
    UPDATE grab_site_a.vehicle_type
       SET vehicle_type_id = NEW.vehicle_type_id, type_name = NEW.type_name,
           service_scope = NEW.service_scope, seat_capacity = NEW.seat_capacity
     WHERE vehicle_type_id = OLD.vehicle_type_id;
    UPDATE grab_site_b.vehicle_type
       SET vehicle_type_id = NEW.vehicle_type_id, type_name = NEW.type_name,
           service_scope = NEW.service_scope, seat_capacity = NEW.seat_capacity
     WHERE vehicle_type_id = OLD.vehicle_type_id;
    INSERT INTO replication_log (table_name, operation, row_key) VALUES ('vehicle_type', 'UPDATE', NEW.vehicle_type_id);
END$$

CREATE TRIGGER trg_rep_vtype_ad AFTER DELETE ON vehicle_type FOR EACH ROW
BEGIN
    DELETE FROM grab_site_a.vehicle_type WHERE vehicle_type_id = OLD.vehicle_type_id;
    DELETE FROM grab_site_b.vehicle_type WHERE vehicle_type_id = OLD.vehicle_type_id;
    INSERT INTO replication_log (table_name, operation, row_key) VALUES ('vehicle_type', 'DELETE', OLD.vehicle_type_id);
END$$

-- ------------------------------------------------------------- FARE_RATE
CREATE TRIGGER trg_rep_fare_ai AFTER INSERT ON fare_rate FOR EACH ROW
BEGIN
    INSERT INTO grab_site_a.fare_rate VALUES (NEW.fare_id, NEW.region_id, NEW.vehicle_type_id, NEW.base_fare,
                                              NEW.per_km, NEW.per_min, NEW.min_fare, NEW.effective_from);
    INSERT INTO grab_site_b.fare_rate VALUES (NEW.fare_id, NEW.region_id, NEW.vehicle_type_id, NEW.base_fare,
                                              NEW.per_km, NEW.per_min, NEW.min_fare, NEW.effective_from);
    INSERT INTO replication_log (table_name, operation, row_key) VALUES ('fare_rate', 'INSERT', NEW.fare_id);
END$$

CREATE TRIGGER trg_rep_fare_au AFTER UPDATE ON fare_rate FOR EACH ROW
BEGIN
    UPDATE grab_site_a.fare_rate
       SET fare_id = NEW.fare_id, region_id = NEW.region_id, vehicle_type_id = NEW.vehicle_type_id,
           base_fare = NEW.base_fare, per_km = NEW.per_km, per_min = NEW.per_min,
           min_fare = NEW.min_fare, effective_from = NEW.effective_from
     WHERE fare_id = OLD.fare_id;
    UPDATE grab_site_b.fare_rate
       SET fare_id = NEW.fare_id, region_id = NEW.region_id, vehicle_type_id = NEW.vehicle_type_id,
           base_fare = NEW.base_fare, per_km = NEW.per_km, per_min = NEW.per_min,
           min_fare = NEW.min_fare, effective_from = NEW.effective_from
     WHERE fare_id = OLD.fare_id;
    INSERT INTO replication_log (table_name, operation, row_key) VALUES ('fare_rate', 'UPDATE', NEW.fare_id);
END$$

CREATE TRIGGER trg_rep_fare_ad AFTER DELETE ON fare_rate FOR EACH ROW
BEGIN
    DELETE FROM grab_site_a.fare_rate WHERE fare_id = OLD.fare_id;
    DELETE FROM grab_site_b.fare_rate WHERE fare_id = OLD.fare_id;
    INSERT INTO replication_log (table_name, operation, row_key) VALUES ('fare_rate', 'DELETE', OLD.fare_id);
END$$

-- ----------------------------------------------------------------- PROMO
CREATE TRIGGER trg_rep_promo_ai AFTER INSERT ON promo FOR EACH ROW
BEGIN
    INSERT INTO grab_site_a.promo VALUES (NEW.promo_code, NEW.description, NEW.service_scope, NEW.discount_type,
        NEW.discount_value, NEW.max_discount, NEW.min_spend, NEW.valid_from, NEW.valid_to,
        NEW.usage_limit_per_customer, NEW.is_active);
    INSERT INTO grab_site_b.promo VALUES (NEW.promo_code, NEW.description, NEW.service_scope, NEW.discount_type,
        NEW.discount_value, NEW.max_discount, NEW.min_spend, NEW.valid_from, NEW.valid_to,
        NEW.usage_limit_per_customer, NEW.is_active);
    INSERT INTO replication_log (table_name, operation, row_key) VALUES ('promo', 'INSERT', NEW.promo_code);
END$$

CREATE TRIGGER trg_rep_promo_au AFTER UPDATE ON promo FOR EACH ROW
BEGIN
    UPDATE grab_site_a.promo
       SET promo_code = NEW.promo_code, description = NEW.description, service_scope = NEW.service_scope,
           discount_type = NEW.discount_type, discount_value = NEW.discount_value,
           max_discount = NEW.max_discount, min_spend = NEW.min_spend, valid_from = NEW.valid_from,
           valid_to = NEW.valid_to, usage_limit_per_customer = NEW.usage_limit_per_customer,
           is_active = NEW.is_active
     WHERE promo_code = OLD.promo_code;
    UPDATE grab_site_b.promo
       SET promo_code = NEW.promo_code, description = NEW.description, service_scope = NEW.service_scope,
           discount_type = NEW.discount_type, discount_value = NEW.discount_value,
           max_discount = NEW.max_discount, min_spend = NEW.min_spend, valid_from = NEW.valid_from,
           valid_to = NEW.valid_to, usage_limit_per_customer = NEW.usage_limit_per_customer,
           is_active = NEW.is_active
     WHERE promo_code = OLD.promo_code;
    INSERT INTO replication_log (table_name, operation, row_key) VALUES ('promo', 'UPDATE', NEW.promo_code);
END$$

CREATE TRIGGER trg_rep_promo_ad AFTER DELETE ON promo FOR EACH ROW
BEGIN
    DELETE FROM grab_site_a.promo WHERE promo_code = OLD.promo_code;
    DELETE FROM grab_site_b.promo WHERE promo_code = OLD.promo_code;
    INSERT INTO replication_log (table_name, operation, row_key) VALUES ('promo', 'DELETE', OLD.promo_code);
END$$

-- ------------------------------------------- CUSTOMER -> CUSTOMER_CONTACT
-- Only the vertical fragment (id, name, phone, status) leaves HQ.
-- Email, password hash, date of birth and wallet balance stay at HQ.
CREATE TRIGGER trg_rep_customer_ai AFTER INSERT ON customer FOR EACH ROW
BEGIN
    INSERT INTO grab_site_a.customer_contact VALUES (NEW.customer_id, NEW.full_name, NEW.phone, NEW.account_status);
    INSERT INTO grab_site_b.customer_contact VALUES (NEW.customer_id, NEW.full_name, NEW.phone, NEW.account_status);
    INSERT INTO replication_log (table_name, operation, row_key) VALUES ('customer', 'INSERT', NEW.customer_id);
END$$

CREATE TRIGGER trg_rep_customer_au AFTER UPDATE ON customer FOR EACH ROW
BEGIN
    -- replicate only when a replicated column actually changed
    -- (e.g. a wallet top-up is NOT sent to the sites)
    IF NOT (NEW.customer_id <=> OLD.customer_id AND NEW.full_name <=> OLD.full_name
            AND NEW.phone <=> OLD.phone AND NEW.account_status <=> OLD.account_status) THEN
        UPDATE grab_site_a.customer_contact
           SET customer_id = NEW.customer_id, full_name = NEW.full_name,
               phone = NEW.phone, account_status = NEW.account_status
         WHERE customer_id = OLD.customer_id;
        UPDATE grab_site_b.customer_contact
           SET customer_id = NEW.customer_id, full_name = NEW.full_name,
               phone = NEW.phone, account_status = NEW.account_status
         WHERE customer_id = OLD.customer_id;
        INSERT INTO replication_log (table_name, operation, row_key) VALUES ('customer', 'UPDATE', NEW.customer_id);
    END IF;
END$$

CREATE TRIGGER trg_rep_customer_ad AFTER DELETE ON customer FOR EACH ROW
BEGIN
    DELETE FROM grab_site_a.customer_contact WHERE customer_id = OLD.customer_id;
    DELETE FROM grab_site_b.customer_contact WHERE customer_id = OLD.customer_id;
    INSERT INTO replication_log (table_name, operation, row_key) VALUES ('customer', 'DELETE', OLD.customer_id);
END$$

-- ---------------------------------------------------------------------
-- sp_resync_replicas('A' | 'B')
-- Rebuilds one site's replicas from the HQ primary copies (used to
-- recover a site after a failure or after its replica was changed
-- directly). Upserts every primary row, then removes replica rows that
-- no longer exist at HQ.
-- ---------------------------------------------------------------------
CREATE PROCEDURE sp_resync_replicas(IN p_site CHAR(1))
BEGIN
    DECLARE v_db VARCHAR(20);

    IF p_site = 'A' THEN
        SET v_db = 'grab_site_a';
    ELSEIF p_site = 'B' THEN
        SET v_db = 'grab_site_b';
    ELSE
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'sp_resync_replicas: site must be A or B';
    END IF;

    -- the clean-up DELETEs below have no key in WHERE, which Workbench's
    -- Safe Updates mode would block; switch it off only for this call
    SET @old_safe_updates = @@SESSION.sql_safe_updates;
    SET SESSION sql_safe_updates = 0;

    START TRANSACTION;

    -- upsert (parents first)
    SET @s = CONCAT('INSERT INTO ', v_db, '.region SELECT * FROM grab_hq.region m ',
                    'ON DUPLICATE KEY UPDATE region_name = m.region_name, state_name = m.state_name, ',
                    'site_code = m.site_code, is_active = m.is_active');
    PREPARE st FROM @s; EXECUTE st; DEALLOCATE PREPARE st;

    SET @s = CONCAT('INSERT INTO ', v_db, '.vehicle_type SELECT * FROM grab_hq.vehicle_type m ',
                    'ON DUPLICATE KEY UPDATE type_name = m.type_name, service_scope = m.service_scope, ',
                    'seat_capacity = m.seat_capacity');
    PREPARE st FROM @s; EXECUTE st; DEALLOCATE PREPARE st;

    SET @s = CONCAT('INSERT INTO ', v_db, '.fare_rate SELECT * FROM grab_hq.fare_rate m ',
                    'ON DUPLICATE KEY UPDATE region_id = m.region_id, vehicle_type_id = m.vehicle_type_id, ',
                    'base_fare = m.base_fare, per_km = m.per_km, per_min = m.per_min, ',
                    'min_fare = m.min_fare, effective_from = m.effective_from');
    PREPARE st FROM @s; EXECUTE st; DEALLOCATE PREPARE st;

    SET @s = CONCAT('INSERT INTO ', v_db, '.promo SELECT * FROM grab_hq.promo m ',
                    'ON DUPLICATE KEY UPDATE description = m.description, service_scope = m.service_scope, ',
                    'discount_type = m.discount_type, discount_value = m.discount_value, ',
                    'max_discount = m.max_discount, min_spend = m.min_spend, valid_from = m.valid_from, ',
                    'valid_to = m.valid_to, usage_limit_per_customer = m.usage_limit_per_customer, ',
                    'is_active = m.is_active');
    PREPARE st FROM @s; EXECUTE st; DEALLOCATE PREPARE st;

    SET @s = CONCAT('INSERT INTO ', v_db, '.customer_contact ',
                    'SELECT customer_id, full_name, phone, account_status FROM grab_hq.customer m ',
                    'ON DUPLICATE KEY UPDATE full_name = m.full_name, phone = m.phone, ',
                    'account_status = m.account_status');
    PREPARE st FROM @s; EXECUTE st; DEALLOCATE PREPARE st;

    -- remove rows that were deleted at HQ (children first)
    SET @s = CONCAT('DELETE r FROM ', v_db, '.fare_rate r LEFT JOIN grab_hq.fare_rate m USING (fare_id) WHERE m.fare_id IS NULL');
    PREPARE st FROM @s; EXECUTE st; DEALLOCATE PREPARE st;
    SET @s = CONCAT('DELETE r FROM ', v_db, '.promo r LEFT JOIN grab_hq.promo m USING (promo_code) WHERE m.promo_code IS NULL');
    PREPARE st FROM @s; EXECUTE st; DEALLOCATE PREPARE st;
    SET @s = CONCAT('DELETE r FROM ', v_db, '.customer_contact r LEFT JOIN grab_hq.customer m USING (customer_id) WHERE m.customer_id IS NULL');
    PREPARE st FROM @s; EXECUTE st; DEALLOCATE PREPARE st;

    INSERT INTO replication_log (table_name, operation, row_key, target_sites)
    VALUES ('ALL REPLICAS', 'RESYNC', CONCAT('site ', p_site), p_site);

    COMMIT;
    SET SESSION sql_safe_updates = @old_safe_updates;
END$$

DELIMITER ;


-- >>>>>>>>>>>>>>>>>>>> 03_global_transparency.sql <<<<<<<<<<<<<<<<<<<<
-- =====================================================================
-- FILE 03 : Global schema & distribution transparency  (grab_global)
-- ---------------------------------------------------------------------
-- grab_global stores no business data. Its views rebuild every global
-- relation from its fragments, so an application (or a team member's
-- query / report) can be written against ONE logical database:
--
--   * Fragmentation transparency : SELECT * FROM grab_global.food_order
--                                  returns the union of Site A + Site B
--                                  fragments; the user never names a
--                                  fragment.
--   * Location transparency      : the user never names a site; the
--                                  views (and fn_site_of_id) know where
--                                  each fragment is stored.
--   * Replication transparency   : replicated tables are read from one
--                                  copy only; the user does not choose
--                                  between the HQ copy and the replicas.
--
-- The global views built with UNION ALL are read-only in MySQL. Writes
-- go through stored procedures that route the row to the correct site.
-- =====================================================================
USE grab_global;

-- ---------------------------------------------------------------------
-- Distribution data dictionary (global catalogue)
-- ---------------------------------------------------------------------
CREATE TABLE fragment_catalog (
    global_table   VARCHAR(40)  NOT NULL,
    fragment_name  VARCHAR(40)  NOT NULL,
    site_code      CHAR(1)      NOT NULL,
    schema_name    VARCHAR(20)  NOT NULL,
    local_table    VARCHAR(40)  NOT NULL,
    frag_type      ENUM('PRIMARY HORIZONTAL','DERIVED HORIZONTAL','VERTICAL','HYBRID','REPLICA','CENTRALISED') NOT NULL,
    predicate      VARCHAR(200) NOT NULL,
    CONSTRAINT pk_fragment_catalog PRIMARY KEY (fragment_name, site_code),
    CONSTRAINT ck_fc_site CHECK (site_code IN ('A','B','C'))
) ENGINE=InnoDB;

INSERT INTO fragment_catalog VALUES
-- replicated (primary copy at C)
('region',          'REGION',         'C','grab_hq',    'region',          'REPLICA',            'Primary copy'),
('region',          'REGION',         'A','grab_site_a','region',          'REPLICA',            'Full replica of HQ.region'),
('region',          'REGION',         'B','grab_site_b','region',          'REPLICA',            'Full replica of HQ.region'),
('vehicle_type',    'VEHICLE_TYPE',   'C','grab_hq',    'vehicle_type',    'REPLICA',            'Primary copy'),
('vehicle_type',    'VEHICLE_TYPE',   'A','grab_site_a','vehicle_type',    'REPLICA',            'Full replica of HQ.vehicle_type'),
('vehicle_type',    'VEHICLE_TYPE',   'B','grab_site_b','vehicle_type',    'REPLICA',            'Full replica of HQ.vehicle_type'),
('fare_rate',       'FARE_RATE',      'C','grab_hq',    'fare_rate',       'REPLICA',            'Primary copy'),
('fare_rate',       'FARE_RATE',      'A','grab_site_a','fare_rate',       'REPLICA',            'Full replica of HQ.fare_rate'),
('fare_rate',       'FARE_RATE',      'B','grab_site_b','fare_rate',       'REPLICA',            'Full replica of HQ.fare_rate'),
('promo',           'PROMO',          'C','grab_hq',    'promo',           'REPLICA',            'Primary copy'),
('promo',           'PROMO',          'A','grab_site_a','promo',           'REPLICA',            'Full replica of HQ.promo'),
('promo',           'PROMO',          'B','grab_site_b','promo',           'REPLICA',            'Full replica of HQ.promo'),
-- customer: full row at HQ, vertical fragment replicated to sites
('customer',        'CUSTOMER',       'C','grab_hq',    'customer',        'CENTRALISED',        'All columns, all customers'),
('customer',        'CUSTOMER_CONTACT','A','grab_site_a','customer_contact','VERTICAL',          'PROJECT customer_id, full_name, phone, account_status (replicated)'),
('customer',        'CUSTOMER_CONTACT','B','grab_site_b','customer_contact','VERTICAL',          'PROJECT customer_id, full_name, phone, account_status (replicated)'),
-- driver: hybrid
('driver',          'DRIVER_PROFILE', 'C','grab_hq',    'driver_profile',  'VERTICAL',           'PROJECT driver_id, name, IC, licence, bank, account_status'),
('driver',          'DRIVER_OPS_JHR', 'A','grab_site_a','driver_ops',      'HYBRID',             'PROJECT driver_id + operational columns; SELECT home zone region = JHR'),
('driver',          'DRIVER_OPS_KLV', 'B','grab_site_b','driver_ops',      'HYBRID',             'PROJECT driver_id + operational columns; SELECT home zone region = KLV'),
-- primary horizontal
('zone',            'ZONE_JHR',       'A','grab_site_a','zone',            'PRIMARY HORIZONTAL', 'region_id = ''JHR'''),
('zone',            'ZONE_KLV',       'B','grab_site_b','zone',            'PRIMARY HORIZONTAL', 'region_id = ''KLV'''),
-- derived horizontal
('customer_address','ADDRESS_JHR',    'A','grab_site_a','customer_address','DERIVED HORIZONTAL', 'customer_address SEMIJOIN zone_JHR'),
('customer_address','ADDRESS_KLV',    'B','grab_site_b','customer_address','DERIVED HORIZONTAL', 'customer_address SEMIJOIN zone_KLV'),
('merchant',        'MERCHANT_JHR',   'A','grab_site_a','merchant',        'DERIVED HORIZONTAL', 'merchant SEMIJOIN zone_JHR'),
('merchant',        'MERCHANT_KLV',   'B','grab_site_b','merchant',        'DERIVED HORIZONTAL', 'merchant SEMIJOIN zone_KLV'),
('menu_item',       'MENU_ITEM_JHR',  'A','grab_site_a','menu_item',       'DERIVED HORIZONTAL', 'menu_item SEMIJOIN merchant_JHR'),
('menu_item',       'MENU_ITEM_KLV',  'B','grab_site_b','menu_item',       'DERIVED HORIZONTAL', 'menu_item SEMIJOIN merchant_KLV'),
('vehicle',         'VEHICLE_JHR',    'A','grab_site_a','vehicle',         'DERIVED HORIZONTAL', 'vehicle SEMIJOIN driver_ops_JHR'),
('vehicle',         'VEHICLE_KLV',    'B','grab_site_b','vehicle',         'DERIVED HORIZONTAL', 'vehicle SEMIJOIN driver_ops_KLV'),
('food_order',      'FOOD_ORDER_JHR', 'A','grab_site_a','food_order',      'DERIVED HORIZONTAL', 'food_order SEMIJOIN merchant_JHR'),
('food_order',      'FOOD_ORDER_KLV', 'B','grab_site_b','food_order',      'DERIVED HORIZONTAL', 'food_order SEMIJOIN merchant_KLV'),
('order_item',      'ORDER_ITEM_JHR', 'A','grab_site_a','order_item',      'DERIVED HORIZONTAL', 'order_item SEMIJOIN food_order_JHR'),
('order_item',      'ORDER_ITEM_KLV', 'B','grab_site_b','order_item',      'DERIVED HORIZONTAL', 'order_item SEMIJOIN food_order_KLV'),
('ride_booking',    'RIDE_JHR',       'A','grab_site_a','ride_booking',    'DERIVED HORIZONTAL', 'ride_booking SEMIJOIN zone_JHR (pickup zone)'),
('ride_booking',    'RIDE_KLV',       'B','grab_site_b','ride_booking',    'DERIVED HORIZONTAL', 'ride_booking SEMIJOIN zone_KLV (pickup zone)'),
('dispatch_offer',  'DISPATCH_JHR',   'A','grab_site_a','dispatch_offer',  'DERIVED HORIZONTAL', 'dispatch_offer SEMIJOIN (food_order_JHR, ride_JHR)'),
('dispatch_offer',  'DISPATCH_KLV',   'B','grab_site_b','dispatch_offer',  'DERIVED HORIZONTAL', 'dispatch_offer SEMIJOIN (food_order_KLV, ride_KLV)'),
('rating',          'RATING_JHR',     'A','grab_site_a','rating',          'DERIVED HORIZONTAL', 'rating SEMIJOIN (food_order_JHR, ride_JHR)'),
('rating',          'RATING_KLV',     'B','grab_site_b','rating',          'DERIVED HORIZONTAL', 'rating SEMIJOIN (food_order_KLV, ride_KLV)'),
-- centralised
('payment',         'PAYMENT',        'C','grab_hq',    'payment',         'CENTRALISED',        'All payments, all regions'),
('replication_log', 'REPLICATION_LOG','C','grab_hq',    'replication_log', 'CENTRALISED',        'Replication audit trail');

-- ---------------------------------------------------------------------
-- Location helpers
-- ---------------------------------------------------------------------
DELIMITER $$

-- Site that owns a site-generated id (first digit of the id)
CREATE FUNCTION fn_site_of_id(p_id INT UNSIGNED)
RETURNS CHAR(1) DETERMINISTIC NO SQL
BEGIN
    RETURN CASE LEFT(p_id, 1) WHEN '1' THEN 'A' WHEN '2' THEN 'B' ELSE NULL END;
END$$

-- Site that stores a region's fragments
CREATE FUNCTION fn_site_of_region(p_region_id CHAR(3))
RETURNS CHAR(1) READS SQL DATA
BEGIN
    DECLARE v_site CHAR(1);
    SELECT site_code INTO v_site FROM grab_hq.region WHERE region_id = p_region_id;
    RETURN v_site;
END$$

DELIMITER ;

-- ---------------------------------------------------------------------
-- Replicated tables : read from the HQ primary copy
-- ---------------------------------------------------------------------
CREATE VIEW region       AS SELECT * FROM grab_hq.region;
CREATE VIEW vehicle_type AS SELECT * FROM grab_hq.vehicle_type;
CREATE VIEW fare_rate    AS SELECT * FROM grab_hq.fare_rate;
CREATE VIEW promo        AS SELECT * FROM grab_hq.promo;

-- Centralised tables (password hash is never exposed globally)
CREATE VIEW customer AS
SELECT customer_id, full_name, phone, email, date_of_birth, home_region_id,
       wallet_balance, account_status, created_at
FROM   grab_hq.customer;

CREATE VIEW payment AS SELECT * FROM grab_hq.payment;

-- ---------------------------------------------------------------------
-- Horizontally fragmented tables : reconstruction by UNION ALL
-- ---------------------------------------------------------------------
CREATE VIEW zone AS
      SELECT * FROM grab_site_a.zone
UNION ALL SELECT * FROM grab_site_b.zone;

CREATE VIEW customer_address AS
      SELECT * FROM grab_site_a.customer_address
UNION ALL SELECT * FROM grab_site_b.customer_address;

CREATE VIEW merchant AS
      SELECT * FROM grab_site_a.merchant
UNION ALL SELECT * FROM grab_site_b.merchant;

CREATE VIEW menu_item AS
      SELECT * FROM grab_site_a.menu_item
UNION ALL SELECT * FROM grab_site_b.menu_item;

CREATE VIEW vehicle AS
      SELECT * FROM grab_site_a.vehicle
UNION ALL SELECT * FROM grab_site_b.vehicle;

CREATE VIEW food_order AS
      SELECT * FROM grab_site_a.food_order
UNION ALL SELECT * FROM grab_site_b.food_order;

CREATE VIEW order_item AS
      SELECT * FROM grab_site_a.order_item
UNION ALL SELECT * FROM grab_site_b.order_item;

CREATE VIEW ride_booking AS
      SELECT * FROM grab_site_a.ride_booking
UNION ALL SELECT * FROM grab_site_b.ride_booking;

CREATE VIEW dispatch_offer AS
      SELECT * FROM grab_site_a.dispatch_offer
UNION ALL SELECT * FROM grab_site_b.dispatch_offer;

CREATE VIEW rating AS
      SELECT * FROM grab_site_a.rating
UNION ALL SELECT * FROM grab_site_b.rating;

-- ---------------------------------------------------------------------
-- Hybrid fragmented DRIVER : vertical JOIN of (HQ profile) with the
-- UNION of the two horizontal operational fragments
-- (bank details stay hidden at HQ)
-- ---------------------------------------------------------------------
CREATE VIEW driver AS
SELECT p.driver_id, p.full_name, p.phone, p.email, p.licence_no, p.licence_expiry,
       p.home_region_id, p.account_status, p.join_date,
       o.home_zone_id, o.current_zone_id, o.availability, o.current_lat, o.current_lng,
       o.last_ping, o.rating_avg, o.total_jobs, o.acceptance_rate
FROM   grab_hq.driver_profile p
LEFT JOIN (      SELECT * FROM grab_site_a.driver_ops
       UNION ALL SELECT * FROM grab_site_b.driver_ops) o
       ON o.driver_id = p.driver_id;

-- ---------------------------------------------------------------------
-- Replica health check (used in the replication demo):
-- compares row count and a checksum of the primary copy at HQ with each
-- replica. status = IN SYNC when all three copies are identical.
-- ---------------------------------------------------------------------
CREATE VIEW replica_status AS
SELECT t.table_name,
       t.hq_rows, t.site_a_rows, t.site_b_rows,
       CASE WHEN t.hq_sum = t.a_sum AND t.hq_sum = t.b_sum
             AND t.hq_rows = t.site_a_rows AND t.hq_rows = t.site_b_rows
            THEN 'IN SYNC' ELSE 'OUT OF SYNC' END AS status
FROM (
    SELECT 'region' AS table_name,
        (SELECT COUNT(*) FROM grab_hq.region)      AS hq_rows,
        (SELECT COUNT(*) FROM grab_site_a.region)  AS site_a_rows,
        (SELECT COUNT(*) FROM grab_site_b.region)  AS site_b_rows,
        (SELECT BIT_XOR(CRC32(CONCAT_WS('|',region_id,region_name,state_name,site_code,is_active))) FROM grab_hq.region)     AS hq_sum,
        (SELECT BIT_XOR(CRC32(CONCAT_WS('|',region_id,region_name,state_name,site_code,is_active))) FROM grab_site_a.region) AS a_sum,
        (SELECT BIT_XOR(CRC32(CONCAT_WS('|',region_id,region_name,state_name,site_code,is_active))) FROM grab_site_b.region) AS b_sum
    UNION ALL
    SELECT 'vehicle_type',
        (SELECT COUNT(*) FROM grab_hq.vehicle_type),
        (SELECT COUNT(*) FROM grab_site_a.vehicle_type),
        (SELECT COUNT(*) FROM grab_site_b.vehicle_type),
        (SELECT BIT_XOR(CRC32(CONCAT_WS('|',vehicle_type_id,type_name,service_scope,seat_capacity))) FROM grab_hq.vehicle_type),
        (SELECT BIT_XOR(CRC32(CONCAT_WS('|',vehicle_type_id,type_name,service_scope,seat_capacity))) FROM grab_site_a.vehicle_type),
        (SELECT BIT_XOR(CRC32(CONCAT_WS('|',vehicle_type_id,type_name,service_scope,seat_capacity))) FROM grab_site_b.vehicle_type)
    UNION ALL
    SELECT 'fare_rate',
        (SELECT COUNT(*) FROM grab_hq.fare_rate),
        (SELECT COUNT(*) FROM grab_site_a.fare_rate),
        (SELECT COUNT(*) FROM grab_site_b.fare_rate),
        (SELECT BIT_XOR(CRC32(CONCAT_WS('|',fare_id,region_id,vehicle_type_id,base_fare,per_km,per_min,min_fare,effective_from))) FROM grab_hq.fare_rate),
        (SELECT BIT_XOR(CRC32(CONCAT_WS('|',fare_id,region_id,vehicle_type_id,base_fare,per_km,per_min,min_fare,effective_from))) FROM grab_site_a.fare_rate),
        (SELECT BIT_XOR(CRC32(CONCAT_WS('|',fare_id,region_id,vehicle_type_id,base_fare,per_km,per_min,min_fare,effective_from))) FROM grab_site_b.fare_rate)
    UNION ALL
    SELECT 'promo',
        (SELECT COUNT(*) FROM grab_hq.promo),
        (SELECT COUNT(*) FROM grab_site_a.promo),
        (SELECT COUNT(*) FROM grab_site_b.promo),
        (SELECT BIT_XOR(CRC32(CONCAT_WS('|',promo_code,description,service_scope,discount_type,discount_value,max_discount,min_spend,valid_from,valid_to,usage_limit_per_customer,is_active))) FROM grab_hq.promo),
        (SELECT BIT_XOR(CRC32(CONCAT_WS('|',promo_code,description,service_scope,discount_type,discount_value,max_discount,min_spend,valid_from,valid_to,usage_limit_per_customer,is_active))) FROM grab_site_a.promo),
        (SELECT BIT_XOR(CRC32(CONCAT_WS('|',promo_code,description,service_scope,discount_type,discount_value,max_discount,min_spend,valid_from,valid_to,usage_limit_per_customer,is_active))) FROM grab_site_b.promo)
    UNION ALL
    SELECT 'customer_contact',
        (SELECT COUNT(*) FROM grab_hq.customer),
        (SELECT COUNT(*) FROM grab_site_a.customer_contact),
        (SELECT COUNT(*) FROM grab_site_b.customer_contact),
        (SELECT BIT_XOR(CRC32(CONCAT_WS('|',customer_id,full_name,phone,account_status))) FROM grab_hq.customer),
        (SELECT BIT_XOR(CRC32(CONCAT_WS('|',customer_id,full_name,phone,account_status))) FROM grab_site_a.customer_contact),
        (SELECT BIT_XOR(CRC32(CONCAT_WS('|',customer_id,full_name,phone,account_status))) FROM grab_site_b.customer_contact)
) t;


-- >>>>>>>>>>>>>>>>>>>> 04_sample_data.sql <<<<<<<<<<<<<<<<<<<<
-- =====================================================================
-- FILE 04 : Distributed data population
-- ---------------------------------------------------------------------
-- 1. Master data is inserted ONCE at HQ (Site C). The replication
--    triggers from file 02 copy it to Site A and Site B automatically.
-- 2. Regional data is inserted at the site that owns the fragment:
--    Johor data -> grab_site_a, Klang Valley data -> grab_site_b.
--    The CHECK (region_id = ...) constraint on ZONE and the local
--    foreign keys stop a row from being stored at the wrong site.
-- 3. Money columns (subtotal, delivery fee, fare, discount) are
--    calculated from FARE_RATE / PROMO / ORDER_ITEM, not typed by hand.
-- 4. Payments for every site are recorded centrally at HQ.
--
-- Demo password for every sample account: Password@123
-- =====================================================================

SET SQL_SAFE_UPDATES = 0;   -- in case this file is run on its own in Workbench


-- =====================================================================
-- SITE C (HQ) : master data  -> replicated to Site A and Site B
-- =====================================================================
USE grab_hq;

INSERT INTO region (region_id, region_name, state_name, site_code) VALUES
('JHR', 'Johor (Batu Pahat - Kluang)', 'Johor',                            'A'),
('KLV', 'Klang Valley',                'W.P. Kuala Lumpur / Selangor',     'B');

INSERT INTO vehicle_type (vehicle_type_id, type_name, service_scope, seat_capacity) VALUES
(1, 'Motorcycle',    'FOOD', 1),
(2, 'Car 4-Seater',  'BOTH', 4),
(3, 'Car 6-Seater',  'RIDE', 6),
(4, 'Premium Sedan', 'RIDE', 4);

-- Food delivery fee uses the Motorcycle rate (vehicle_type_id = 1)
INSERT INTO fare_rate (region_id, vehicle_type_id, base_fare, per_km, per_min, min_fare, effective_from) VALUES
('JHR', 1, 3.00, 0.80, 0.00,  3.00, '2026-01-01'),
('JHR', 2, 2.00, 0.75, 0.20,  5.00, '2026-01-01'),
('JHR', 3, 3.00, 1.00, 0.25,  7.00, '2026-01-01'),
('JHR', 4, 4.00, 1.30, 0.30, 10.00, '2026-01-01'),
('KLV', 1, 3.50, 0.90, 0.00,  3.50, '2026-01-01'),
('KLV', 2, 2.50, 0.85, 0.25,  6.00, '2026-01-01'),
('KLV', 3, 3.50, 1.15, 0.30,  8.00, '2026-01-01'),
('KLV', 4, 5.00, 1.50, 0.35, 12.00, '2026-01-01');

INSERT INTO promo (promo_code, description, service_scope, discount_type, discount_value, max_discount,
                   min_spend, valid_from, valid_to, usage_limit_per_customer, is_active) VALUES
('NEWUSER',     '50% off your first order, capped at RM10',     'ALL',  'PERCENT', 50.00, 10.00,  0.00, '2026-01-01', '2026-12-31',  1, 1),
('MAKANJIMAT',  'RM5 off food orders above RM25',               'FOOD', 'FIXED',    5.00,  NULL, 25.00, '2026-10-01', '2026-12-31',  3, 1),
('UTHMSTUDENT', 'RM3 off food orders for UTHM students',        'FOOD', 'FIXED',    3.00,  NULL, 15.00, '2026-09-01', '2027-02-28', 10, 1),
('RIDE20',      '20% off rides, capped at RM6',                 'RIDE', 'PERCENT', 20.00,  6.00, 10.00, '2026-11-01', '2027-01-31',  5, 1),
('YEAREND15',   '15% off food and rides, capped at RM8',        'ALL',  'PERCENT', 15.00,  8.00, 20.00, '2026-12-01', '2026-12-31',  2, 1),
('MERDEKA69',   'RM6.90 off - Merdeka campaign (ended)',        'ALL',  'FIXED',    6.90,  NULL, 20.00, '2026-08-25', '2026-09-16',  1, 0);

INSERT INTO customer (customer_id, full_name, phone, email, password_hash, date_of_birth,
                      home_region_id, wallet_balance, account_status, created_at) VALUES
( 1, 'Muhammad Haziq bin Rosli',     '0137784521', 'haziq.rosli@gmail.com',              SHA2('Password@123',256), '2004-04-12', 'JHR',  45.20, 'ACTIVE',    '2025-09-15 10:22:00'),
( 2, 'Nur Aisyah binti Kamal',       '0198832104', 'aisyah.kamal@yahoo.com',             SHA2('Password@123',256), '1999-08-03', 'JHR',  12.00, 'ACTIVE',    '2025-02-01 08:00:00'),
( 3, 'Tan Wei Jie',                  '0127719033', 'weijie.tan@gmail.com',               SHA2('Password@123',256), '1995-12-21', 'JHR',   0.00, 'ACTIVE',    '2024-07-11 19:30:00'),
( 4, 'Siti Hajar binti Mokhtar',     '0146620917', 'sitihajar.m@gmail.com',              SHA2('Password@123',256), '2003-01-30', 'JHR',  88.50, 'ACTIVE',    '2025-10-02 14:10:00'),
( 5, 'Lim Mei Ling',                 '0167734412', 'meiling.lim@hotmail.com',            SHA2('Password@123',256), '1988-06-17', 'JHR',  20.00, 'ACTIVE',    '2023-12-05 09:45:00'),
( 6, 'Arvind a/l Ramasamy',          '0193325510', 'arvind.rama@gmail.com',              SHA2('Password@123',256), '1992-03-09', 'JHR',   5.50, 'ACTIVE',    '2024-03-28 21:00:00'),
( 7, 'Nurul Syafiqah binti Zainal',  '0112784450', 'syafiqah.zainal@student.uthm.edu.my',SHA2('Password@123',256), '2004-11-25', 'JHR',  30.00, 'ACTIVE',    '2025-10-10 12:00:00'),
( 8, 'Ahmad Danial bin Hassan',      '0175502281', 'danial.hassan@gmail.com',            SHA2('Password@123',256), '1985-09-14', 'JHR',   0.00, 'ACTIVE',    '2024-01-19 07:15:00'),
( 9, 'Chong Kai Xuan',               '0128876034', 'kaixuan.chong@gmail.com',            SHA2('Password@123',256), '1998-05-02', 'JHR', 150.00, 'ACTIVE',    '2024-08-08 18:40:00'),
(10, 'Farah Adlina binti Yusof',     '0139921476', 'farah.adlina@gmail.com',             SHA2('Password@123',256), '1990-10-28', 'JHR',  25.00, 'ACTIVE',    '2025-04-22 16:05:00'),
(11, 'Wong Jun Hao',                 '0163348812', 'junhao.wong@gmail.com',              SHA2('Password@123',256), '1993-07-07', 'KLV', 210.00, 'ACTIVE',    '2023-05-14 11:11:00'),
(12, 'Nur Amirah binti Ismail',      '0172291036', 'amirah.ismail@gmail.com',            SHA2('Password@123',256), '2000-02-14', 'KLV',  35.00, 'ACTIVE',    '2025-11-01 09:00:00'),
(13, 'Kavitha a/p Subramaniam',      '0124459871', 'kavitha.subra@gmail.com',            SHA2('Password@123',256), '1987-04-19', 'KLV',  60.00, 'ACTIVE',    '2023-09-30 20:20:00'),
(14, 'Amirul Hakim bin Abdullah',    '0196653320', 'amirul.hakim@gmail.com',             SHA2('Password@123',256), '1996-12-01', 'KLV',   0.00, 'ACTIVE',    '2024-06-06 06:06:00'),
(15, 'Lee Xin Yi',                   '0187720945', 'xinyi.lee@outlook.com',              SHA2('Password@123',256), '2001-09-09', 'KLV',  75.40, 'ACTIVE',    '2025-01-15 13:30:00'),
(16, 'Hafiz bin Mohd Nor',           '0135589024', 'hafiz.mohdnor@gmail.com',            SHA2('Password@123',256), '1983-03-23', 'KLV',  10.00, 'ACTIVE',    '2023-02-10 17:45:00'),
(17, 'Priya a/p Ganesan',            '0149917735', 'priya.ganesan@gmail.com',            SHA2('Password@123',256), '1997-08-30', 'KLV',  42.00, 'ACTIVE',    '2024-10-12 22:00:00'),
(18, 'Ong Zhi Wei',                  '0113356678', 'zhiwei.ong@gmail.com',               SHA2('Password@123',256), '1994-01-11', 'KLV', 300.00, 'ACTIVE',    '2023-07-07 08:30:00'),
(19, 'Aina Sofea binti Rahman',      '0167781239', 'ainasofea.r@gmail.com',              SHA2('Password@123',256), '2002-05-27', 'KLV',  18.00, 'ACTIVE',    '2025-08-18 15:15:00'),
(20, 'Daniel Lim Chee Keong',        '0122278890', 'daniel.lck@gmail.com',               SHA2('Password@123',256), '1979-11-03', 'KLV',   0.00, 'ACTIVE',    '2022-12-24 10:00:00'),
(21, 'Mohd Shahrul bin Idris',       '0174456123', 'shahrul.idris@gmail.com',            SHA2('Password@123',256), '1991-02-20', 'JHR',   0.00, 'SUSPENDED', '2024-05-05 05:05:00');

-- Driver vertical fragment 1 (KYC + bank) - stays at HQ only
INSERT INTO driver_profile (driver_id, full_name, ic_no, phone, email, licence_no, licence_expiry,
                            bank_name, bank_account, home_region_id, account_status, join_date) VALUES
( 1, 'Mohd Faizal bin Jaafar',  '880412015533', '0137790012', 'faizal.jaafar@gmail.com',    'D8804120155', '2028-04-11', 'Maybank',         '151234567890',   'JHR', 'ACTIVE',    '2023-02-01'),
( 2, 'Rahim bin Osman',         '790623016641', '0197784433', 'rahim.osman@gmail.com',      'D7906230166', '2027-06-22', 'Bank Islam',      '01023010234567', 'JHR', 'ACTIVE',    '2022-08-15'),
( 3, 'Kumar a/l Muniandy',      '850915015217', '0128896621', 'kumar.muniandy@gmail.com',   'D8509150152', '2029-09-14', 'CIMB',            '8601234567',     'JHR', 'ACTIVE',    '2023-05-20'),
( 4, 'Azman bin Salleh',        '010305011239', '0112239987', 'azman.salleh@gmail.com',     'D0103050112', '2028-03-04', 'BSN',             '0110029876543',  'JHR', 'ACTIVE',    '2024-01-10'),
( 5, 'Goh Chee Meng',           '760118016587', '0167712290', 'cheemeng.goh@gmail.com',     'D7601180165', '2027-01-17', 'Public Bank',     '3198765432',     'JHR', 'ACTIVE',    '2022-03-03'),
( 6, 'Nor Azlina binti Harun',  '920727015098', '0193345671', 'azlina.harun@gmail.com',     'D9207270150', '2030-07-26', 'Maybank',         '151998877665',   'JHR', 'ACTIVE',    '2024-09-09'),
( 7, 'Syafiq bin Kamarudin',    '030914010877', '0145567098', 'syafiq.kamarudin@gmail.com', 'D0309140108', '2031-09-13', 'RHB',             '21234500098765', 'JHR', 'PENDING',   '2026-12-10'),
( 8, 'Zulkifli bin Mat Isa',    '700211015421', '0179981234', 'zulkifli.matisa@gmail.com',  'D7002110154', '2026-11-30', 'Bank Rakyat',     '220011334455',   'JHR', 'SUSPENDED', '2021-06-01'),
( 9, 'Khairul Anuar bin Yahya', '890530145567', '0123349876', 'khairul.yahya@gmail.com',    'D8905301455', '2028-05-29', 'Maybank',         '164455667788',   'KLV', 'ACTIVE',    '2022-10-10'),
(10, 'Leong Kok Wai',           '820808105433', '0162238876', 'kokwai.leong@gmail.com',     'D8208081054', '2029-08-07', 'Hong Leong Bank', '01950012345',    'KLV', 'ACTIVE',    '2021-11-11'),
(11, 'Saravanan a/l Krishnan',  '870102145211', '0193378821', 'saravanan.k@gmail.com',      'D8701021452', '2027-01-01', 'CIMB',            '7009988776',     'KLV', 'ACTIVE',    '2023-03-15'),
(12, 'Mohd Ridzuan bin Ali',    '950419105677', '0117789234', 'ridzuan.ali@gmail.com',      'D9504191056', '2028-04-18', 'Bank Islam',      '14023010987654', 'KLV', 'ACTIVE',    '2024-04-04'),
(13, 'Tan Boon Huat',           '780925145893', '0126654321', 'boonhuat.tan@gmail.com',     'D7809251458', '2030-09-24', 'Public Bank',     '4123456789',     'KLV', 'ACTIVE',    '2020-12-01'),
(14, 'Hidayah binti Rosdi',     '930616105442', '0148876590', 'hidayah.rosdi@gmail.com',    'D9306161054', '2029-06-15', 'Maybank',         '162233445566',   'KLV', 'ACTIVE',    '2023-07-07'),
(15, 'Faris bin Azmi',          '000822141119', '0179923346', 'faris.azmi@gmail.com',       'D0008221411', '2031-08-21', 'AmBank',          '8881002345678',  'KLV', 'ACTIVE',    '2025-02-02'),
(16, 'Chan Wai Lun',            '810303105981', '0167798123', 'wailun.chan@gmail.com',      'D8103031059', '2027-01-05', 'RHB',             '21456700012345', 'KLV', 'ACTIVE',    '2021-01-20');


-- =====================================================================
-- SITE A : Johor fragments
-- =====================================================================
USE grab_site_a;

INSERT INTO zone (zone_id, region_id, zone_name, postcode, latitude, longitude, surge_multiplier) VALUES
(101, 'JHR', 'Parit Raja',          '86400', 1.866900, 103.108500, 1.20),
(102, 'JHR', 'Batu Pahat (Bandar)', '83000', 1.854800, 102.932500, 1.00),
(103, 'JHR', 'Ayer Hitam',          '86100', 1.917500, 103.181400, 1.00),
(104, 'JHR', 'Kluang',              '86000', 2.025100, 103.332800, 1.00),
(105, 'JHR', 'Yong Peng',           '83700', 2.013600, 103.065700, 1.00),
(106, 'JHR', 'Sri Gading',          '83300', 1.861000, 102.998000, 1.00);

INSERT INTO customer_address (address_id, customer_id, zone_id, label, address_line, latitude, longitude, is_default) VALUES
(10001,  1, 101, 'HOME',  'No. 12, Jalan Universiti 3, Taman Universiti, 86400 Parit Raja',  1.865800, 103.104900, 1),
(10002,  1, 101, 'OTHER', 'Kolej Kediaman Tun Dr. Ismail, UTHM, 86400 Parit Raja',            1.858700, 103.086300, 0),
(10003,  2, 102, 'HOME',  'No. 45, Jalan Rahmat, 83000 Batu Pahat',                          1.851900, 102.934800, 1),
(10004,  3, 102, 'HOME',  'No. 8, Jalan Kluang, Taman Bukit Pasir, 83000 Batu Pahat',        1.858200, 102.940100, 1),
(10005,  4, 101, 'HOME',  'No. 21, Jalan Sri Pantai 2, Taman Sri Pantai, 86400 Parit Raja',  1.869900, 103.112300, 1),
(10006,  5, 104, 'HOME',  'No. 3, Jalan Mersing, 86000 Kluang',                              2.029800, 103.321200, 1),
(10007,  6, 103, 'HOME',  'No. 17, Jalan Besar, 86100 Ayer Hitam',                           1.918900, 103.183100, 1),
(10008,  7, 101, 'OTHER', 'Kolej Kediaman Perwira, UTHM, 86400 Parit Raja',                  1.857400, 103.089800, 1),
(10009,  8, 105, 'HOME',  'No. 9, Jalan Bakri, 83700 Yong Peng',                             2.015100, 103.063200, 1),
(10010,  9, 102, 'HOME',  'No. 66, Jalan Abu Bakar, 83000 Batu Pahat',                       1.849700, 102.929300, 1),
(10011, 10, 106, 'HOME',  'No. 2, Lorong Sri Gading 4, 83300 Sri Gading',                    1.860300, 102.996100, 1),
(10012, 13, 104, 'OTHER', 'No. 14, Jalan Haji Manan, 86000 Kluang (family home)',            2.033400, 103.315600, 0);

INSERT INTO merchant (merchant_id, zone_id, merchant_name, cuisine, phone, address_line, latitude, longitude,
                      open_time, close_time, is_open, commission_rate, joined_date) VALUES
(1001, 101, 'Kedai Makan Pak Long',            'Malay',      '0137451122', 'No. 3, Jalan Parit Raja Darat, 86400 Parit Raja',              1.867500, 103.110200, '07:00:00', '23:00:00', 1, 0.25, '2025-03-10'),
(1002, 102, 'Warung Mee Bandung Mak Teh',      'Malay',      '0197743310', 'No. 18, Jalan Sultanah, 83000 Batu Pahat',                     1.853300, 102.934100, '10:00:00', '22:00:00', 1, 0.25, '2025-06-02'),
(1003, 101, 'Restoran Al-Hidayah Nasi Kandar', 'Mamak',      '0127008811', 'No. 7, Jalan Kenanga, Taman Universiti, 86400 Parit Raja',     1.865200, 103.105400, '00:00:00', '23:59:59', 1, 0.30, '2024-11-20'),
(1004, 102, 'Kopitiam Batu Pahat Lama',        'Chinese',    '0174418820', 'No. 52, Jalan Rahmat, 83000 Batu Pahat',                       1.855900, 102.931000, '06:30:00', '22:00:00', 1, 0.30, '2024-05-15'),
(1005, 106, 'Ayam Penyet Sri Gading',          'Indonesian', '0168823341', 'No. 11, Jalan Besar Sri Gading, 83300 Batu Pahat',             1.861400, 102.997300, '11:00:00', '22:00:00', 1, 0.28, '2025-01-08'),
(1006, 104, 'Kluang Toast & Kopi House',       'Cafe',       '0137729054', 'No. 25, Jalan Stesen, 86000 Kluang',                           2.031200, 103.318900, '07:00:00', '18:00:00', 1, 0.30, '2024-02-14'),
(1007, 101, 'Pizza Kampus Parit Raja',         'Western',    '0112349987', 'No. 1, Pusat Perniagaan Parit Raja, 86400 Parit Raja',         1.868800, 103.107700, '11:00:00', '23:59:00', 1, 0.30, '2025-08-01'),
(1008, 103, 'Ayer Hitam Claypot House',        'Chinese',    '0197716642', 'No. 40, Jalan Batu Pahat, 86100 Ayer Hitam',                   1.916800, 103.179300, '11:00:00', '21:30:00', 1, 0.30, '2024-10-30'),
(1009, 105, 'Roti Canai Yong Peng Corner',     'Mamak',      '0142233456', 'No. 6, Jalan Besar, 83700 Yong Peng',                          2.012900, 103.066800, '06:00:00', '12:00:00', 0, 0.25, '2026-06-18');

INSERT INTO menu_item (item_id, merchant_id, item_name, category, price, is_available) VALUES
(10001, 1001, 'Nasi Lemak Ayam Goreng',         'Rice',     9.50, 1),
(10002, 1001, 'Nasi Goreng Kampung',            'Rice',     7.50, 1),
(10003, 1001, 'Mee Soto',                       'Noodles',  6.50, 1),
(10004, 1001, 'Teh Tarik',                      'Beverage', 2.50, 1),
(10005, 1002, 'Mee Bandung Muar',               'Noodles',  8.00, 1),
(10006, 1002, 'Mee Rebus',                      'Noodles',  6.50, 1),
(10007, 1002, 'Laksa Johor',                    'Noodles',  8.50, 1),
(10008, 1002, 'Air Sirap Limau',                'Beverage', 2.50, 1),
(10009, 1003, 'Nasi Kandar Ayam Madu',          'Rice',    11.00, 1),
(10010, 1003, 'Roti Canai Telur',               'Bread',    2.50, 1),
(10011, 1003, 'Maggi Goreng',                   'Noodles',  6.00, 1),
(10012, 1003, 'Milo Ais',                       'Beverage', 3.50, 1),
(10013, 1004, 'Kopi O Kaw',                     'Beverage', 2.20, 1),
(10014, 1004, 'Roti Bakar Kaya',                'Bread',    3.50, 1),
(10015, 1004, 'Char Kuey Teow',                 'Noodles',  9.00, 1),
(10016, 1004, 'Wantan Mee',                     'Noodles',  8.00, 1),
(10017, 1005, 'Ayam Penyet Set',                'Rice',    12.90, 1),
(10018, 1005, 'Lele Penyet Set',                'Rice',    11.90, 1),
(10019, 1005, 'Tempe Penyet',                   'Side',     7.90, 1),
(10020, 1005, 'Es Teh Manis',                   'Beverage', 3.00, 1),
(10021, 1006, 'Kluang Toast Set',               'Bread',    6.80, 1),
(10022, 1006, 'Half-Boiled Eggs',               'Side',     3.20, 1),
(10023, 1006, 'Kopi Kluang',                    'Beverage', 2.80, 1),
(10024, 1006, 'Nasi Lemak Bungkus',             'Rice',     4.50, 1),
(10025, 1007, 'Pizza Ayam BBQ (Regular)',       'Pizza',   18.90, 1),
(10026, 1007, 'Pizza Beef Pepperoni (Regular)', 'Pizza',   19.90, 1),
(10027, 1007, 'Chicken Wings (6 pcs)',          'Side',    12.90, 1),
(10028, 1007, 'Soft Drink 1.5L',                'Beverage', 6.50, 1),
(10029, 1008, 'Claypot Chicken Rice',           'Rice',    13.50, 1),
(10030, 1008, 'Claypot Lou Shu Fun',            'Noodles', 11.00, 1),
(10031, 1008, 'Herbal Chicken Soup',            'Soup',     9.00, 0),
(10032, 1008, 'Chinese Tea (Pot)',              'Beverage', 3.00, 1),
(10033, 1009, 'Roti Canai Kosong',              'Bread',    1.50, 1),
(10034, 1009, 'Roti Planta',                    'Bread',    2.80, 1),
(10035, 1009, 'Teh Tarik',                      'Beverage', 2.30, 1);

-- Driver vertical fragment 2 (operational) for Johor drivers
-- rating_avg / total_jobs / acceptance_rate are recalculated below
INSERT INTO driver_ops (driver_id, home_zone_id, current_zone_id, availability, current_lat, current_lng, last_ping) VALUES
(1, 101, 101,  'AVAILABLE', 1.867100, 103.107900, '2026-12-16 20:28:00'),
(2, 102, 101,  'ON_JOB',    1.861200, 103.072400, '2026-12-16 20:29:00'),
(3, 102, 102,  'AVAILABLE', 1.855300, 102.933800, '2026-12-16 20:27:30'),
(4, 101, 101,  'ON_JOB',    1.862900, 103.096500, '2026-12-16 20:29:10'),
(5, 101, 102,  'ON_JOB',    1.857900, 102.939700, '2026-12-16 20:28:40'),
(6, 101, 101,  'AVAILABLE', 1.868300, 103.110900, '2026-12-16 20:26:00'),
(7, 104, NULL, 'OFFLINE',   NULL,     NULL,       NULL),
(8, 105, NULL, 'OFFLINE',   NULL,     NULL,       '2026-10-30 22:10:00');

INSERT INTO vehicle (vehicle_id, driver_id, vehicle_type_id, plate_no, make_model, colour, manufacture_year) VALUES
(1001, 1, 1, 'JQX 4521', 'Yamaha Y15ZR',      'Blue',   2021),
(1002, 2, 2, 'JVB 8812', 'Perodua Bezza 1.3', 'Silver', 2020),
(1003, 3, 2, 'JUT 3305', 'Proton Saga 1.3',   'White',  2019),
(1004, 4, 1, 'JRK 1290', 'Honda RS150R',      'Red',    2022),
(1005, 5, 3, 'JWA 7781', 'Toyota Innova 2.0', 'Grey',   2018),
(1006, 6, 1, 'JSN 6617', 'Yamaha NVX 155',    'Black',  2023),
(1007, 7, 2, 'JPL 2048', 'Perodua Axia 1.0',  'Red',    2024),
(1008, 8, 1, 'JKD 5513', 'Honda EX5',         'Blue',   2012);

INSERT INTO food_order (order_id, customer_id, merchant_id, address_id, driver_id, order_time, distance_km,
                        promo_code, payment_method, status, accepted_time, picked_up_time, delivered_time, cancel_reason) VALUES
(1100001,  1, 1007, 10001,    1, '2026-11-03 20:15:00',  2.10, 'NEWUSER',     'EWALLET', 'DELIVERED', '2026-11-03 20:16:30', '2026-11-03 20:35:00', '2026-11-03 20:47:00', NULL),
(1100002,  2, 1002, 10003,    4, '2026-11-05 12:30:00',  1.60, NULL,          'CASH',    'DELIVERED', '2026-11-05 12:31:10', '2026-11-05 12:46:00', '2026-11-05 12:57:00', NULL),
(1100003,  3, 1004, 10004,    2, '2026-11-08 08:10:00',  0.90, NULL,          'CARD',    'DELIVERED', '2026-11-08 08:11:00', '2026-11-08 08:22:00', '2026-11-08 08:30:00', NULL),
(1100004,  4, 1003, 10005,    1, '2026-11-12 23:40:00',  0.70, 'UTHMSTUDENT', 'EWALLET', 'DELIVERED', '2026-11-12 23:41:00', '2026-11-12 23:55:00', '2026-11-13 00:03:00', NULL),
(1100005,  5, 1006, 10006,    6, '2026-11-15 09:05:00',  1.20, NULL,          'EWALLET', 'DELIVERED', '2026-11-15 09:06:00', '2026-11-15 09:20:00', '2026-11-15 09:30:00', NULL),
(1100006,  6, 1008, 10007,    3, '2026-11-18 19:20:00',  1.40, 'MAKANJIMAT',  'CARD',    'DELIVERED', '2026-11-18 19:21:00', '2026-11-18 19:42:00', '2026-11-18 19:53:00', NULL),
(1100007,  7, 1001, 10008,    4, '2026-11-20 13:00:00',  1.00, NULL,          'CASH',    'CANCELLED', '2026-11-20 13:01:00', NULL, NULL, 'Customer cancelled - waited too long'),
(1100008,  8, 1002, 10009,    6, '2026-11-22 18:30:00', 24.00, NULL,          'EWALLET', 'DELIVERED', '2026-11-22 18:32:00', '2026-11-22 18:48:00', '2026-11-22 19:25:00', NULL),
(1100009,  9, 1004, 10010,    2, '2026-11-25 18:45:00',  1.80, NULL,          'EWALLET', 'DELIVERED', '2026-11-25 18:46:00', '2026-11-25 19:02:00', '2026-11-25 19:12:00', NULL),
(1100010, 10, 1005, 10011,    1, '2026-11-28 12:10:00',  0.80, 'MAKANJIMAT',  'EWALLET', 'DELIVERED', '2026-11-28 12:11:00', '2026-11-28 12:27:00', '2026-11-28 12:34:00', NULL),
(1100011,  1, 1001, 10002,    4, '2026-12-02 21:30:00',  1.90, 'UTHMSTUDENT', 'EWALLET', 'DELIVERED', '2026-12-02 21:31:00', '2026-12-02 21:47:00', '2026-12-02 21:57:00', NULL),
(1100012,  4, 1007, 10005,    6, '2026-12-06 22:00:00',  1.50, 'YEAREND15',   'CARD',    'DELIVERED', '2026-12-06 22:01:00', '2026-12-06 22:24:00', '2026-12-06 22:33:00', NULL),
(1100013,  5, 1006, 10006,    2, '2026-12-09 08:30:00',  1.10, NULL,          'CASH',    'DELIVERED', '2026-12-09 08:31:00', '2026-12-09 08:44:00', '2026-12-09 08:52:00', NULL),
(1100014,  7, 1007, 10008,    1, '2026-12-12 20:40:00',  1.30, 'YEAREND15',   'EWALLET', 'DELIVERED', '2026-12-12 20:41:00', '2026-12-12 21:02:00', '2026-12-12 21:10:00', NULL),
(1100015,  9, 1004, 10010, NULL, '2026-12-16 19:55:00',  1.80, NULL,          'EWALLET', 'PLACED',    NULL, NULL, NULL, NULL),
(1100016,  1, 1003, 10002,    4, '2026-12-16 20:10:00',  0.80, NULL,          'EWALLET', 'PICKED_UP', '2026-12-16 20:11:00', '2026-12-16 20:25:00', NULL, NULL),
(1100017,  6, 1008, 10007, NULL, '2026-12-14 12:00:00',  1.40, NULL,          'CARD',    'CANCELLED', NULL, NULL, NULL, 'Merchant out of stock');

-- unit_price is copied from the menu at order time (price snapshot)
INSERT INTO order_item (order_id, item_id, quantity, unit_price, special_note)
SELECT v.order_id, v.item_id, v.qty, m.price, v.note
FROM (
          SELECT 1100001 AS order_id, 10025 AS item_id, 1 AS qty, CAST(NULL AS CHAR(150)) AS note
UNION ALL SELECT 1100001, 10027, 1, 'Extra spicy sauce'
UNION ALL SELECT 1100001, 10028, 1, NULL
UNION ALL SELECT 1100002, 10005, 2, NULL
UNION ALL SELECT 1100002, 10008, 2, 'Kurang manis'
UNION ALL SELECT 1100003, 10013, 2, NULL
UNION ALL SELECT 1100003, 10014, 2, NULL
UNION ALL SELECT 1100003, 10015, 1, 'No cockles'
UNION ALL SELECT 1100004, 10009, 1, NULL
UNION ALL SELECT 1100004, 10011, 1, 'Pedas'
UNION ALL SELECT 1100004, 10012, 2, NULL
UNION ALL SELECT 1100005, 10021, 2, NULL
UNION ALL SELECT 1100005, 10023, 2, NULL
UNION ALL SELECT 1100006, 10029, 2, NULL
UNION ALL SELECT 1100006, 10032, 1, NULL
UNION ALL SELECT 1100007, 10001, 1, NULL
UNION ALL SELECT 1100007, 10004, 1, NULL
UNION ALL SELECT 1100008, 10007, 3, NULL
UNION ALL SELECT 1100008, 10008, 3, NULL
UNION ALL SELECT 1100009, 10015, 2, NULL
UNION ALL SELECT 1100009, 10016, 1, NULL
UNION ALL SELECT 1100009, 10013, 3, NULL
UNION ALL SELECT 1100010, 10017, 2, 'Sambal asing'
UNION ALL SELECT 1100010, 10020, 2, NULL
UNION ALL SELECT 1100011, 10001, 2, NULL
UNION ALL SELECT 1100011, 10004, 2, NULL
UNION ALL SELECT 1100012, 10026, 2, NULL
UNION ALL SELECT 1100012, 10028, 1, NULL
UNION ALL SELECT 1100013, 10024, 3, NULL
UNION ALL SELECT 1100013, 10023, 2, NULL
UNION ALL SELECT 1100013, 10022, 1, NULL
UNION ALL SELECT 1100014, 10025, 1, NULL
UNION ALL SELECT 1100014, 10027, 2, NULL
UNION ALL SELECT 1100014, 10028, 1, NULL
UNION ALL SELECT 1100015, 10015, 1, NULL
UNION ALL SELECT 1100015, 10013, 1, NULL
UNION ALL SELECT 1100016, 10009, 1, NULL
UNION ALL SELECT 1100016, 10012, 1, NULL
UNION ALL SELECT 1100017, 10030, 2, NULL
) v
JOIN menu_item m ON m.item_id = v.item_id;

INSERT INTO ride_booking (ride_id, customer_id, driver_id, vehicle_type_id, pickup_zone_id, dropoff_zone_id,
                          pickup_address, dropoff_address, distance_km, duration_min, surge_multiplier,
                          promo_code, payment_method, status, request_time, accepted_time, pickup_time, dropoff_time, cancel_reason) VALUES
(1200001,  1,    2, 2, 101, 102, 'UTHM Main Gate, Parit Raja',       'Terminal Bas Batu Pahat',                     17.50, 25, 1.00, NULL,        'EWALLET', 'COMPLETED',   '2026-11-02 07:30:00', '2026-11-02 07:31:00', '2026-11-02 07:38:00', '2026-11-02 08:03:00', NULL),
(1200002,  3,    3, 2, 102, 102, 'Taman Bukit Pasir, Batu Pahat',    'Pasar Besar Batu Pahat',                       4.20, 12, 1.00, NULL,        'CASH',    'COMPLETED',   '2026-11-06 10:00:00', '2026-11-06 10:01:00', '2026-11-06 10:06:00', '2026-11-06 10:18:00', NULL),
(1200003,  4,    5, 3, 101, 104, 'Taman Sri Pantai, Parit Raja',     'Stesen Keretapi Kluang',                      34.00, 40, 1.00, 'RIDE20',    'EWALLET', 'COMPLETED',   '2026-11-10 06:00:00', '2026-11-10 06:02:00', '2026-11-10 06:10:00', '2026-11-10 06:50:00', NULL),
(1200004,  5,    2, 2, 104, 104, 'Jalan Mersing, Kluang',            'Hospital Enche Besar Hajjah Khalsom, Kluang',  3.50, 10, 1.00, NULL,        'CARD',    'COMPLETED',   '2026-11-14 14:20:00', '2026-11-14 14:21:00', '2026-11-14 14:28:00', '2026-11-14 14:38:00', NULL),
(1200005,  6,    3, 2, 103, 101, 'Ayer Hitam Ceramic Village',       'UTHM Main Gate, Parit Raja',                  11.00, 18, 1.00, NULL,        'EWALLET', 'COMPLETED',   '2026-11-17 16:00:00', '2026-11-17 16:01:00', '2026-11-17 16:09:00', '2026-11-17 16:27:00', NULL),
(1200006,  7,    2, 2, 101, 102, 'Kolej Kediaman Perwira, UTHM',     'Batu Pahat Mall',                             16.80, 24, 1.20, 'RIDE20',    'EWALLET', 'COMPLETED',   '2026-11-21 19:00:00', '2026-11-21 19:02:00', '2026-11-21 19:09:00', '2026-11-21 19:33:00', NULL),
(1200007,  8, NULL, 2, 105, 105, 'Jalan Bakri, Yong Peng',           'Pasar Yong Peng',                              5.00, 10, 1.00, NULL,        'CASH',    'CANCELLED',   '2026-11-24 23:50:00', NULL, NULL, NULL, 'No driver available'),
(1200008,  9,    3, 2, 102, 106, 'Jalan Abu Bakar, Batu Pahat',      'Pejabat Pos Sri Gading',                       9.00, 15, 1.00, NULL,        'CASH',    'COMPLETED',   '2026-11-29 11:00:00', '2026-11-29 11:01:00', '2026-11-29 11:07:00', '2026-11-29 11:22:00', NULL),
(1200009, 10,    5, 3, 106, 102, 'Lorong Sri Gading 4',              'Hospital Sultanah Nora Ismail, Batu Pahat',    8.50, 15, 1.00, NULL,        'CARD',    'COMPLETED',   '2026-12-04 17:30:00', '2026-12-04 17:32:00', '2026-12-04 17:40:00', '2026-12-04 17:55:00', NULL),
(1200010,  1,    3, 2, 101, 102, 'UTHM Main Gate, Parit Raja',       'Terminal Bas Batu Pahat',                     17.50, 26, 1.20, 'YEAREND15', 'EWALLET', 'COMPLETED',   '2026-12-10 07:15:00', '2026-12-10 07:16:00', '2026-12-10 07:24:00', '2026-12-10 07:50:00', NULL),
(1200011,  2,    2, 2, 102, 101, 'Jalan Rahmat, Batu Pahat',         'UTHM Main Gate, Parit Raja',                  17.00, 25, 1.00, NULL,        'EWALLET', 'IN_PROGRESS', '2026-12-16 20:05:00', '2026-12-16 20:06:00', '2026-12-16 20:12:00', NULL, NULL),
(1200012,  3,    5, 3, 102, 103, 'Taman Bukit Pasir, Batu Pahat',    'Ayer Hitam Ceramic Village',                  20.00, 28, 1.00, NULL,        'CARD',    'ACCEPTED',    '2026-12-16 20:20:00', '2026-12-16 20:21:00', NULL, NULL, NULL);

-- ---------- calculated amounts (Site A) ----------
-- food subtotal = sum of order lines
UPDATE food_order o
JOIN  (SELECT order_id, SUM(line_total) AS s FROM order_item GROUP BY order_id) x ON x.order_id = o.order_id
SET   o.subtotal = x.s;

-- delivery fee = motorcycle rate of the merchant's region x zone surge
UPDATE food_order o
JOIN  merchant  m ON m.merchant_id = o.merchant_id
JOIN  zone      z ON z.zone_id     = m.zone_id
JOIN  fare_rate f ON f.region_id   = z.region_id AND f.vehicle_type_id = 1
SET   o.delivery_fee = GREATEST(f.min_fare, ROUND((f.base_fare + f.per_km * o.distance_km) * z.surge_multiplier, 2));

-- promo discount on the food subtotal
UPDATE food_order o
JOIN  promo p ON p.promo_code = o.promo_code
SET   o.discount_amount = CASE
          WHEN o.subtotal < p.min_spend     THEN 0
          WHEN p.discount_type = 'FIXED'    THEN LEAST(p.discount_value, o.subtotal)
          ELSE LEAST(ROUND(o.subtotal * p.discount_value / 100, 2), COALESCE(p.max_discount, o.subtotal))
      END;

-- ride fare = (base + per_km x km + per_min x min) x surge, at least min_fare
UPDATE ride_booking r
JOIN  zone      z ON z.zone_id   = r.pickup_zone_id
JOIN  fare_rate f ON f.region_id = z.region_id AND f.vehicle_type_id = r.vehicle_type_id
SET   r.fare_amount = GREATEST(f.min_fare,
          ROUND((f.base_fare + f.per_km * r.distance_km + f.per_min * r.duration_min) * r.surge_multiplier, 2));

UPDATE ride_booking r
JOIN  promo p ON p.promo_code = r.promo_code
SET   r.discount_amount = CASE
          WHEN r.fare_amount < p.min_spend  THEN 0
          WHEN p.discount_type = 'FIXED'    THEN LEAST(p.discount_value, r.fare_amount)
          ELSE LEAST(ROUND(r.fare_amount * p.discount_value / 100, 2), COALESCE(p.max_discount, r.fare_amount))
      END;

-- ---------- dispatch offers (Site A) ----------
-- offers that were rejected / expired before a driver accepted
INSERT INTO dispatch_offer (order_id, ride_id, driver_id, distance_to_pickup_km, offered_at, response, responded_at) VALUES
(1100001, NULL, 6, 1.20, '2026-11-03 20:15:20', 'REJECTED', '2026-11-03 20:15:45'),
(1100008, NULL, 1, 6.80, '2026-11-22 18:30:20', 'REJECTED', '2026-11-22 18:30:35'),
(1100008, NULL, 4, 5.90, '2026-11-22 18:30:50', 'EXPIRED',  '2026-11-22 18:31:20'),
(NULL, 1200003, 2, 2.40, '2026-11-10 06:00:20', 'REJECTED', '2026-11-10 06:00:50'),
(NULL, 1200007, 3, 8.20, '2026-11-24 23:50:20', 'EXPIRED',  '2026-11-24 23:50:50'),
(NULL, 1200007, 2, 9.10, '2026-11-24 23:51:00', 'EXPIRED',  '2026-11-24 23:51:30'),
(NULL, 1200010, 2, 1.70, '2026-12-10 07:15:15', 'REJECTED', '2026-12-10 07:15:30');

-- the accepted offer of every assigned job
INSERT INTO dispatch_offer (order_id, driver_id, distance_to_pickup_km, offered_at, response, responded_at)
SELECT order_id, driver_id, ROUND(0.40 + MOD(order_id, 7) * 0.35, 2),
       accepted_time - INTERVAL 30 SECOND, 'ACCEPTED', accepted_time
FROM   food_order WHERE driver_id IS NOT NULL ORDER BY order_id;

INSERT INTO dispatch_offer (ride_id, driver_id, distance_to_pickup_km, offered_at, response, responded_at)
SELECT ride_id, driver_id, ROUND(0.60 + MOD(ride_id, 5) * 0.45, 2),
       accepted_time - INTERVAL 30 SECOND, 'ACCEPTED', accepted_time
FROM   ride_booking WHERE driver_id IS NOT NULL ORDER BY ride_id;

-- ---------- ratings (Site A) ----------
INSERT INTO rating (order_id, ride_id, driver_score, merchant_score, comment) VALUES
(1100001, NULL, 5, 5, 'Pizza masih panas, rider laju!'),
(1100002, NULL, 4, 5, NULL),
(1100003, NULL, 5, 4, 'Kopi sedap, roti bakar rangup'),
(1100004, NULL, 5, 4, NULL),
(1100005, NULL, 4, 5, 'Kluang toast terbaik'),
(1100006, NULL, 5, 3, 'Claypot agak sejuk bila sampai'),
(1100008, NULL, 3, 4, 'Jauh, sampai lambat sikit'),
(1100009, NULL, 5, 5, NULL),
(1100010, NULL, 4, 4, NULL),
(1100011, NULL, 5, 5, 'Pak Long memang padu'),
(1100012, NULL, 5, 4, NULL),
(1100014, NULL, 4, 5, NULL),
(NULL, 1200001, 5, NULL, 'Driver peramah'),
(NULL, 1200002, 4, NULL, NULL),
(NULL, 1200003, 5, NULL, 'Awal pagi pun sampai on time'),
(NULL, 1200005, 3, NULL, 'Aircond kurang sejuk'),
(NULL, 1200006, 4, NULL, NULL),
(NULL, 1200009, 5, NULL, 'Kereta besar, selesa untuk family'),
(NULL, 1200010, 5, NULL, NULL);

UPDATE rating r JOIN food_order   o ON o.order_id = r.order_id SET r.rated_at = o.delivered_time + INTERVAL 15 MINUTE;
UPDATE rating r JOIN ride_booking b ON b.ride_id  = r.ride_id  SET r.rated_at = b.dropoff_time   + INTERVAL 10 MINUTE;

-- ---------- derived statistics (Site A) ----------
UPDATE driver_ops d
LEFT JOIN (
    SELECT driver_id, COUNT(*) AS jobs FROM (
              SELECT driver_id FROM food_order   WHERE status = 'DELIVERED'
    UNION ALL SELECT driver_id FROM ride_booking WHERE status = 'COMPLETED') j
    GROUP BY driver_id) t ON t.driver_id = d.driver_id
LEFT JOIN (
    SELECT driver_id, AVG(driver_score) AS avg_score FROM (
              SELECT o.driver_id, r.driver_score FROM rating r JOIN food_order   o ON o.order_id = r.order_id
    UNION ALL SELECT b.driver_id, r.driver_score FROM rating r JOIN ride_booking b ON b.ride_id  = r.ride_id) s
    GROUP BY driver_id) a ON a.driver_id = d.driver_id
LEFT JOIN (
    SELECT driver_id, 100 * SUM(response = 'ACCEPTED') / COUNT(*) AS rate
    FROM dispatch_offer GROUP BY driver_id) c ON c.driver_id = d.driver_id
SET d.total_jobs      = COALESCE(t.jobs, 0),
    d.rating_avg      = COALESCE(ROUND(a.avg_score, 2), 5.00),
    d.acceptance_rate = COALESCE(ROUND(c.rate, 2), 100.00);

UPDATE merchant m
JOIN (SELECT o.merchant_id, ROUND(AVG(r.merchant_score), 2) AS avg_score
      FROM rating r JOIN food_order o ON o.order_id = r.order_id
      WHERE r.merchant_score IS NOT NULL GROUP BY o.merchant_id) x ON x.merchant_id = m.merchant_id
SET m.rating_avg = x.avg_score;


-- =====================================================================
-- SITE B : Klang Valley fragments
-- =====================================================================
USE grab_site_b;

INSERT INTO zone (zone_id, region_id, zone_name, postcode, latitude, longitude, surge_multiplier) VALUES
(201, 'KLV', 'Bangsar',              '59100', 3.130800, 101.670800, 1.50),
(202, 'KLV', 'Petaling Jaya (SS2)',  '47300', 3.118300, 101.622500, 1.30),
(203, 'KLV', 'Subang Jaya',          '47500', 3.049800, 101.585800, 1.00),
(204, 'KLV', 'Cheras',               '56100', 3.086700, 101.743800, 1.20),
(205, 'KLV', 'Shah Alam',            '40000', 3.073800, 101.518300, 1.00),
(206, 'KLV', 'Bukit Bintang',        '55100', 3.146700, 101.711000, 1.80);

INSERT INTO customer_address (address_id, customer_id, zone_id, label, address_line, latitude, longitude, is_default) VALUES
(20001, 11, 201, 'HOME',  'No. 7, Jalan Telawi 2, Bangsar Baru, 59100 Kuala Lumpur',          3.131200, 101.670300, 1),
(20002, 12, 202, 'HOME',  'No. 23, Jalan SS2/24, 47300 Petaling Jaya',                        3.117600, 101.620100, 1),
(20003, 13, 204, 'HOME',  'Blok C-5-2, Pangsapuri Cheras Indah, 56100 Cheras',                3.085100, 101.746600, 1),
(20004, 14, 205, 'HOME',  'No. 11, Jalan Plumbum 7/102, Seksyen 7, 40000 Shah Alam',          3.072900, 101.497100, 1),
(20005, 15, 203, 'HOME',  'No. 30, Jalan SS15/4, 47500 Subang Jaya',                          3.076500, 101.588900, 1),
(20006, 16, 204, 'HOME',  'No. 5, Jalan Cheras Hartamas 2, 56100 Cheras',                     3.088900, 101.742900, 1),
(20007, 17, 202, 'HOME',  'No. 18, Jalan SS2/72, 47300 Petaling Jaya',                        3.119900, 101.624400, 1),
(20008, 18, 206, 'HOME',  'Unit 18-07, Residensi Bukit Bintang, 55100 Kuala Lumpur',          3.147900, 101.712600, 1),
(20009, 19, 205, 'HOME',  'No. 4, Jalan Kristal 7/71, Seksyen 7, 40000 Shah Alam',            3.074800, 101.495500, 1),
(20010, 20, 201, 'HOME',  'No. 52, Jalan Maarof, 59100 Bangsar',                              3.133600, 101.668200, 1),
(20011,  1, 203, 'OTHER', 'Internship hostel, No. 1, Persiaran Kewajipan, USJ 1, 47600 Subang Jaya', 3.057300, 101.590800, 0),
(20012, 11, 206, 'WORK',  'Level 15, Menara Bintang, Jalan Sultan Ismail, 50250 Kuala Lumpur', 3.151300, 101.708100, 0);

INSERT INTO merchant (merchant_id, zone_id, merchant_name, cuisine, phone, address_line, latitude, longitude,
                      open_time, close_time, is_open, commission_rate, joined_date) VALUES
(2001, 201, 'Nasi Lemak Bangsar Corner',  'Malay',   '0123317788', 'No. 15, Jalan Telawi 3, Bangsar Baru, 59100 Kuala Lumpur',      3.131900, 101.671400, '06:30:00', '23:00:00', 1, 0.30, '2023-08-01'),
(2002, 202, 'Dim Sum Garden SS2',         'Chinese', '0162290341', 'No. 88, Jalan SS2/67, 47300 Petaling Jaya',                     3.119100, 101.620900, '07:00:00', '15:00:00', 1, 0.30, '2024-01-12'),
(2003, 204, 'Banana Leaf Cheras',         'Indian',  '0192281174', 'No. 12, Jalan Cheras Hartamas, 56100 Cheras',                   3.087600, 101.745000, '10:30:00', '22:00:00', 1, 0.28, '2023-11-03'),
(2004, 203, 'Smash Burger Bros Subang',   'Western', '0173380922', 'No. 5, Jalan SS15/4D, 47500 Subang Jaya',                       3.077200, 101.587800, '12:00:00', '23:30:00', 1, 0.32, '2025-03-20'),
(2005, 205, 'Shah Alam Seafood Tomyam',   'Thai',    '0133319087', 'No. 21, Jalan Plumbum N7/N, Seksyen 7, 40000 Shah Alam',        3.074200, 101.497700, '11:00:00', '23:00:00', 1, 0.28, '2024-06-15'),
(2006, 206, 'Bukit Bintang Satay House',  'Malay',   '0129983321', 'No. 9, Jalan Alor, 50200 Kuala Lumpur',                         3.145500, 101.708700, '11:00:00', '23:59:00', 1, 0.30, '2022-12-01'),
(2007, 201, 'Kopi & Kaya Bangsar',        'Cafe',    '0182271145', 'No. 31, Jalan Telawi 5, Bangsar Baru, 59100 Kuala Lumpur',      3.130100, 101.670100, '07:30:00', '18:00:00', 1, 0.30, '2024-09-09'),
(2008, 202, 'Mamak 24 Jam SS2',           'Mamak',   '0167743098', 'No. 2, Jalan SS2/75, 47300 Petaling Jaya',                      3.117700, 101.623400, '00:00:00', '23:59:59', 1, 0.25, '2022-05-05'),
(2009, 204, 'Healthy Bowl Cheras',        'Healthy', '0115567321', 'No. 3A, Jalan Cheras Hartamas 1, 56100 Cheras',                 3.088200, 101.744100, '10:00:00', '21:00:00', 1, 0.30, '2025-07-07');

INSERT INTO menu_item (item_id, merchant_id, item_name, category, price, is_available) VALUES
(20001, 2001, 'Nasi Lemak Rendang Ayam',    'Rice',     14.90, 1),
(20002, 2001, 'Nasi Lemak Sambal Sotong',   'Rice',     16.90, 1),
(20003, 2001, 'Kuih Muih Set',              'Dessert',   6.00, 1),
(20004, 2001, 'Teh Tarik',                  'Beverage',  3.50, 1),
(20005, 2002, 'Har Gao',                    'Dim Sum',   9.80, 1),
(20006, 2002, 'Siu Mai',                    'Dim Sum',   8.80, 1),
(20007, 2002, 'Char Siu Pau',               'Dim Sum',   7.50, 1),
(20008, 2002, 'Lo Mai Kai',                 'Dim Sum',   8.50, 1),
(20009, 2003, 'Banana Leaf Rice Set',       'Rice',     13.00, 1),
(20010, 2003, 'Fish Head Curry',            'Curry',    38.00, 1),
(20011, 2003, 'Mutton Varuval',             'Curry',    16.00, 1),
(20012, 2003, 'Mango Lassi',                'Beverage',  7.00, 1),
(20013, 2004, 'Classic Smash Burger',       'Burger',   21.90, 1),
(20014, 2004, 'Double Cheese Smash',        'Burger',   27.90, 1),
(20015, 2004, 'Truffle Fries',              'Side',     13.90, 1),
(20016, 2004, 'Salted Caramel Milkshake',   'Beverage', 12.90, 1),
(20017, 2005, 'Tomyam Seafood',             'Soup',     18.00, 1),
(20018, 2005, 'Paprik Ayam',                'Dish',     12.00, 1),
(20019, 2005, 'Kailan Ikan Masin',          'Vegetable',10.00, 1),
(20020, 2005, 'Nasi Putih',                 'Rice',      1.50, 1),
(20021, 2006, 'Satay Ayam (10 cucuk)',      'Satay',    15.00, 1),
(20022, 2006, 'Satay Daging (10 cucuk)',    'Satay',    18.00, 1),
(20023, 2006, 'Nasi Impit',                 'Side',      2.50, 1),
(20024, 2006, 'Air Tebu',                   'Beverage',  4.50, 1),
(20025, 2007, 'Kaya Butter Toast',          'Bread',     6.50, 1),
(20026, 2007, 'Iced White Coffee',          'Beverage',  7.90, 1),
(20027, 2007, 'Nasi Lemak Mini',            'Rice',      8.50, 0),
(20028, 2007, 'Matcha Latte',               'Beverage', 13.90, 1),
(20029, 2008, 'Roti Telur Bawang',          'Bread',     4.00, 1),
(20030, 2008, 'Nasi Kandar Ayam',           'Rice',     12.50, 1),
(20031, 2008, 'Maggi Goreng Double',        'Noodles',   9.00, 1),
(20032, 2008, 'Teh O Ais Limau',            'Beverage',  3.80, 1),
(20033, 2009, 'Salmon Poke Bowl',           'Bowl',     26.90, 1),
(20034, 2009, 'Chicken Quinoa Bowl',        'Bowl',     21.90, 1),
(20035, 2009, 'Green Smoothie',             'Beverage', 12.90, 1);

INSERT INTO driver_ops (driver_id, home_zone_id, current_zone_id, availability, current_lat, current_lng, last_ping) VALUES
( 9, 201, 204,  'ON_JOB',    3.087900, 101.744800, '2026-12-16 20:29:20'),
(10, 203, 203,  'AVAILABLE', 3.051200, 101.586400, '2026-12-16 20:28:10'),
(11, 204, 204,  'AVAILABLE', 3.086100, 101.742200, '2026-12-16 20:27:00'),
(12, 202, NULL, 'OFFLINE',   NULL,     NULL,       '2026-12-15 23:40:00'),
(13, 206, 206,  'AVAILABLE', 3.146100, 101.710300, '2026-12-16 20:29:00'),
(14, 202, 202,  'ON_JOB',    3.101100, 101.607700, '2026-12-16 20:29:40'),
(15, 204, 202,  'ON_JOB',    3.118900, 101.623000, '2026-12-16 20:28:50'),
(16, 205, 205,  'AVAILABLE', 3.073100, 101.519900, '2026-12-16 20:25:30');

INSERT INTO vehicle (vehicle_id, driver_id, vehicle_type_id, plate_no, make_model, colour, manufacture_year) VALUES
(2001,  9, 1, 'WVE 3381', 'Honda Wave 125',         'Black',  2020),
(2002, 10, 2, 'VFA 2231', 'Perodua Myvi 1.5',       'White',  2022),
(2003, 11, 2, 'BMK 5521', 'Proton Persona 1.6',     'Silver', 2019),
(2004, 12, 1, 'WYD 7702', 'Yamaha Y16ZR',           'Yellow', 2023),
(2005, 13, 4, 'VBN 9900', 'Honda Accord 1.5 Turbo', 'Black',  2023),
(2006, 14, 2, 'BQJ 4410', 'Perodua Bezza 1.3',      'Blue',   2021),
(2007, 15, 1, 'VGH 1124', 'Modenas Kriss 110',      'Red',    2024),
(2008, 16, 3, 'WPK 6672', 'Toyota Innova 2.0',      'White',  2020);

INSERT INTO food_order (order_id, customer_id, merchant_id, address_id, driver_id, order_time, distance_km,
                        promo_code, payment_method, status, accepted_time, picked_up_time, delivered_time, cancel_reason) VALUES
(2100001, 11, 2001, 20001,    9, '2026-11-01 08:00:00', 0.60, NULL,          'EWALLET', 'DELIVERED', '2026-11-01 08:01:00', '2026-11-01 08:15:00', '2026-11-01 08:21:00', NULL),
(2100002, 12, 2002, 20002,   12, '2026-11-04 11:30:00', 0.50, 'NEWUSER',     'CARD',    'DELIVERED', '2026-11-04 11:31:00', '2026-11-04 11:50:00', '2026-11-04 11:56:00', NULL),
(2100003, 13, 2003, 20003,   15, '2026-11-07 13:00:00', 2.40, NULL,          'CASH',    'DELIVERED', '2026-11-07 13:02:00', '2026-11-07 13:20:00', '2026-11-07 13:33:00', NULL),
(2100004, 14, 2005, 20004,   10, '2026-11-09 20:30:00', 1.90, NULL,          'EWALLET', 'DELIVERED', '2026-11-09 20:31:00', '2026-11-09 20:52:00', '2026-11-09 21:03:00', NULL),
(2100005, 15, 2004, 20005,   14, '2026-11-11 21:00:00', 2.20, 'MAKANJIMAT',  'CARD',    'DELIVERED', '2026-11-11 21:01:00', '2026-11-11 21:22:00', '2026-11-11 21:34:00', NULL),
(2100006, 16, 2009, 20006,   15, '2026-11-13 12:15:00', 1.70, NULL,          'EWALLET', 'DELIVERED', '2026-11-13 12:16:00', '2026-11-13 12:33:00', '2026-11-13 12:43:00', NULL),
(2100007, 17, 2008, 20007,   12, '2026-11-16 02:30:00', 0.40, NULL,          'CASH',    'DELIVERED', '2026-11-16 02:31:00', '2026-11-16 02:45:00', '2026-11-16 02:50:00', NULL),
(2100008, 18, 2006, 20008,   11, '2026-11-19 19:45:00', 0.90, 'MAKANJIMAT',  'EWALLET', 'DELIVERED', '2026-11-19 19:47:00', '2026-11-19 20:05:00', '2026-11-19 20:12:00', NULL),
(2100009, 19, 2005, 20009,   10, '2026-11-22 13:10:00', 0.70, NULL,          'CARD',    'DELIVERED', '2026-11-22 13:11:00', '2026-11-22 13:28:00', '2026-11-22 13:34:00', NULL),
(2100010, 20, 2007, 20010,    9, '2026-11-24 09:00:00', 0.80, NULL,          'EWALLET', 'DELIVERED', '2026-11-24 09:01:00', '2026-11-24 09:13:00', '2026-11-24 09:19:00', NULL),
(2100011, 11, 2006, 20012,   14, '2026-11-26 12:30:00', 0.60, NULL,          'EWALLET', 'CANCELLED', '2026-11-26 12:31:00', NULL, NULL, 'Driver could not reach merchant - road closure'),
(2100012,  1, 2004, 20011,   14, '2026-11-30 20:00:00', 0.50, 'UTHMSTUDENT', 'EWALLET', 'DELIVERED', '2026-11-30 20:01:00', '2026-11-30 20:22:00', '2026-11-30 20:28:00', NULL),
(2100013, 12, 2002, 20002,   12, '2026-12-03 10:30:00', 0.50, 'YEAREND15',   'EWALLET', 'DELIVERED', '2026-12-03 10:31:00', '2026-12-03 10:49:00', '2026-12-03 10:55:00', NULL),
(2100014, 13, 2003, 20003,   15, '2026-12-06 19:30:00', 2.40, NULL,          'CARD',    'DELIVERED', '2026-12-06 19:31:00', '2026-12-06 19:55:00', '2026-12-06 20:08:00', NULL),
(2100015, 15, 2004, 20005,   10, '2026-12-08 21:15:00', 2.20, 'YEAREND15',   'EWALLET', 'DELIVERED', '2026-12-08 21:16:00', '2026-12-08 21:38:00', '2026-12-08 21:50:00', NULL),
(2100016, 18, 2006, 20008,   11, '2026-12-11 20:00:00', 0.90, NULL,          'CASH',    'DELIVERED', '2026-12-11 20:01:00', '2026-12-11 20:18:00', '2026-12-11 20:25:00', NULL),
(2100017, 20, 2001, 20010, NULL, '2026-12-16 20:15:00', 0.40, NULL,          'EWALLET', 'PLACED',    NULL, NULL, NULL, NULL),
(2100018, 16, 2009, 20006,    9, '2026-12-16 19:50:00', 1.70, NULL,          'CARD',    'PREPARING', '2026-12-16 19:51:00', NULL, NULL, NULL),
(2100019, 17, 2008, 20007,   15, '2026-12-16 20:00:00', 0.40, NULL,          'EWALLET', 'PICKED_UP', '2026-12-16 20:01:00', '2026-12-16 20:12:00', NULL, NULL),
(2100020, 14, 2005, 20004,   10, '2026-12-14 13:00:00', 1.90, NULL,          'CARD',    'DELIVERED', '2026-12-14 13:01:00', '2026-12-14 13:20:00', '2026-12-14 13:31:00', NULL);

INSERT INTO order_item (order_id, item_id, quantity, unit_price, special_note)
SELECT v.order_id, v.item_id, v.qty, m.price, v.note
FROM (
          SELECT 2100001 AS order_id, 20001 AS item_id, 1 AS qty, CAST(NULL AS CHAR(150)) AS note
UNION ALL SELECT 2100001, 20004, 1, NULL
UNION ALL SELECT 2100002, 20005, 2, NULL
UNION ALL SELECT 2100002, 20006, 2, NULL
UNION ALL SELECT 2100002, 20007, 1, NULL
UNION ALL SELECT 2100003, 20009, 2, 'Extra papadom'
UNION ALL SELECT 2100003, 20012, 2, NULL
UNION ALL SELECT 2100004, 20017, 1, 'Pedas sederhana'
UNION ALL SELECT 2100004, 20018, 1, NULL
UNION ALL SELECT 2100004, 20020, 3, NULL
UNION ALL SELECT 2100005, 20013, 1, 'No pickles'
UNION ALL SELECT 2100005, 20015, 1, NULL
UNION ALL SELECT 2100006, 20033, 1, NULL
UNION ALL SELECT 2100006, 20035, 1, NULL
UNION ALL SELECT 2100007, 20029, 2, NULL
UNION ALL SELECT 2100007, 20031, 1, NULL
UNION ALL SELECT 2100007, 20032, 2, NULL
UNION ALL SELECT 2100008, 20021, 1, NULL
UNION ALL SELECT 2100008, 20022, 1, NULL
UNION ALL SELECT 2100008, 20023, 2, 'Kuah kacang lebih'
UNION ALL SELECT 2100009, 20017, 1, NULL
UNION ALL SELECT 2100009, 20019, 1, NULL
UNION ALL SELECT 2100009, 20020, 2, NULL
UNION ALL SELECT 2100010, 20025, 2, NULL
UNION ALL SELECT 2100010, 20026, 2, 'Less ice'
UNION ALL SELECT 2100011, 20021, 2, NULL
UNION ALL SELECT 2100012, 20014, 1, NULL
UNION ALL SELECT 2100012, 20016, 1, NULL
UNION ALL SELECT 2100013, 20005, 3, NULL
UNION ALL SELECT 2100013, 20008, 2, NULL
UNION ALL SELECT 2100014, 20010, 1, NULL
UNION ALL SELECT 2100014, 20009, 3, NULL
UNION ALL SELECT 2100015, 20014, 2, NULL
UNION ALL SELECT 2100015, 20015, 2, NULL
UNION ALL SELECT 2100015, 20016, 2, NULL
UNION ALL SELECT 2100016, 20021, 2, NULL
UNION ALL SELECT 2100016, 20024, 2, NULL
UNION ALL SELECT 2100017, 20002, 1, NULL
UNION ALL SELECT 2100017, 20004, 1, NULL
UNION ALL SELECT 2100018, 20033, 1, 'No sesame'
UNION ALL SELECT 2100018, 20034, 1, NULL
UNION ALL SELECT 2100019, 20030, 1, NULL
UNION ALL SELECT 2100019, 20032, 1, NULL
UNION ALL SELECT 2100020, 20018, 2, NULL
UNION ALL SELECT 2100020, 20020, 2, NULL
) v
JOIN menu_item m ON m.item_id = v.item_id;

INSERT INTO ride_booking (ride_id, customer_id, driver_id, vehicle_type_id, pickup_zone_id, dropoff_zone_id,
                          pickup_address, dropoff_address, distance_km, duration_min, surge_multiplier,
                          promo_code, payment_method, status, request_time, accepted_time, pickup_time, dropoff_time, cancel_reason) VALUES
(2200001, 11,   10, 2, 201, 206, 'Jalan Telawi 2, Bangsar Baru',     'Pavilion Kuala Lumpur, Bukit Bintang',      5.80, 18, 1.50, NULL,        'EWALLET', 'COMPLETED',   '2026-11-02 18:30:00', '2026-11-02 18:31:00', '2026-11-02 18:38:00', '2026-11-02 18:56:00', NULL),
(2200002, 12,   11, 2, 202, 203, 'Jalan SS2/24, Petaling Jaya',      'Sunway Pyramid, Bandar Sunway',             7.50, 20, 1.30, 'RIDE20',    'EWALLET', 'COMPLETED',   '2026-11-05 10:15:00', '2026-11-05 10:16:00', '2026-11-05 10:22:00', '2026-11-05 10:42:00', NULL),
(2200003, 13,   13, 4, 204, 206, 'Pangsapuri Cheras Indah, Cheras',  'Suria KLCC, Kuala Lumpur',                  9.20, 28, 1.20, NULL,        'CARD',    'COMPLETED',   '2026-11-08 19:00:00', '2026-11-08 19:01:00', '2026-11-08 19:09:00', '2026-11-08 19:37:00', NULL),
(2200004, 14,   16, 3, 205, 203, 'Seksyen 7, Shah Alam',             'Lapangan Terbang Sultan Abdul Aziz Shah',  14.00, 25, 1.00, NULL,        'CARD',    'COMPLETED',   '2026-11-10 06:30:00', '2026-11-10 06:31:00', '2026-11-10 06:40:00', '2026-11-10 07:05:00', NULL),
(2200005, 15,   14, 2, 203, 201, 'Jalan SS15/4, Subang Jaya',        'Bangsar South, Kuala Lumpur',              16.50, 30, 1.00, NULL,        'EWALLET', 'COMPLETED',   '2026-11-12 08:00:00', '2026-11-12 08:01:00', '2026-11-12 08:09:00', '2026-11-12 08:39:00', NULL),
(2200006, 16, NULL, 2, 204, 204, 'Jalan Cheras Hartamas 2',          'Stesen MRT Taman Connaught',                3.00,  8, 1.20, NULL,        'CASH',    'CANCELLED',   '2026-11-15 22:10:00', NULL, NULL, NULL, 'Customer cancelled before driver assigned'),
(2200007, 17,   10, 2, 202, 206, 'Jalan SS2/72, Petaling Jaya',      'Jalan Alor, Bukit Bintang',                12.00, 32, 1.30, 'RIDE20',    'EWALLET', 'COMPLETED',   '2026-11-18 21:30:00', '2026-11-18 21:31:00', '2026-11-18 21:38:00', '2026-11-18 22:10:00', NULL),
(2200008, 18,   13, 4, 206, 201, 'Residensi Bukit Bintang',          'Jalan Maarof, Bangsar',                     6.50, 20, 1.80, NULL,        'CARD',    'COMPLETED',   '2026-11-21 23:00:00', '2026-11-21 23:01:00', '2026-11-21 23:08:00', '2026-11-21 23:28:00', NULL),
(2200009, 19,   11, 2, 205, 202, 'Seksyen 7, Shah Alam',             'Jalan SS2/24, Petaling Jaya',              18.00, 28, 1.00, NULL,        'CASH',    'COMPLETED',   '2026-11-25 09:00:00', '2026-11-25 09:01:00', '2026-11-25 09:10:00', '2026-11-25 09:38:00', NULL),
(2200010, 20,   14, 2, 201, 204, 'Jalan Maarof, Bangsar',            'Cheras Leisure Mall',                       7.00, 20, 1.50, 'YEAREND15', 'EWALLET', 'COMPLETED',   '2026-12-03 18:00:00', '2026-12-03 18:01:00', '2026-12-03 18:08:00', '2026-12-03 18:28:00', NULL),
(2200011,  1,   10, 2, 203, 206, 'USJ 1, Subang Jaya',               'Jalan Bukit Bintang, Kuala Lumpur',        20.00, 40, 1.00, 'RIDE20',    'EWALLET', 'COMPLETED',   '2026-12-05 08:00:00', '2026-12-05 08:01:00', '2026-12-05 08:09:00', '2026-12-05 08:49:00', NULL),
(2200012, 11,   16, 3, 201, 205, 'Jalan Telawi 2, Bangsar Baru',     'i-City, Shah Alam',                        22.00, 35, 1.50, NULL,        'CARD',    'COMPLETED',   '2026-12-09 17:00:00', '2026-12-09 17:01:00', '2026-12-09 17:10:00', '2026-12-09 17:45:00', NULL),
(2200013, 13,   11, 2, 204, 201, 'Pangsapuri Cheras Indah, Cheras',  'Mid Valley Megamall',                      10.50, 25, 1.20, NULL,        'EWALLET', 'COMPLETED',   '2026-12-13 08:30:00', '2026-12-13 08:31:00', '2026-12-13 08:39:00', '2026-12-13 09:04:00', NULL),
(2200014, 12,   14, 2, 202, 203, 'Jalan SS2/24, Petaling Jaya',      'Sunway Pyramid, Bandar Sunway',             7.50, 20, 1.30, NULL,        'EWALLET', 'IN_PROGRESS', '2026-12-16 20:00:00', '2026-12-16 20:01:00', '2026-12-16 20:06:00', NULL, NULL),
(2200015, 19, NULL, 4, 205, 206, 'Seksyen 7, Shah Alam',             'Jalan Bukit Bintang, Kuala Lumpur',        26.00, 40, 1.00, NULL,        'CARD',    'REQUESTED',   '2026-12-16 20:25:00', NULL, NULL, NULL, NULL);

-- ---------- calculated amounts (Site B) ----------
UPDATE food_order o
JOIN  (SELECT order_id, SUM(line_total) AS s FROM order_item GROUP BY order_id) x ON x.order_id = o.order_id
SET   o.subtotal = x.s;

UPDATE food_order o
JOIN  merchant  m ON m.merchant_id = o.merchant_id
JOIN  zone      z ON z.zone_id     = m.zone_id
JOIN  fare_rate f ON f.region_id   = z.region_id AND f.vehicle_type_id = 1
SET   o.delivery_fee = GREATEST(f.min_fare, ROUND((f.base_fare + f.per_km * o.distance_km) * z.surge_multiplier, 2));

UPDATE food_order o
JOIN  promo p ON p.promo_code = o.promo_code
SET   o.discount_amount = CASE
          WHEN o.subtotal < p.min_spend     THEN 0
          WHEN p.discount_type = 'FIXED'    THEN LEAST(p.discount_value, o.subtotal)
          ELSE LEAST(ROUND(o.subtotal * p.discount_value / 100, 2), COALESCE(p.max_discount, o.subtotal))
      END;

UPDATE ride_booking r
JOIN  zone      z ON z.zone_id   = r.pickup_zone_id
JOIN  fare_rate f ON f.region_id = z.region_id AND f.vehicle_type_id = r.vehicle_type_id
SET   r.fare_amount = GREATEST(f.min_fare,
          ROUND((f.base_fare + f.per_km * r.distance_km + f.per_min * r.duration_min) * r.surge_multiplier, 2));

UPDATE ride_booking r
JOIN  promo p ON p.promo_code = r.promo_code
SET   r.discount_amount = CASE
          WHEN r.fare_amount < p.min_spend  THEN 0
          WHEN p.discount_type = 'FIXED'    THEN LEAST(p.discount_value, r.fare_amount)
          ELSE LEAST(ROUND(r.fare_amount * p.discount_value / 100, 2), COALESCE(p.max_discount, r.fare_amount))
      END;

-- ---------- dispatch offers (Site B) ----------
INSERT INTO dispatch_offer (order_id, ride_id, driver_id, distance_to_pickup_km, offered_at, response, responded_at) VALUES
(2100003, NULL,  9, 4.10, '2026-11-07 13:00:20', 'REJECTED', '2026-11-07 13:00:40'),
(2100003, NULL, 12, 3.60, '2026-11-07 13:01:00', 'EXPIRED',  '2026-11-07 13:01:30'),
(2100011, NULL, 12, 2.20, '2026-11-26 12:30:20', 'EXPIRED',  '2026-11-26 12:30:50'),
(NULL, 2200005, 10, 0.90, '2026-11-12 08:00:15', 'REJECTED', '2026-11-12 08:00:40'),
(NULL, 2200006, 11, 1.80, '2026-11-15 22:10:20', 'EXPIRED',  '2026-11-15 22:10:50'),
(NULL, 2200009, 14, 7.40, '2026-11-25 09:00:15', 'REJECTED', '2026-11-25 09:00:30'),
(NULL, 2200013, 14, 3.30, '2026-12-13 08:30:10', 'REJECTED', '2026-12-13 08:30:25');

INSERT INTO dispatch_offer (order_id, driver_id, distance_to_pickup_km, offered_at, response, responded_at)
SELECT order_id, driver_id, ROUND(0.40 + MOD(order_id, 7) * 0.35, 2),
       accepted_time - INTERVAL 30 SECOND, 'ACCEPTED', accepted_time
FROM   food_order WHERE driver_id IS NOT NULL ORDER BY order_id;

INSERT INTO dispatch_offer (ride_id, driver_id, distance_to_pickup_km, offered_at, response, responded_at)
SELECT ride_id, driver_id, ROUND(0.60 + MOD(ride_id, 5) * 0.45, 2),
       accepted_time - INTERVAL 30 SECOND, 'ACCEPTED', accepted_time
FROM   ride_booking WHERE driver_id IS NOT NULL ORDER BY ride_id;

-- ---------- ratings (Site B) ----------
INSERT INTO rating (order_id, ride_id, driver_score, merchant_score, comment) VALUES
(2100001, NULL, 5, 4, NULL),
(2100002, NULL, 5, 5, 'Har gao very fresh!'),
(2100003, NULL, 4, 5, 'Authentic banana leaf'),
(2100004, NULL, 5, 4, NULL),
(2100005, NULL, 4, 5, 'Best smash burger in Subang'),
(2100006, NULL, 5, 4, NULL),
(2100007, NULL, 5, 3, 'Maggi terlebih masin'),
(2100008, NULL, 4, 5, NULL),
(2100010, NULL, 5, 5, NULL),
(2100012, NULL, 5, 5, 'Burger masih panas'),
(2100013, NULL, 4, 4, NULL),
(2100015, NULL, 5, 5, NULL),
(2100016, NULL, 3, 4, 'Rider went to the wrong block first'),
(NULL, 2200001, 4, NULL, NULL),
(NULL, 2200002, 5, NULL, NULL),
(NULL, 2200003, 5, NULL, 'Premium memang selesa'),
(NULL, 2200004, 5, NULL, 'Reached the airport early'),
(NULL, 2200005, 4, NULL, NULL),
(NULL, 2200007, 2, NULL, 'Driver drove too fast'),
(NULL, 2200008, 5, NULL, NULL),
(NULL, 2200009, 4, NULL, NULL),
(NULL, 2200011, 5, NULL, NULL),
(NULL, 2200012, 4, NULL, NULL);

UPDATE rating r JOIN food_order   o ON o.order_id = r.order_id SET r.rated_at = o.delivered_time + INTERVAL 15 MINUTE;
UPDATE rating r JOIN ride_booking b ON b.ride_id  = r.ride_id  SET r.rated_at = b.dropoff_time   + INTERVAL 10 MINUTE;

-- ---------- derived statistics (Site B) ----------
UPDATE driver_ops d
LEFT JOIN (
    SELECT driver_id, COUNT(*) AS jobs FROM (
              SELECT driver_id FROM food_order   WHERE status = 'DELIVERED'
    UNION ALL SELECT driver_id FROM ride_booking WHERE status = 'COMPLETED') j
    GROUP BY driver_id) t ON t.driver_id = d.driver_id
LEFT JOIN (
    SELECT driver_id, AVG(driver_score) AS avg_score FROM (
              SELECT o.driver_id, r.driver_score FROM rating r JOIN food_order   o ON o.order_id = r.order_id
    UNION ALL SELECT b.driver_id, r.driver_score FROM rating r JOIN ride_booking b ON b.ride_id  = r.ride_id) s
    GROUP BY driver_id) a ON a.driver_id = d.driver_id
LEFT JOIN (
    SELECT driver_id, 100 * SUM(response = 'ACCEPTED') / COUNT(*) AS rate
    FROM dispatch_offer GROUP BY driver_id) c ON c.driver_id = d.driver_id
SET d.total_jobs      = COALESCE(t.jobs, 0),
    d.rating_avg      = COALESCE(ROUND(a.avg_score, 2), 5.00),
    d.acceptance_rate = COALESCE(ROUND(c.rate, 2), 100.00);

UPDATE merchant m
JOIN (SELECT o.merchant_id, ROUND(AVG(r.merchant_score), 2) AS avg_score
      FROM rating r JOIN food_order o ON o.order_id = r.order_id
      WHERE r.merchant_score IS NOT NULL GROUP BY o.merchant_id) x ON x.merchant_id = m.merchant_id
SET m.rating_avg = x.avg_score;


-- =====================================================================
-- SITE C (HQ) : centralised payments for both regions
-- ---------------------------------------------------------------------
-- Food  : CARD / EWALLET are charged when the order is placed
--         (REFUNDED if the order was cancelled); CASH is collected on
--         delivery (PENDING while the order is still on the way).
-- Rides : charged when the ride is completed (PENDING while on trip).
-- =====================================================================
USE grab_hq;

INSERT INTO payment (job_type, job_id, customer_id, amount, method, status, txn_ref, created_at, paid_at)
SELECT 'FOOD', o.order_id, o.customer_id, o.total_amount, o.payment_method,
       CASE WHEN o.status = 'CANCELLED'       THEN 'REFUNDED'
            WHEN o.payment_method <> 'CASH'   THEN 'SUCCESS'
            WHEN o.status = 'DELIVERED'       THEN 'SUCCESS'
            ELSE 'PENDING' END,
       CONCAT('TXN-F', o.order_id),
       o.order_time,
       CASE WHEN o.payment_method <> 'CASH'   THEN o.order_time
            WHEN o.status = 'DELIVERED'       THEN o.delivered_time END
FROM (SELECT * FROM grab_site_a.food_order UNION ALL SELECT * FROM grab_site_b.food_order) o
WHERE NOT (o.payment_method = 'CASH' AND o.status = 'CANCELLED')
ORDER BY o.order_id;

-- a declined card attempt before the successful one (order 2100014)
INSERT INTO payment (job_type, job_id, customer_id, amount, method, status, txn_ref, created_at, paid_at)
SELECT 'FOOD', order_id, customer_id, total_amount, 'CARD', 'FAILED', CONCAT('TXN-F', order_id, '-D1'),
       order_time - INTERVAL 1 MINUTE, NULL
FROM grab_site_b.food_order WHERE order_id = 2100014;

INSERT INTO payment (job_type, job_id, customer_id, amount, method, status, txn_ref, created_at, paid_at)
SELECT 'RIDE', r.ride_id, r.customer_id, r.total_amount, r.payment_method,
       CASE WHEN r.status = 'COMPLETED' THEN 'SUCCESS' ELSE 'PENDING' END,
       CONCAT('TXN-R', r.ride_id),
       r.request_time,
       r.dropoff_time
FROM (SELECT * FROM grab_site_a.ride_booking UNION ALL SELECT * FROM grab_site_b.ride_booking) r
WHERE r.status IN ('ACCEPTED','ARRIVED','IN_PROGRESS','COMPLETED')
ORDER BY r.ride_id;

