<?php
require __DIR__ . '/lib/bootstrap.php';

// per-site figures: read each fragment directly to show how data is spread
$sites = [];
foreach (['A', 'B'] as $s) {
    $db = schema($s);
    $sites[$s] = row("SELECT
        (SELECT COUNT(*) FROM $db.food_order)                                         AS orders,
        (SELECT COUNT(*) FROM $db.ride_booking)                                       AS rides,
        (SELECT COUNT(*) FROM $db.merchant)                                           AS merchants,
        (SELECT COUNT(*) FROM $db.driver_ops WHERE availability <> 'OFFLINE')         AS drivers_online,
        (SELECT COUNT(*) FROM $db.zone)                                               AS zones,
        (SELECT COUNT(*) FROM $db.food_order WHERE status NOT IN ('DELIVERED','CANCELLED'))
      + (SELECT COUNT(*) FROM $db.ride_booking WHERE status NOT IN ('COMPLETED','CANCELLED')) AS active_jobs");
}
$hq = row("SELECT (SELECT COUNT(*) FROM grab_hq.customer)        AS customers,
                  (SELECT COUNT(*) FROM grab_hq.driver_profile)  AS drivers,
                  (SELECT COUNT(*) FROM grab_hq.payment)         AS payments,
                  (SELECT COALESCE(SUM(amount),0) FROM grab_hq.payment WHERE status = 'SUCCESS') AS collected");

// global figures: one query each through grab_global, no site named
$kpi = row("SELECT
    (SELECT COUNT(*) FROM food_order   WHERE status = 'DELIVERED') AS delivered,
    (SELECT COUNT(*) FROM ride_booking WHERE status = 'COMPLETED') AS completed,
    (SELECT COALESCE(SUM(amount),0) FROM payment WHERE status = 'SUCCESS') AS revenue,
    (SELECT ROUND(AVG(driver_score),2) FROM rating) AS avg_rating");

$recent = rows("SELECT * FROM (
      SELECT 'FOOD' AS type, o.order_id AS id, o.order_time AS at, c.full_name AS customer,
             m.merchant_name AS detail, o.total_amount AS total, o.status
      FROM food_order o JOIN customer c USING (customer_id) JOIN merchant m USING (merchant_id)
    UNION ALL
      SELECT 'RIDE', r.ride_id, r.request_time, c.full_name,
             CONCAT(r.pickup_address, ' → ', r.dropoff_address), r.total_amount, r.status
      FROM ride_booking r JOIN customer c USING (customer_id)
) j ORDER BY at DESC LIMIT 10");

$replicas = rows('SELECT * FROM replica_status');

page_start('Dashboard', 'index.php');
?>
<p class="intro">GoMakan runs on three database sites. Each region keeps its own orders, rides, merchants and drivers;
HQ keeps the master copies of shared data, sensitive driver and customer data, and every payment.</p>

<div class="grid three">
<?php foreach (['A' => 'Parit Raja · Batu Pahat · Ayer Hitam · Kluang · Yong Peng · Sri Gading',
                'B' => 'Bangsar · Petaling Jaya · Subang Jaya · Cheras · Shah Alam · Bukit Bintang'] as $s => $areas):
      $x = $sites[$s]; ?>
  <div class="card site-card <?= SITES[$s]['css'] ?>">
    <div class="spread"><h2><?= SITES[$s]['name'] ?> · <?= SITES[$s]['region'] ?></h2><?= site_badge($s) ?></div>
    <div class="schema"><?= SITES[$s]['schema'] ?></div>
    <div class="muted" style="font-size:.82rem;margin-top:4px"><?= h($areas) ?></div>
    <div class="stats">
      <div class="stat"><b><?= $x['orders'] ?></b><span>food orders</span></div>
      <div class="stat"><b><?= $x['rides'] ?></b><span>rides</span></div>
      <div class="stat"><b><?= $x['merchants'] ?></b><span>merchants in <?= $x['zones'] ?> zones</span></div>
      <div class="stat"><b><?= $x['drivers_online'] ?></b><span>drivers online</span></div>
      <div class="stat"><b><?= $x['active_jobs'] ?></b><span>jobs in progress</span></div>
    </div>
  </div>
<?php endforeach; ?>
  <div class="card site-card site-c">
    <div class="spread"><h2>Site C · HQ</h2><?= site_badge('C') ?></div>
    <div class="schema">grab_hq</div>
    <div class="muted" style="font-size:.82rem;margin-top:4px">Primary copies · customers · driver KYC · payments</div>
    <div class="stats">
      <div class="stat"><b><?= $hq['customers'] ?></b><span>customer accounts</span></div>
      <div class="stat"><b><?= $hq['drivers'] ?></b><span>driver profiles</span></div>
      <div class="stat"><b><?= $hq['payments'] ?></b><span>payments</span></div>
      <div class="stat"><b><?= rm($hq['collected']) ?></b><span>collected</span></div>
    </div>
  </div>
</div>

<div class="grid four">
  <div class="card kpi"><b><?= $kpi['delivered'] ?></b><span>orders delivered (all regions)</span></div>
  <div class="card kpi"><b><?= $kpi['completed'] ?></b><span>rides completed (all regions)</span></div>
  <div class="card kpi"><b><?= rm($kpi['revenue']) ?></b><span>successful payments</span></div>
  <div class="card kpi"><b><?= h($kpi['avg_rating']) ?> ★</b><span>average driver rating</span></div>
</div>

<div class="grid two">
  <div class="card">
    <h2>Latest activity <span class="muted" style="font-weight:400;font-size:.85rem">(from grab_global, both sites)</span></h2>
    <div class="table-wrap"><table class="data">
      <thead><tr><th>Job</th><th>Stored at</th><th>Customer</th><th>Detail</th><th class="num">Total</th><th>Status</th></tr></thead>
      <tbody>
      <?php foreach ($recent as $r): ?>
        <tr>
          <td><?= $r['type'] === 'FOOD' ? '🍜' : '🚗' ?> #<?= h($r['id']) ?><br><span class="muted"><?= h(substr($r['at'], 0, 16)) ?></span></td>
          <td><?= site_badge(site_of_id($r['id'])) ?></td>
          <td><?= h($r['customer']) ?></td>
          <td><?= h($r['detail']) ?></td>
          <td class="num"><?= rm($r['total']) ?></td>
          <td><?= status_badge($r['status']) ?></td>
        </tr>
      <?php endforeach; ?>
      </tbody>
    </table></div>
  </div>
  <div class="card">
    <h2>Replica health</h2>
    <p class="muted" style="margin-top:-6px">Copies of the shared tables at Site A and B compared with HQ.</p>
    <table class="data">
      <thead><tr><th>Table</th><th class="num">HQ</th><th class="num">Site A</th><th class="num">Site B</th><th>Status</th></tr></thead>
      <tbody>
      <?php foreach ($replicas as $r): ?>
        <tr><td><?= h($r['table_name']) ?></td><td class="num"><?= $r['hq_rows'] ?></td><td class="num"><?= $r['site_a_rows'] ?></td>
            <td class="num"><?= $r['site_b_rows'] ?></td><td><?= status_badge($r['status']) ?></td></tr>
      <?php endforeach; ?>
      </tbody>
    </table>
    <p><a href="replication.php">Open the replication panel →</a></p>
  </div>
</div>
<?php page_end();
