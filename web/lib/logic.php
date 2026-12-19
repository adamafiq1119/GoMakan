<?php
declare(strict_types=1);

// =====================================================================
// Business operations used by the customer and driver screens.
//
// * Reads go through grab_global (transparency).
// * Writes go to the site that owns the row (schema(site_of_...)) plus
//   HQ for payments / wallet, inside ONE transaction, so the change is
//   atomic across sites (all sites live on the same MySQL server).
//
// TEAM MEMBERS: when your stored procedure for one of these use cases is
// ready, replace the body of the matching function with a CALL to it,
// e.g.  run('CALL grab_global.sp_m1_place_order(?, ?, ...)', [...]);
// The screens keep working and now demonstrate your procedure.
// =====================================================================

/** Error shown to the user as a normal message (not a crash) */
class AppError extends RuntimeException {}

function money2(float $v): string
{
    return number_format($v, 2, '.', '');
}

// ---------------------------------------------------------------- distance & fares

function haversine_km(float $lat1, float $lng1, float $lat2, float $lng2): float
{
    $dLat = deg2rad($lat2 - $lat1);
    $dLng = deg2rad($lng2 - $lng1);
    $a = sin($dLat / 2) ** 2 + cos(deg2rad($lat1)) * cos(deg2rad($lat2)) * sin($dLng / 2) ** 2;
    return 2 * 6371.0 * asin(min(1.0, sqrt($a)));
}

/** Straight-line distance x 1.3 as an estimate of road distance */
function road_km(float $lat1, float $lng1, float $lat2, float $lng2): float
{
    return max(0.5, round(haversine_km($lat1, $lng1, $lat2, $lng2) * 1.3, 2));
}

