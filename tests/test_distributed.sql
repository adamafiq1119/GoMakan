-- =====================================================================
-- AUTOMATED TESTS : fragmentation, transparency, replication,
--                   integrity constraints and data consistency
-- ---------------------------------------------------------------------
-- How to use : run grab_full_script.sql first, then run this whole file
--              (MySQL Workbench: open it and press Ctrl+Shift+Enter).
-- Output     : one result grid, one row per test, PASS or FAIL,
--              plus a summary grid. Screenshot both for the report.
-- Safe       : every change a test makes is rolled back, or repaired
--              with sp_resync_replicas, so the sample data stays the
--              same. Only grab_hq.replication_log gets 2 RESYNC rows.
-- Results are kept in grab_test.result until the next run.
-- =====================================================================
SET SQL_SAFE_UPDATES = 0;

DROP DATABASE IF EXISTS grab_test;
CREATE DATABASE grab_test;
USE grab_test;

-- MyISAM is not transactional, so a result row written inside a test
-- transaction survives that test's ROLLBACK.
CREATE TABLE result (
    test_no   SMALLINT NOT NULL AUTO_INCREMENT PRIMARY KEY,
    area      VARCHAR(20)  NOT NULL,
    test_name VARCHAR(150) NOT NULL,
    expected  VARCHAR(60)  NOT NULL,
    actual    VARCHAR(255) NULL,
    result    CHAR(4)      NOT NULL
) ENGINE=MyISAM;

DELIMITER $$

-- PASS when the scalar query returns exactly p_expected
CREATE PROCEDURE check_value(IN p_area VARCHAR(20), IN p_name VARCHAR(150),
                             IN p_query TEXT, IN p_expected VARCHAR(60))
BEGIN
    SET @actual = NULL;
    SET @sql = CONCAT('SET @actual = (', p_query, ')');
    PREPARE st FROM @sql; EXECUTE st; DEALLOCATE PREPARE st;
    INSERT INTO result (area, test_name, expected, actual, result)
    VALUES (p_area, p_name, p_expected, COALESCE(CAST(@actual AS CHAR), 'NULL'),
            IF(CAST(@actual AS CHAR) <=> p_expected, 'PASS', 'FAIL'));
END$$

-- PASS when the condition is true; p_detail is shown as "actual"
CREATE PROCEDURE check_true(IN p_area VARCHAR(20), IN p_name VARCHAR(150),
                            IN p_condition TEXT, IN p_detail TEXT)
BEGIN
    SET @ok = NULL, @detail = NULL;
    SET @sql = CONCAT('SET @ok = (', p_condition, ')');
    PREPARE st FROM @sql; EXECUTE st; DEALLOCATE PREPARE st;
    SET @sql = CONCAT('SET @detail = (', p_detail, ')');
    PREPARE st FROM @sql; EXECUTE st; DEALLOCATE PREPARE st;
    INSERT INTO result (area, test_name, expected, actual, result)
    VALUES (p_area, p_name, 'condition holds', COALESCE(@detail, 'NULL'),
            IF(@ok = 1, 'PASS', 'FAIL'));
END$$

-- PASS when the statement is REJECTED with MySQL error p_errno.
-- The statement runs inside a transaction that is always rolled back.
CREATE PROCEDURE expect_error(IN p_area VARCHAR(20), IN p_name VARCHAR(150),
                              IN p_stmt TEXT, IN p_errno INT)
BEGIN
    DECLARE v_errno INT DEFAULT 0;
    DECLARE v_msg   VARCHAR(200) DEFAULT '';
    DECLARE CONTINUE HANDLER FOR SQLEXCEPTION
        GET DIAGNOSTICS CONDITION 1 v_errno = MYSQL_ERRNO, v_msg = MESSAGE_TEXT;

    START TRANSACTION;
    SET @sql = p_stmt;
    PREPARE st FROM @sql;
    EXECUTE st;
    DEALLOCATE PREPARE st;
    ROLLBACK;

    INSERT INTO result (area, test_name, expected, actual, result)
    VALUES (p_area, p_name, CONCAT('rejected, error ', p_errno),
            IF(v_errno = 0, 'ACCEPTED - row was not blocked', CONCAT('error ', v_errno, ': ', v_msg)),
            IF(v_errno = p_errno, 'PASS', 'FAIL'));
