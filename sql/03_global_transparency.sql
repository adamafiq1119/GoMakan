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