function fare_rate(string $regionId, int $vehicleTypeId): array
{
    $f = row('SELECT * FROM fare_rate
              WHERE region_id = ? AND vehicle_type_id = ? AND effective_from <= CURDATE()
              ORDER BY effective_from DESC LIMIT 1', [$regionId, $vehicleTypeId]);
    if (!$f) {
        throw new AppError("No fare rate set for region $regionId and vehicle type $vehicleTypeId.");
    }
    return $f;
}

/** Food delivery fee = motorcycle rate x distance x surge of the merchant's zone */
function delivery_fee(string $regionId, float $km, float $surge): float
{
    $f = fare_rate($regionId, 1);
    return max((float) $f['min_fare'], round(((float) $f['base_fare'] + (float) $f['per_km'] * $km) * $surge, 2));
}

/** Ride fare = (base + per km + per minute) x surge, at least the minimum fare */
function ride_fare(string $regionId, int $vehicleTypeId, float $km, int $minutes, float $surge): float
{
    $f = fare_rate($regionId, $vehicleTypeId);
    $fare = ((float) $f['base_fare'] + (float) $f['per_km'] * $km + (float) $f['per_min'] * $minutes) * $surge;
    return max((float) $f['min_fare'], round($fare, 2));
}

/**
 * Validates a promo code and returns [code|null, discount].
 * The per-customer usage limit is counted across BOTH sites through the
 * global views - a distributed check.
 */
function promo_discount(string $code, int $customerId, string $service, float $amount): array
{
    $code = strtoupper(trim($code));
    if ($code === '') {
        return [null, 0.0];
    }
    $p = row('SELECT p.*, CURDATE() BETWEEN valid_from AND valid_to AS in_date FROM promo p WHERE promo_code = ?', [$code]);
    if (!$p)                    throw new AppError("Promo code $code does not exist.");
    if (!$p['is_active'])       throw new AppError("Promo code $code is no longer active.");
    if (!$p['in_date'])         throw new AppError("Promo code $code is only valid from {$p['valid_from']} to {$p['valid_to']}.");
    if ($p['service_scope'] !== 'ALL' && $p['service_scope'] !== $service) {
        throw new AppError("Promo code $code can only be used for " . strtolower($p['service_scope']) . ' orders.');
    }
    if ($amount < (float) $p['min_spend']) {
        throw new AppError("Promo code $code needs a minimum spend of " . rm($p['min_spend']) . '.');
    }
    $used = (int) val("SELECT (SELECT COUNT(*) FROM food_order   WHERE customer_id = ? AND promo_code = ? AND status <> 'CANCELLED')
                            + (SELECT COUNT(*) FROM ride_booking WHERE customer_id = ? AND promo_code = ? AND status <> 'CANCELLED')",
                      [$customerId, $code, $customerId, $code]);
    if ($used >= (int) $p['usage_limit_per_customer']) {
        throw new AppError("You have already used $code {$used} time(s) - the limit is {$p['usage_limit_per_customer']} (counted across Johor and Klang Valley).");
    }
    $discount = $p['discount_type'] === 'FIXED'
        ? min((float) $p['discount_value'], $amount)
        : min(round($amount * (float) $p['discount_value'] / 100, 2), $p['max_discount'] !== null ? (float) $p['max_discount'] : $amount);
    return [$code, $discount];
}

function active_customer(int $customerId): array
{
    $c = row('SELECT * FROM customer WHERE customer_id = ?', [$customerId]);
    if (!$c)                                throw new AppError('Customer not found.');
    if ($c['account_status'] !== 'ACTIVE')  throw new AppError("This customer account is {$c['account_status']} and cannot place orders.");
    return $c;
}

// ---------------------------------------------------------------- customer: food

/**
 * Places a food order at the merchant's site and records the payment at
 * HQ (card / e-wallet are charged now, cash on delivery).
 * $qty = [item_id => quantity]. $newAddress = ['zone_id' => .., 'line' => ..] or null.
 */
function place_food_order(int $customerId, int $merchantId, array $qty, ?int $addressId,
                          ?array $newAddress, string $promo, string $method): int
{
    active_customer($customerId);
    if (!in_array($method, ['CASH', 'CARD', 'EWALLET'], true)) throw new AppError('Choose a payment method.');

    $m = row('SELECT m.*, z.region_id, z.surge_multiplier FROM merchant m JOIN zone z USING (zone_id) WHERE merchant_id = ?', [$merchantId]);
    if (!$m)            throw new AppError('Merchant not found.');
    if (!$m['is_open']) throw new AppError("{$m['merchant_name']} is closed right now.");

    $qty = array_filter(array_map('intval', $qty), fn($q) => $q > 0);
    if (!$qty) throw new AppError('Add at least one item to your order.');
    foreach ($qty as $q) {
        if ($q > 50) throw new AppError('Maximum 50 of one item per order.');
    }
    $marks = implode(',', array_fill(0, count($qty), '?'));
    $items = rows("SELECT * FROM menu_item WHERE merchant_id = ? AND item_id IN ($marks)",
                  array_merge([$merchantId], array_keys($qty)));
    if (count($items) !== count($qty)) throw new AppError('Some items do not belong to this merchant.');
    $subtotal = 0.0;
    foreach ($items as $it) {
        if (!$it['is_available']) throw new AppError("{$it['item_name']} is not available right now.");
        $subtotal += (float) $it['price'] * $qty[$it['item_id']];
    }

    $site = site_of_id($merchantId);
    $db   = schema($site);

    return in_transaction(function () use ($customerId, $merchantId, $m, $qty, $items, $subtotal, $addressId,
                                           $newAddress, $promo, $method, $db) {
        // delivery address must be stored at the same site as the merchant
        if ($newAddress) {
            $z = row("SELECT * FROM $db.zone WHERE zone_id = ?", [(int) $newAddress['zone_id']]);
            if (!$z) throw new AppError('The delivery area must be in the same region as the restaurant.');
            if (strlen($newAddress['line']) < 10) throw new AppError('Please type the full delivery address.');
            run("INSERT INTO $db.customer_address (customer_id, zone_id, label, address_line, latitude, longitude, is_default)
                 VALUES (?, ?, 'OTHER', ?, ?, ?, 0)",
                [$customerId, $z['zone_id'], $newAddress['line'],
                 money6((float) $z['latitude'] + 0.002), money6((float) $z['longitude'] + 0.002)]);
            $addressId = (int) db()->lastInsertId();
        }
        $a = row("SELECT * FROM $db.customer_address WHERE address_id = ? AND customer_id = ?", [$addressId, $customerId]);
        if (!$a) throw new AppError('Choose one of your addresses in this region, or add a new one.');

        $km = road_km((float) $m['latitude'], (float) $m['longitude'], (float) $a['latitude'], (float) $a['longitude']);
        if ($km > 30) throw new AppError("The address is $km km away - the delivery limit is 30 km.");

        $fee = delivery_fee($m['region_id'], $km, (float) $m['surge_multiplier']);
        [$code, $discount] = promo_discount($promo, $customerId, 'FOOD', $subtotal);
        $total = round($subtotal + $fee - $discount, 2);

        if ($method === 'EWALLET') {
            $wallet = (float) val('SELECT wallet_balance FROM grab_hq.customer WHERE customer_id = ? FOR UPDATE', [$customerId]);
            if ($wallet < $total) throw new AppError('E-wallet balance ' . rm($wallet) . ' is not enough for ' . rm($total) . '.');
            run('UPDATE grab_hq.customer SET wallet_balance = wallet_balance - ? WHERE customer_id = ?', [money2($total), $customerId]);
        }

        run("INSERT INTO $db.food_order (customer_id, merchant_id, address_id, order_time, distance_km, subtotal,
                                         delivery_fee, discount_amount, promo_code, payment_method, status)
             VALUES (?, ?, ?, NOW(), ?, ?, ?, ?, ?, ?, 'PLACED')",
            [$customerId, $merchantId, $a['address_id'], money2($km), money2($subtotal), money2($fee),
             money2($discount), $code, $method]);
        $orderId = (int) db()->lastInsertId();

        $ins = db()->prepare("INSERT INTO $db.order_item (order_id, item_id, quantity, unit_price) VALUES (?, ?, ?, ?)");
        foreach ($items as $it) {
            $ins->execute([$orderId, $it['item_id'], $qty[$it['item_id']], $it['price']]);
        }

        if ($method !== 'CASH') {
            run("INSERT INTO grab_hq.payment (job_type, job_id, customer_id, amount, method, status, txn_ref, created_at, paid_at)
                 VALUES ('FOOD', ?, ?, ?, ?, 'SUCCESS', ?, NOW(), NOW())",
                [$orderId, $customerId, money2($total), $method, 'TXN-F' . $orderId]);
        }
        return $orderId;
    });
}

