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
