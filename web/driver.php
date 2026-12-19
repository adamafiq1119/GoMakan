<?php
require __DIR__ . '/lib/bootstrap.php';

if (is_post()) {
    $did = (int) ($_SESSION['driver_id'] ?? 0);
    try {
        switch (post('action')) {
            case 'act_as':
                $_SESSION['driver_id'] = (int) post('driver_id');
                break;
            case 'switch':
                unset($_SESSION['driver_id']);
                break;
            case 'online':
                set_driver_online($did, true);
                flash('ok', 'You are online. Jobs near you are listed below.');
                break;
            case 'offline':
                set_driver_online($did, false);
                flash('ok', 'You are offline.');
                break;
            case 'accept':
                accept_job($did, post('type') === 'RIDE' ? 'RIDE' : 'FOOD', (int) post('id'));
                flash('ok', 'Job #' . (int) post('id') . ' accepted. The job row was locked (SELECT … FOR UPDATE) so no other driver could take it at the same time.');
                break;
            case 'advance':
                flash('ok', h(advance_job($did, post('type') === 'RIDE' ? 'RIDE' : 'FOOD', (int) post('id'))));
                break;
        }
    } catch (AppError | PDOException $e) {
        flash('error', h($e instanceof AppError ? $e->getMessage() : db_message($e)));
    }
    redirect('driver.php');
}

$did = $_SESSION['driver_id'] ?? null;
page_start('Driver jobs', 'driver.php');

