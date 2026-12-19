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