END$$

-- One completeness test per horizontally fragmented table, driven by
-- the fragment catalogue
CREATE PROCEDURE test_transparency()
BEGIN
    DECLARE v_done  INT DEFAULT 0;
    DECLARE v_table VARCHAR(40);
    DECLARE cur CURSOR FOR
        SELECT DISTINCT global_table FROM grab_global.fragment_catalog
        WHERE  frag_type IN ('PRIMARY HORIZONTAL', 'DERIVED HORIZONTAL')
        ORDER  BY global_table;
    DECLARE CONTINUE HANDLER FOR NOT FOUND SET v_done = 1;

    OPEN cur;
    read_loop: LOOP
        FETCH cur INTO v_table;
        IF v_done = 1 THEN LEAVE read_loop; END IF;
        CALL check_true('Transparency',
            CONCAT('grab_global.', v_table, ' returns Site A fragment + Site B fragment'),
            CONCAT('(SELECT COUNT(*) FROM grab_global.', v_table, ') = ',
                   '(SELECT COUNT(*) FROM grab_site_a.', v_table, ') + ',
                   '(SELECT COUNT(*) FROM grab_site_b.', v_table, ')'),
            CONCAT('CONCAT((SELECT COUNT(*) FROM grab_global.', v_table, '), '' rows = '', ',
                   '(SELECT COUNT(*) FROM grab_site_a.', v_table, '), '' (A) + '', ',
                   '(SELECT COUNT(*) FROM grab_site_b.', v_table, '), '' (B)'')'));
    END LOOP;
    CLOSE cur;
END$$