if (!$did):
    $drivers = rows('SELECT d.driver_id, d.full_name, r.region_name, d.home_region_id, d.account_status, d.availability,
                            d.rating_avg, d.total_jobs, t.type_name
                     FROM driver d JOIN region r ON r.region_id = d.home_region_id
                     LEFT JOIN vehicle v ON v.driver_id = d.driver_id AND v.is_active = 1
                     LEFT JOIN vehicle_type t USING (vehicle_type_id) ORDER BY d.driver_id');
?>
<p class="intro">Choose a driver to act as. The list comes from <code>grab_global.driver</code>, which joins the HQ profile
(Site C) with the operational data stored at the driver's own region site (hybrid fragmentation).</p>
<div class="card"><div class="table-wrap"><table class="data">
  <thead><tr><th>#</th><th>Driver</th><th>Region</th><th>Vehicle</th><th>Account</th><th>Now</th><th>Rating</th><th class="num">Jobs</th><th></th></tr></thead>
  <tbody>
  <?php foreach ($drivers as $d): ?>
    <tr>
      <td><?= $d['driver_id'] ?></td><td><?= h($d['full_name']) ?></td>
      <td><?= site_badge(site_of_region($d['home_region_id'])) ?> <?= h($d['region_name']) ?></td>
      <td><?= h($d['type_name']) ?></td><td><?= status_badge($d['account_status']) ?></td>
      <td><?= status_badge($d['availability']) ?></td><td>★ <?= h($d['rating_avg']) ?></td><td class="num"><?= $d['total_jobs'] ?></td>
      <td><form method="post" class="inline"><input type="hidden" name="action" value="act_as">
          <input type="hidden" name="driver_id" value="<?= $d['driver_id'] ?>"><button class="btn small">Act as</button></form></td>
    </tr>
  <?php endforeach; ?>
  </tbody>
</table></div></div>
<?php
    page_end();
    exit;
endif;

$d    = driver_context((int) $did);
$db   = schema($d['site']);
$hq   = row('SELECT full_name, ic_no, licence_no, licence_expiry, bank_name, account_status FROM grab_hq.driver_profile WHERE driver_id = ?', [$did]);
$ops  = row("SELECT o.*, hz.zone_name AS home_zone, cz.zone_name AS current_zone FROM $db.driver_ops o
             JOIN $db.zone hz ON hz.zone_id = o.home_zone_id LEFT JOIN $db.zone cz ON cz.zone_id = o.current_zone_id
             WHERE o.driver_id = ?", [$did]);
$current = rows("SELECT 'FOOD' AS type, o.order_id AS id, o.status, m.merchant_name AS pickup, a.address_line AS dropoff,
                        c.full_name AS customer, c.phone, o.total_amount, o.payment_method
                 FROM $db.food_order o JOIN $db.merchant m USING (merchant_id) JOIN $db.customer_address a USING (address_id)
                 JOIN $db.customer_contact c ON c.customer_id = o.customer_id
                 WHERE o.driver_id = ? AND o.status IN ('ACCEPTED','PREPARING','PICKED_UP')
               UNION ALL
                 SELECT 'RIDE', r.ride_id, r.status, r.pickup_address, r.dropoff_address, c.full_name, c.phone, r.total_amount, r.payment_method
                 FROM $db.ride_booking r JOIN $db.customer_contact c ON c.customer_id = r.customer_id
                 WHERE r.driver_id = ? AND r.status IN ('ACCEPTED','ARRIVED','IN_PROGRESS')", [$did, $did]);
$jobs = $d['availability'] === 'AVAILABLE' ? available_jobs($d) : [];
$done = rows("SELECT * FROM (
        SELECT 'FOOD' AS type, order_id AS id, delivered_time AS finished, delivery_fee AS earning FROM $db.food_order
        WHERE driver_id = ? AND status = 'DELIVERED'
      UNION ALL
        SELECT 'RIDE', ride_id, dropoff_time, ROUND(total_amount * 0.8, 2) FROM $db.ride_booking
        WHERE driver_id = ? AND status = 'COMPLETED') j ORDER BY finished DESC", [$did, $did]);
$earned = array_sum(array_column($done, 'earning'));
?>
<div class="card">
  <div class="spread">
    <h2><?= h($d['full_name']) ?> <?= status_badge($d['availability']) ?></h2>
    <div class="row">
      <?php if ($d['availability'] === 'OFFLINE'): ?>
        <form method="post" class="inline"><input type="hidden" name="action" value="online"><button class="btn">Go online</button></form>
      <?php elseif ($d['availability'] === 'AVAILABLE'): ?>
        <form method="post" class="inline"><input type="hidden" name="action" value="offline"><button class="btn secondary">Go offline</button></form>
      <?php endif; ?>
      <form method="post" class="inline"><input type="hidden" name="action" value="switch"><button class="btn secondary">Switch driver</button></form>
    </div>
  </div>
  <p class="muted">One driver, two fragments: the profile below comes from two different sites and is joined by <code>driver_id</code>.</p>
  <div class="frag-cols">
    <div class="frag-box site-c"><?= site_badge('C', true) ?> <code>grab_hq.driver_profile</code>
      <dl><dt>IC number</dt><dd><?= h(substr($hq['ic_no'], 0, 6)) ?>-**-****</dd>
          <dt>Licence</dt><dd><?= h($hq['licence_no']) ?>, expires <?= h($hq['licence_expiry']) ?>
            <?= $d['licence_ok'] ? '' : '<span class="pill bad">EXPIRED</span>' ?></dd>
          <dt>Bank</dt><dd><?= h($hq['bank_name']) ?> (account hidden)</dd>
          <dt>Account</dt><dd><?= status_badge($hq['account_status']) ?></dd></dl></div>
    <div class="frag-box <?= SITES[$d['site']]['css'] ?>"><?= site_badge($d['site'], true) ?> <code><?= $db ?>.driver_ops</code>
      <dl><dt>Home zone</dt><dd><?= h($ops['home_zone']) ?></dd>
          <dt>Now in</dt><dd><?= h($ops['current_zone'] ?? '-') ?></dd>
          <dt>Vehicle</dt><dd><?= $d['vehicle'] ? h($d['vehicle']['plate_no'] . ' · ' . $d['vehicle']['make_model'] . ' · ' . $d['vehicle']['type_name']) : '-' ?></dd>
          <dt>Rating</dt><dd>★ <?= h($ops['rating_avg']) ?> · <?= $ops['total_jobs'] ?> jobs · <?= h($ops['acceptance_rate']) ?>% accepted</dd></dl></div>
  </div>
</div>

<?php foreach ($current as $j): $next = NEXT_STEP[$j['type']][$j['status']] ?? null; ?>
<div class="card" style="border-left:4px solid var(--brand)">
  <div class="spread">
    <h2>Current job: <?= $j['type'] === 'FOOD' ? '🍜 Food' : '🚗 Ride' ?> #<?= $j['id'] ?> <?= status_badge($j['status']) ?></h2>
    <?php if ($next): ?>
      <form method="post" class="inline"><input type="hidden" name="action" value="advance">
        <input type="hidden" name="type" value="<?= $j['type'] ?>"><input type="hidden" name="id" value="<?= $j['id'] ?>">
        <button class="btn"><?= h(STEP_LABEL[$next]) ?> →</button></form>
    <?php endif; ?>
  </div>
  <p><b>Pickup:</b> <?= h($j['pickup']) ?><br><b>Drop-off:</b> <?= h($j['dropoff']) ?><br>
     <b>Customer:</b> <?= h($j['customer']) ?> (<?= h($j['phone']) ?>) · <?= rm($j['total_amount']) ?> by <?= h(strtolower($j['payment_method'])) ?></p>
</div>
<?php endforeach; ?>

<div class="card">
  <h2>Jobs waiting in <?= h(SITES[$d['site']]['region']) ?> <span class="muted" style="font-weight:400;font-size:.85rem">(read from <code><?= $db ?></code> only, nearest first)</span></h2>
  <?php if ($d['availability'] === 'OFFLINE'): ?>
    <p class="empty">Go online to see jobs.</p>
  <?php elseif ($d['availability'] === 'ON_JOB'): ?>
    <p class="empty">Finish your current job first.</p>
  <?php elseif (!$jobs): ?>
    <p class="empty">No jobs waiting for a <?= h($d['vehicle']['type_name'] ?? 'vehicle') ?> right now. Place an order or book a ride as a customer in this region.</p>
  <?php else: ?>
    <div class="table-wrap"><table class="data">
      <thead><tr><th>Job</th><th>Requested</th><th>Pickup</th><th>Area</th><th class="num">To pickup</th><th class="num">Trip</th><th class="num">You earn</th><th></th></tr></thead>
      <tbody>
      <?php foreach ($jobs as $j): ?>
        <tr>
          <td><?= $j['type'] === 'FOOD' ? '🍜 Food' : '🚗 Ride' ?> #<?= $j['id'] ?></td>
          <td><?= h(substr($j['created'], 0, 16)) ?></td><td><?= h($j['pickup']) ?></td><td><?= h($j['area']) ?></td>
          <td class="num"><?= h($j['to_pickup_km']) ?> km</td><td class="num"><?= h($j['distance_km']) ?> km</td>
          <td class="num"><?= rm($j['earning']) ?></td>
          <td><form method="post" class="inline"><input type="hidden" name="action" value="accept">
              <input type="hidden" name="type" value="<?= $j['type'] ?>"><input type="hidden" name="id" value="<?= $j['id'] ?>">
              <button class="btn small">Accept</button></form></td>
        </tr>
      <?php endforeach; ?>
      </tbody>
    </table></div>
  <?php endif; ?>
</div>

<div class="card">
  <h2>Completed jobs · earned <?= rm($earned) ?></h2>
  <div class="table-wrap"><table class="data">
    <thead><tr><th>Job</th><th>Finished</th><th class="num">Earning</th></tr></thead>
    <tbody>
    <?php foreach ($done as $j): ?>
      <tr><td><?= $j['type'] === 'FOOD' ? '🍜 Food' : '🚗 Ride' ?> #<?= $j['id'] ?></td><td><?= h($j['finished']) ?></td><td class="num"><?= rm($j['earning']) ?></td></tr>
    <?php endforeach; ?>
    </tbody>
  </table></div>
  <?php if (!$done): ?><p class="empty">No completed jobs yet.</p><?php endif; ?>
</div>
<?php page_end();