function money6(float $v): string
{
    return number_format($v, 6, '.', '');
}

// ---------------------------------------------------------------- customer: rides

/** Price quote for a ride (no data written) */
function quote_ride(int $customerId, int $pickupZoneId, int $dropoffZoneId, int $vehicleTypeId,
                    string $promo, string $method): array
{
    $c  = active_customer($customerId);
    $pz = row('SELECT * FROM zone WHERE zone_id = ?', [$pickupZoneId]);
    $dz = row('SELECT * FROM zone WHERE zone_id = ?', [$dropoffZoneId]);
    if (!$pz || !$dz) throw new AppError('Choose a pickup and a drop-off area.');
    if ($pz['region_id'] !== $dz['region_id']) {
        throw new AppError('A ride must start and end in the same region (Johor or Klang Valley).');
    }
    $vt = row('SELECT * FROM vehicle_type WHERE vehicle_type_id = ?', [$vehicleTypeId]);
    if (!$vt || $vt['service_scope'] === 'FOOD') throw new AppError('Choose a car type for the ride.');
    if (!in_array($method, ['CASH', 'CARD', 'EWALLET'], true)) throw new AppError('Choose a payment method.');

    $km = $pickupZoneId === $dropoffZoneId
        ? 3.0
        : road_km((float) $pz['latitude'], (float) $pz['longitude'], (float) $dz['latitude'], (float) $dz['longitude']);
    $minutes = max(5, (int) round($km * 2.2));
    $surge   = (float) $pz['surge_multiplier'];
    $fare    = ride_fare($pz['region_id'], $vehicleTypeId, $km, $minutes, $surge);
    [$code, $discount] = promo_discount($promo, $customerId, 'RIDE', $fare);
    $total = round($fare - $discount, 2);
    if ($method === 'EWALLET' && (float) $c['wallet_balance'] < $total) {
        throw new AppError('E-wallet balance ' . rm($c['wallet_balance']) . ' is not enough for about ' . rm($total) . '.');
    }
    return [
        'site' => site_of_region($pz['region_id']), 'region_id' => $pz['region_id'],
        'pickup' => $pz, 'dropoff' => $dz, 'vehicle' => $vt,
        'km' => $km, 'minutes' => $minutes, 'surge' => $surge,
        'fare' => $fare, 'promo' => $code, 'discount' => $discount, 'total' => $total, 'method' => $method,
    ];
}