CREATE PROCEDURE test_replication()
BEGIN
    -- 1. INSERT / UPDATE / DELETE at HQ reach both replicas -----------
    START TRANSACTION;
    INSERT INTO grab_hq.promo (promo_code, description, service_scope, discount_type,
                               discount_value, valid_from, valid_to)
    VALUES ('TESTPROMO', 'Replication test promo', 'FOOD', 'FIXED', 2.00, '2026-12-01', '2026-12-31');
    CALL check_value('Replication', 'INSERT at HQ is copied to Site A and Site B',
        "SELECT (SELECT COUNT(*) FROM grab_site_a.promo WHERE promo_code = 'TESTPROMO')
              + (SELECT COUNT(*) FROM grab_site_b.promo WHERE promo_code = 'TESTPROMO')", '2');

    UPDATE grab_hq.promo SET discount_value = 3.50 WHERE promo_code = 'TESTPROMO';
    CALL check_value('Replication', 'UPDATE at HQ is copied to both replicas (A / B value)',
        "SELECT CONCAT(a.discount_value, ' / ', b.discount_value)
         FROM grab_site_a.promo a JOIN grab_site_b.promo b USING (promo_code)
         WHERE promo_code = 'TESTPROMO'", '3.50 / 3.50');

    DELETE FROM grab_hq.promo WHERE promo_code = 'TESTPROMO';
    CALL check_value('Replication', 'DELETE at HQ removes the row from both replicas',
        "SELECT (SELECT COUNT(*) FROM grab_site_a.promo WHERE promo_code = 'TESTPROMO')
              + (SELECT COUNT(*) FROM grab_site_b.promo WHERE promo_code = 'TESTPROMO')", '0');

    CALL check_value('Replication', 'Each propagated change is written to replication_log',
        "SELECT GROUP_CONCAT(operation ORDER BY log_id) FROM grab_hq.replication_log
         WHERE table_name = 'promo' AND row_key = 'TESTPROMO'", 'INSERT,UPDATE,DELETE');
    ROLLBACK;

    -- 2. A rollback at HQ also undoes the replicas (same transaction) --
    START TRANSACTION;
    INSERT INTO grab_hq.promo (promo_code, description, service_scope, discount_type,
                               discount_value, valid_from, valid_to)
    VALUES ('TESTPROMO2', 'Rollback test promo', 'FOOD', 'FIXED', 2.00, '2026-12-01', '2026-12-31');
    ROLLBACK;
    CALL check_value('Replication', 'ROLLBACK at HQ also removes the copies at Site A and B',
        "SELECT (SELECT COUNT(*) FROM grab_hq.promo     WHERE promo_code = 'TESTPROMO2')
              + (SELECT COUNT(*) FROM grab_site_a.promo WHERE promo_code = 'TESTPROMO2')
              + (SELECT COUNT(*) FROM grab_site_b.promo WHERE promo_code = 'TESTPROMO2')", '0');

    -- 3. Only the vertical fragment is replicated ----------------------
    START TRANSACTION;
    SELECT COUNT(*) INTO @log_before FROM grab_hq.replication_log;
    UPDATE grab_hq.customer SET wallet_balance = wallet_balance + 5.00 WHERE customer_id = 2;
    CALL check_value('Replication', 'Wallet top-up stays at HQ (no replication log entry)',
        "SELECT COUNT(*) - @log_before FROM grab_hq.replication_log", '0');

    UPDATE grab_hq.customer SET full_name = 'Nur Aisyah Kamal (test)' WHERE customer_id = 2;
    CALL check_value('Replication', 'Name change at HQ reaches customer_contact at Site B',
        "SELECT full_name FROM grab_site_b.customer_contact WHERE customer_id = 2",
        'Nur Aisyah Kamal (test)');
    ROLLBACK;

    -- 4. Atomicity: if one replica cannot apply the change, nothing is
    --    applied anywhere (HQ + both sites)
    START TRANSACTION;
    -- break Site B on purpose: a rogue row that already uses the phone
    INSERT INTO grab_site_b.customer_contact VALUES (999, 'Rogue Row', '0199999999', 'ACTIVE');
    SET @err = 0;
    BEGIN
        DECLARE CONTINUE HANDLER FOR SQLEXCEPTION
            GET DIAGNOSTICS CONDITION 1 @err = MYSQL_ERRNO;
        INSERT INTO grab_hq.customer (full_name, phone, email, password_hash, home_region_id)
        VALUES ('Atomicity Test', '0199999999', 'atomicity.test@gmail.com', SHA2('x', 256), 'JHR');
    END;
    CALL check_value('Replication', 'Replica failure cancels the HQ insert too (error | rows at HQ | rows at A)',
        "SELECT CONCAT(@err, ' | ',
                (SELECT COUNT(*) FROM grab_hq.customer          WHERE email = 'atomicity.test@gmail.com'), ' | ',
                (SELECT COUNT(*) FROM grab_site_a.customer_contact WHERE phone = '0199999999'))",
        '1062 | 0 | 0');
    ROLLBACK;

    -- 5. Failure detection and recovery (these changes are committed,
    --    then repaired by sp_resync_replicas) ---------------------------
    DELETE FROM grab_site_b.promo WHERE promo_code = 'MERDEKA69';      -- replica row lost
    UPDATE grab_site_a.fare_rate SET per_km = 9.99 WHERE fare_id = 1;  -- replica row changed
    CALL check_value('Replication', 'replica_status detects the 2 damaged replicas',
        "SELECT COUNT(*) FROM grab_global.replica_status WHERE status = 'OUT OF SYNC'", '2');

    CALL grab_hq.sp_resync_replicas('A');
    CALL grab_hq.sp_resync_replicas('B');
    CALL check_value('Replication', 'sp_resync_replicas repairs both sites (tables out of sync)',
        "SELECT COUNT(*) FROM grab_global.replica_status WHERE status = 'OUT OF SYNC'", '0');
END$$

DELIMITER ;


-- =====================================================================
-- 1. FRAGMENTATION
-- =====================================================================
CALL check_value('Fragmentation', 'Site A holds only Johor zones, Site B only Klang Valley zones (wrong rows)',
    "SELECT (SELECT COUNT(*) FROM grab_site_a.zone WHERE region_id <> 'JHR')
          + (SELECT COUNT(*) FROM grab_site_b.zone WHERE region_id <> 'KLV')", '0');

CALL check_true('Fragmentation', 'Completeness: every order is in exactly one fragment',
    "(SELECT COUNT(*) FROM grab_global.food_order)
       = (SELECT COUNT(*) FROM grab_site_a.food_order) + (SELECT COUNT(*) FROM grab_site_b.food_order)",
    "CONCAT((SELECT COUNT(*) FROM grab_global.food_order), ' orders = ',
            (SELECT COUNT(*) FROM grab_site_a.food_order), ' (A) + ',
            (SELECT COUNT(*) FROM grab_site_b.food_order), ' (B)')");

CALL check_value('Fragmentation', 'Disjointness: no order id is stored at both sites',
    "SELECT COUNT(*) FROM grab_site_a.food_order a JOIN grab_site_b.food_order b USING (order_id)", '0');

CALL check_value('Fragmentation', 'Derived fragments: every order line is at the same site as its order',
    "SELECT (SELECT COUNT(*) FROM grab_site_a.order_item i LEFT JOIN grab_site_a.food_order o USING (order_id) WHERE o.order_id IS NULL)
          + (SELECT COUNT(*) FROM grab_site_b.order_item i LEFT JOIN grab_site_b.food_order o USING (order_id) WHERE o.order_id IS NULL)", '0');

CALL expect_error('Fragmentation', 'A Klang Valley zone cannot be stored at Site A (fragment predicate)',
    "INSERT INTO grab_site_a.zone (region_id, zone_name, postcode, latitude, longitude)
     VALUES ('KLV', 'Ampang', '68000', 3.150000, 101.760000)", 3819);

CALL expect_error('Fragmentation', 'An order line for a Site B order cannot be stored at Site A',
    "INSERT INTO grab_site_a.order_item (order_id, item_id, quantity, unit_price)
     VALUES (2100001, 10001, 1, 9.50)", 1452);

CALL expect_error('Fragmentation', 'A ride picked up in a Klang Valley zone cannot be stored at Site A',
    "INSERT INTO grab_site_a.ride_booking (customer_id, vehicle_type_id, pickup_zone_id, dropoff_zone_id,
                                           pickup_address, dropoff_address, distance_km, duration_min)
     VALUES (1, 2, 201, 101, 'Bangsar', 'Parit Raja', 5.00, 10)", 1452);

CALL check_value('Fragmentation', 'Vertical: no IC, bank, email, password or wallet column at Site A/B',
    "SELECT COUNT(*) FROM information_schema.columns
     WHERE table_schema IN ('grab_site_a', 'grab_site_b')
       AND column_name IN ('ic_no', 'bank_account', 'bank_name', 'licence_no', 'email',
                           'password_hash', 'wallet_balance', 'date_of_birth')", '0');

CALL check_true('Fragmentation', 'Vertical: CUSTOMER can be rebuilt by joining HQ with a site fragment',
    "(SELECT COUNT(*) FROM grab_hq.customer c JOIN grab_site_a.customer_contact cc
        ON cc.customer_id = c.customer_id AND cc.full_name = c.full_name AND cc.phone = c.phone)
       = (SELECT COUNT(*) FROM grab_hq.customer)",
    "CONCAT((SELECT COUNT(*) FROM grab_hq.customer), ' customers at HQ, all matched at Site A')");

CALL check_true('Fragmentation', 'Hybrid: every driver has operational data at exactly one site',
    "(SELECT COUNT(*) FROM grab_hq.driver_profile p
      WHERE (SELECT COUNT(*) FROM grab_site_a.driver_ops a WHERE a.driver_id = p.driver_id)
          + (SELECT COUNT(*) FROM grab_site_b.driver_ops b WHERE b.driver_id = p.driver_id) <> 1) = 0",
    "CONCAT((SELECT COUNT(*) FROM grab_hq.driver_profile), ' profiles at HQ = ',
            (SELECT COUNT(*) FROM grab_site_a.driver_ops), ' at A + ',
            (SELECT COUNT(*) FROM grab_site_b.driver_ops), ' at B')");


-- =====================================================================
-- 2. TRANSPARENCY
-- =====================================================================
CALL test_transparency();

CALL check_value('Transparency', 'grab_global.driver rebuilds every driver (drivers with missing parts)',
    "SELECT COUNT(*) FROM grab_global.driver WHERE availability IS NULL", '0');

CALL check_value('Transparency', 'fn_site_of_id() finds the right site for every order and ride (wrong answers)',
    "SELECT (SELECT COUNT(*) FROM grab_site_a.food_order   WHERE grab_global.fn_site_of_id(order_id) <> 'A')
          + (SELECT COUNT(*) FROM grab_site_b.food_order   WHERE grab_global.fn_site_of_id(order_id) <> 'B')
          + (SELECT COUNT(*) FROM grab_site_a.ride_booking WHERE grab_global.fn_site_of_id(ride_id)  <> 'A')
          + (SELECT COUNT(*) FROM grab_site_b.ride_booking WHERE grab_global.fn_site_of_id(ride_id)  <> 'B')", '0');

CALL check_value('Transparency', 'Global views never expose passwords, IC or bank numbers',
    "SELECT COUNT(*) FROM information_schema.columns
     WHERE table_schema = 'grab_global'
       AND column_name IN ('password_hash', 'ic_no', 'bank_account')", '0');

CALL check_value('Transparency', 'Every site table is listed in fragment_catalog (add new tables there)',
    "SELECT COUNT(*) FROM information_schema.tables t
     WHERE t.table_schema IN ('grab_hq', 'grab_site_a', 'grab_site_b') AND t.table_type = 'BASE TABLE'
       AND NOT EXISTS (SELECT 1 FROM grab_global.fragment_catalog c
                       WHERE c.schema_name = CONVERT(t.table_schema USING utf8mb4)
                         AND c.local_table = CONVERT(t.table_name  USING utf8mb4))", '0');


-- =====================================================================
-- 3. REPLICATION
-- =====================================================================
CALL check_value('Replication', 'All replicas start IN SYNC with HQ (tables out of sync)',
    "SELECT COUNT(*) FROM grab_global.replica_status WHERE status <> 'IN SYNC'", '0');

CALL test_replication();


-- =====================================================================
-- 4. INTEGRITY CONSTRAINTS (business rules in the DDL)
-- =====================================================================
CALL expect_error('Integrity', 'Discount larger than the bill is rejected',
    "UPDATE grab_site_a.food_order SET discount_amount = 999.00 WHERE order_id = 1100002", 3819);

CALL expect_error('Integrity', 'Negative wallet balance is rejected',
    "UPDATE grab_hq.customer SET wallet_balance = -1.00 WHERE customer_id = 1", 3819);

CALL expect_error('Integrity', 'Invalid Malaysian phone number is rejected',
    "INSERT INTO grab_hq.customer (full_name, phone, email, password_hash, home_region_id)
     VALUES ('Bad Phone', '12345', 'bad.phone@gmail.com', SHA2('x', 256), 'JHR')", 3819);

CALL expect_error('Integrity', 'Duplicate customer email is rejected',
    "INSERT INTO grab_hq.customer (full_name, phone, email, password_hash, home_region_id)
     VALUES ('Copy Cat', '0199990000', 'haziq.rosli@gmail.com', SHA2('x', 256), 'JHR')", 1062);

CALL expect_error('Integrity', 'Order cannot be DELIVERED without a driver and a delivery time',
    "UPDATE grab_site_a.food_order SET status = 'DELIVERED' WHERE order_id = 1100015", 3819);

CALL expect_error('Integrity', 'Rating cannot belong to an order AND a ride at the same time',
    "INSERT INTO grab_site_a.rating (order_id, ride_id, driver_score) VALUES (1100013, 1200004, 5)", 3819);

CALL expect_error('Integrity', 'Driver score outside 1-5 is rejected',
    "INSERT INTO grab_site_a.rating (order_id, driver_score) VALUES (1100013, 6)", 3819);

CALL expect_error('Integrity', 'Duplicate vehicle plate number is rejected',
    "INSERT INTO grab_site_a.vehicle (driver_id, vehicle_type_id, plate_no, make_model, colour, manufacture_year)
     VALUES (1, 1, 'JQX 4521', 'Honda Wave', 'Red', 2020)", 1062);

CALL expect_error('Integrity', 'Delivery distance over 30 km is rejected',
    "UPDATE grab_site_b.food_order SET distance_km = 45.00 WHERE order_id = 2100001", 3819);


-- =====================================================================
-- 5. DATA CONSISTENCY ACROSS SITES
-- =====================================================================
CALL check_value('Consistency', 'Order subtotal = sum of its order lines (orders that differ)',
    "SELECT COUNT(*) FROM grab_global.food_order o
     JOIN (SELECT order_id, SUM(line_total) AS s FROM grab_global.order_item GROUP BY order_id) x USING (order_id)
     WHERE o.subtotal <> x.s", '0');

CALL check_value('Consistency', 'Every delivered order has a successful payment at HQ (missing)',
    "SELECT COUNT(*) FROM grab_global.food_order o
     WHERE o.status = 'DELIVERED'
       AND NOT EXISTS (SELECT 1 FROM grab_hq.payment p
                       WHERE p.job_type = 'FOOD' AND p.job_id = o.order_id AND p.status = 'SUCCESS')", '0');

CALL check_value('Consistency', 'Every completed ride has a successful payment at HQ (missing)',
    "SELECT COUNT(*) FROM grab_global.ride_booking r
     WHERE r.status = 'COMPLETED'
       AND NOT EXISTS (SELECT 1 FROM grab_hq.payment p
                       WHERE p.job_type = 'RIDE' AND p.job_id = r.ride_id AND p.status = 'SUCCESS')", '0');

CALL check_value('Consistency', 'Every HQ payment points to a real order or ride at a site (orphans)',
    "SELECT COUNT(*) FROM grab_hq.payment p
     WHERE NOT EXISTS (SELECT 1 FROM grab_global.food_order   o WHERE p.job_type = 'FOOD' AND o.order_id = p.job_id)
       AND NOT EXISTS (SELECT 1 FROM grab_global.ride_booking r WHERE p.job_type = 'RIDE' AND r.ride_id  = p.job_id)", '0');

CALL check_value('Consistency', 'Successful payment amount = order / ride total (mismatches)',
    "SELECT COUNT(*) FROM grab_hq.payment p
     LEFT JOIN grab_global.food_order   o ON p.job_type = 'FOOD' AND o.order_id = p.job_id
     LEFT JOIN grab_global.ride_booking r ON p.job_type = 'RIDE' AND r.ride_id  = p.job_id
     WHERE p.status = 'SUCCESS' AND p.amount <> COALESCE(o.total_amount, r.total_amount)", '0');

CALL check_value('Consistency', 'Every driver at a site has a profile at HQ (cross-site orphans)',
    "SELECT COUNT(*) FROM (SELECT driver_id FROM grab_site_a.driver_ops
                           UNION ALL SELECT driver_id FROM grab_site_b.driver_ops) d
     WHERE NOT EXISTS (SELECT 1 FROM grab_hq.driver_profile p WHERE p.driver_id = d.driver_id)", '0');

CALL check_value('Consistency', 'Orders are delivered to the ordering customer''s own address (wrong owner)',
    "SELECT COUNT(*) FROM grab_global.food_order o
     JOIN grab_global.customer_address a USING (address_id)
     WHERE a.customer_id <> o.customer_id", '0');


-- =====================================================================
-- RESULTS
-- =====================================================================
SELECT test_no AS `#`, area, test_name, expected, actual, result
FROM   grab_test.result
ORDER  BY test_no;

SELECT area,
       SUM(result = 'PASS') AS passed,
       SUM(result = 'FAIL') AS failed,
       COUNT(*)             AS total
FROM   grab_test.result
GROUP  BY area WITH ROLLUP;