/** Books the ride at the pickup region's site. Payment is taken when the ride is completed. */
function book_ride(int $customerId, array $quote, string $pickupAddress, string $dropoffAddress): int
{
    if (strlen($pickupAddress) < 3 || strlen($dropoffAddress) < 3) throw new AppError('Type the pickup and drop-off addresses.');
    $db = schema($quote['site']);
    return in_transaction(function () use ($customerId, $quote, $pickupAddress, $dropoffAddress, $db) {
        run("INSERT INTO $db.ride_booking (customer_id, vehicle_type_id, pickup_zone_id, dropoff_zone_id, pickup_address,
                                           dropoff_address, distance_km, duration_min, surge_multiplier, fare_amount,
                                           discount_amount, promo_code, payment_method, status, request_time)
             VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, 'REQUESTED', NOW())",
            [$customerId, $quote['vehicle']['vehicle_type_id'], $quote['pickup']['zone_id'], $quote['dropoff']['zone_id'],
             $pickupAddress, $dropoffAddress, money2($quote['km']), $quote['minutes'], money2($quote['surge']),
             money2($quote['fare']), money2($quote['discount']), $quote['promo'], $quote['method']]);
        return (int) db()->lastInsertId();
    });
}

/** Customer cancels a job that no driver has taken yet; prepaid food is refunded */
function cancel_job(int $customerId, string $type, int $id): void
{
    $db = schema(site_of_id($id));
    in_transaction(function () use ($customerId, $type, $id, $db) {
        if ($type === 'FOOD') {
            $o = row("SELECT * FROM $db.food_order WHERE order_id = ? AND customer_id = ? FOR UPDATE", [$id, $customerId]);
            if (!$o || $o['status'] !== 'PLACED') throw new AppError('Only orders that no rider has accepted yet can be cancelled.');
            run("UPDATE $db.food_order SET status = 'CANCELLED', cancel_reason = 'Cancelled by customer' WHERE order_id = ?", [$id]);
            if ($o['payment_method'] !== 'CASH') {
                run("UPDATE grab_hq.payment SET status = 'REFUNDED'
                     WHERE job_type = 'FOOD' AND job_id = ? AND status = 'SUCCESS'", [$id]);
                if ($o['payment_method'] === 'EWALLET') {
                    run('UPDATE grab_hq.customer SET wallet_balance = wallet_balance + ? WHERE customer_id = ?',
                        [$o['total_amount'], $customerId]);
                }
            }
        } else {
            $r = row("SELECT * FROM $db.ride_booking WHERE ride_id = ? AND customer_id = ? FOR UPDATE", [$id, $customerId]);
            if (!$r || $r['status'] !== 'REQUESTED') throw new AppError('Only rides that no driver has accepted yet can be cancelled.');
            run("UPDATE $db.ride_booking SET status = 'CANCELLED', cancel_reason = 'Cancelled by customer' WHERE ride_id = ?", [$id]);
        }
    });
}

// ---------------------------------------------------------------- driver

/** Driver row from the hybrid global view + active vehicle + owning site */
function driver_context(int $driverId): array
{
    $d = row('SELECT * FROM driver WHERE driver_id = ?', [$driverId]);
    if (!$d) throw new AppError('Driver not found.');
    $d['site'] = site_of_region($d['home_region_id']);
    $d['vehicle'] = row('SELECT v.*, t.type_name, t.service_scope FROM vehicle v JOIN vehicle_type t USING (vehicle_type_id)
                         WHERE v.driver_id = ? AND v.is_active = 1 ORDER BY v.vehicle_id LIMIT 1', [$driverId]);
    $d['licence_ok'] = $d['licence_expiry'] >= date('Y-m-d');
    $loc = $d['current_lat'] !== null
        ? [(float) $d['current_lat'], (float) $d['current_lng']]
        : array_map('floatval', array_values(row('SELECT latitude, longitude FROM zone WHERE zone_id = ?', [$d['home_zone_id']])));
    $d['loc'] = $loc;
    return $d;
}

function set_driver_online(int $driverId, bool $online): void
{
    $d  = driver_context($driverId);
    $db = schema($d['site']);
    if ($online) {
        if ($d['account_status'] !== 'ACTIVE') throw new AppError("This driver account is {$d['account_status']} - only ACTIVE drivers can go online.");
        if (!$d['licence_ok'])                 throw new AppError("Driving licence expired on {$d['licence_expiry']}.");
        if ($d['availability'] !== 'OFFLINE')  throw new AppError('Driver is already online.');
        $z = row("SELECT * FROM $db.zone WHERE zone_id = ?", [$d['home_zone_id']]);
        run("UPDATE $db.driver_ops SET availability = 'AVAILABLE',
                    current_zone_id = COALESCE(current_zone_id, ?), current_lat = COALESCE(current_lat, ?),
                    current_lng = COALESCE(current_lng, ?), last_ping = NOW()
             WHERE driver_id = ?", [$z['zone_id'], $z['latitude'], $z['longitude'], $driverId]);
    } else {
        if ($d['availability'] === 'ON_JOB') throw new AppError('Finish the current job before going offline.');
        run("UPDATE $db.driver_ops SET availability = 'OFFLINE', last_ping = NOW() WHERE driver_id = ?", [$driverId]);
    }
}

/** Jobs waiting for a driver at the driver's own site */
function available_jobs(array $d): array
{
    if (!$d['vehicle']) return [];
    $db   = schema($d['site']);
    $jobs = [];
    if (in_array($d['vehicle']['service_scope'], ['FOOD', 'BOTH'], true)) {
        foreach (rows("SELECT o.order_id AS id, o.order_time AS created, m.merchant_name AS pickup, z.zone_name AS area,
                              m.latitude, m.longitude, o.delivery_fee AS earning, o.distance_km
                       FROM $db.food_order o JOIN $db.merchant m USING (merchant_id) JOIN $db.zone z ON z.zone_id = m.zone_id
                       WHERE o.status = 'PLACED' AND o.driver_id IS NULL ORDER BY o.order_time") as $j) {
            $jobs[] = $j + ['type' => 'FOOD'];
        }
    }
    foreach (rows("SELECT r.ride_id AS id, r.request_time AS created, r.pickup_address AS pickup, z.zone_name AS area,
                          z.latitude, z.longitude, ROUND(r.total_amount * 0.8, 2) AS earning, r.distance_km
                   FROM $db.ride_booking r JOIN $db.zone z ON z.zone_id = r.pickup_zone_id
                   WHERE r.status = 'REQUESTED' AND r.driver_id IS NULL AND r.vehicle_type_id = ?
                   ORDER BY r.request_time", [$d['vehicle']['vehicle_type_id']]) as $j) {
        $jobs[] = $j + ['type' => 'RIDE'];
    }
    foreach ($jobs as &$j) {
        $j['to_pickup_km'] = round(haversine_km($d['loc'][0], $d['loc'][1], (float) $j['latitude'], (float) $j['longitude']), 2);
    }
    unset($j);
    usort($jobs, fn($a, $b) => $a['to_pickup_km'] <=> $b['to_pickup_km']);   // nearest first
    return $jobs;
}

/** Driver accepts a job. Row locks (FOR UPDATE) stop two drivers taking the same job. */
function accept_job(int $driverId, string $type, int $id): void
{
    $d = driver_context($driverId);
    if (site_of_id($id) !== $d['site']) throw new AppError('This job belongs to another region.');
    $db = schema($d['site']);

    in_transaction(function () use ($d, $driverId, $type, $id, $db) {
        $ops = row("SELECT * FROM $db.driver_ops WHERE driver_id = ? FOR UPDATE", [$driverId]);
        if ($ops['availability'] !== 'AVAILABLE') throw new AppError('Go online (and finish any current job) before accepting a new one.');
        $p = row('SELECT account_status, licence_expiry >= CURDATE() AS licence_ok FROM grab_hq.driver_profile WHERE driver_id = ?', [$driverId]);
        if ($p['account_status'] !== 'ACTIVE' || !$p['licence_ok']) throw new AppError('Driver account or licence is not valid.');
        $v = $d['vehicle'];
        if (!$v) throw new AppError('No active vehicle registered.');

        if ($type === 'FOOD') {
            if (!in_array($v['service_scope'], ['FOOD', 'BOTH'], true)) throw new AppError('This vehicle cannot do food delivery.');
            $job = row("SELECT o.status, o.driver_id, m.latitude, m.longitude
                        FROM $db.food_order o JOIN $db.merchant m USING (merchant_id) WHERE o.order_id = ? FOR UPDATE", [$id]);
            if (!$job || $job['status'] !== 'PLACED' || $job['driver_id'] !== null) throw new AppError('Too late - another rider already took this order.');
        } else {
            $job = row("SELECT r.status, r.driver_id, r.vehicle_type_id, z.latitude, z.longitude
                        FROM $db.ride_booking r JOIN $db.zone z ON z.zone_id = r.pickup_zone_id WHERE r.ride_id = ? FOR UPDATE", [$id]);
            if (!$job || $job['status'] !== 'REQUESTED' || $job['driver_id'] !== null) throw new AppError('Too late - another driver already took this ride.');
            if ((int) $job['vehicle_type_id'] !== (int) $v['vehicle_type_id']) throw new AppError('This ride needs a different car type.');
        }
        $dist = min(15.0, round(haversine_km($d['loc'][0], $d['loc'][1], (float) $job['latitude'], (float) $job['longitude']), 2));

        run("INSERT INTO $db.dispatch_offer (order_id, ride_id, driver_id, distance_to_pickup_km, offered_at, response, responded_at)
             VALUES (?, ?, ?, ?, NOW() - INTERVAL 15 SECOND, 'ACCEPTED', NOW())",
            [$type === 'FOOD' ? $id : null, $type === 'RIDE' ? $id : null, $driverId, money2($dist)]);
        if ($type === 'FOOD') {
            run("UPDATE $db.food_order SET driver_id = ?, status = 'ACCEPTED', accepted_time = NOW() WHERE order_id = ?", [$driverId, $id]);
        } else {
            run("UPDATE $db.ride_booking SET driver_id = ?, status = 'ACCEPTED', accepted_time = NOW() WHERE ride_id = ?", [$driverId, $id]);
        }
        run("UPDATE $db.driver_ops SET availability = 'ON_JOB', last_ping = NOW() WHERE driver_id = ?", [$driverId]);
    });
}

const NEXT_STEP = [
    'FOOD' => ['ACCEPTED' => 'PREPARING', 'PREPARING' => 'PICKED_UP', 'PICKED_UP' => 'DELIVERED'],
    'RIDE' => ['ACCEPTED' => 'ARRIVED', 'ARRIVED' => 'IN_PROGRESS', 'IN_PROGRESS' => 'COMPLETED'],
];

const STEP_LABEL = [
    'PREPARING' => 'Restaurant is preparing', 'PICKED_UP' => 'Picked up food', 'DELIVERED' => 'Delivered',
    'ARRIVED' => 'Arrived at pickup', 'IN_PROGRESS' => 'Start trip', 'COMPLETED' => 'Complete trip',
];

/** Moves the driver's current job to its next status. Returns a note for the user. */
function advance_job(int $driverId, string $type, int $id): string
{
    $d  = driver_context($driverId);
    $db = schema($d['site']);
    return in_transaction(function () use ($driverId, $type, $id, $db) {
        $table = $type === 'FOOD' ? 'food_order' : 'ride_booking';
        $key   = $type === 'FOOD' ? 'order_id' : 'ride_id';
        $job   = row("SELECT * FROM $db.$table WHERE $key = ? AND driver_id = ? FOR UPDATE", [$id, $driverId]);
        if (!$job) throw new AppError('This is not your job.');
        $next = NEXT_STEP[$type][$job['status']] ?? null;
        if (!$next) throw new AppError("Job is already {$job['status']}.");

        $set = ['status = ?'];
        if ($next === 'PICKED_UP')   $set[] = 'picked_up_time = NOW()';
        if ($next === 'DELIVERED')   $set[] = 'delivered_time = NOW()';
        if ($next === 'IN_PROGRESS') $set[] = 'pickup_time = NOW()';
        if ($next === 'COMPLETED')   $set[] = 'dropoff_time = GREATEST(NOW(), pickup_time + INTERVAL 1 SECOND)';
        run("UPDATE $db.$table SET " . implode(', ', $set) . " WHERE $key = ?", [$next, $id]);

        if ($next !== 'DELIVERED' && $next !== 'COMPLETED') {
            return 'Status updated to ' . str_replace('_', ' ', $next) . '.';
        }

        // job finished: take payment at HQ, free the driver at the site
        $note = settle_payment($type, $id, (int) $job['customer_id'], (float) $job['total_amount'], $job['payment_method']);
        $zoneId = $type === 'FOOD'
            ? (int) val("SELECT zone_id FROM $db.customer_address WHERE address_id = ?", [$job['address_id']])
            : (int) $job['dropoff_zone_id'];
        $z = row("SELECT latitude, longitude FROM $db.zone WHERE zone_id = ?", [$zoneId]);
        run("UPDATE $db.driver_ops SET availability = 'AVAILABLE', total_jobs = total_jobs + 1, current_zone_id = ?,
                    current_lat = ?, current_lng = ?, last_ping = NOW() WHERE driver_id = ?",
            [$zoneId, $z['latitude'], $z['longitude'], $driverId]);
        return 'Job finished. ' . $note;
    });
}

/** Records the payment for a finished job at HQ (Site C) */
function settle_payment(string $type, int $id, int $customerId, float $amount, string $method): string
{
    $p = row("SELECT payment_id, status FROM grab_hq.payment
              WHERE job_type = ? AND job_id = ? AND status IN ('SUCCESS', 'PENDING')
              ORDER BY payment_id DESC LIMIT 1", [$type, $id]);
    if ($p && $p['status'] === 'SUCCESS') {
        return 'Customer had already paid ' . rm($amount) . ' by ' . strtolower($method) . '.';
    }
    if ($method === 'EWALLET') {
        $wallet = (float) val('SELECT wallet_balance FROM grab_hq.customer WHERE customer_id = ? FOR UPDATE', [$customerId]);
        if ($wallet < $amount) {
            $method = 'CASH';   // like the real app: fall back to cash if the wallet is short
        } else {
            run('UPDATE grab_hq.customer SET wallet_balance = wallet_balance - ? WHERE customer_id = ?', [money2($amount), $customerId]);
        }
    }
    if ($p) {
        run("UPDATE grab_hq.payment SET status = 'SUCCESS', method = ?, paid_at = NOW() WHERE payment_id = ?", [$method, $p['payment_id']]);
    } else {
        run("INSERT INTO grab_hq.payment (job_type, job_id, customer_id, amount, method, status, txn_ref, created_at, paid_at)
             VALUES (?, ?, ?, ?, ?, 'SUCCESS', ?, NOW(), NOW())",
            [$type, $id, $customerId, money2($amount), $method, ($type === 'FOOD' ? 'TXN-F' : 'TXN-R') . $id]);
    }
    return rm($amount) . ' collected by ' . strtolower($method) . ' and recorded at HQ (Site C).';
}
