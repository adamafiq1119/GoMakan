<?php
require __DIR__ . '/lib/bootstrap.php';

// Queries written against grab_global only - no site, fragment or copy is named
$presets = [
    'revenue' => ['Food revenue by region',
        "SELECT r.region_name, COUNT(*) AS delivered_orders, SUM(o.total_amount) AS revenue,
       ROUND(AVG(o.total_amount), 2) AS avg_order
FROM food_order o
JOIN merchant m USING (merchant_id)
JOIN zone z     USING (zone_id)
JOIN region r   USING (region_id)
WHERE o.status = 'DELIVERED'
GROUP BY r.region_name"],
    'merchants' => ['Top merchants in the whole country',
        "SELECT m.merchant_name, m.cuisine, z.zone_name, COUNT(o.order_id) AS orders,
       COALESCE(SUM(o.total_amount), 0) AS sales, m.rating_avg
FROM merchant m
JOIN zone z USING (zone_id)
LEFT JOIN food_order o ON o.merchant_id = m.merchant_id AND o.status = 'DELIVERED'
GROUP BY m.merchant_id, m.merchant_name, m.cuisine, z.zone_name, m.rating_avg
ORDER BY sales DESC
LIMIT 10"],
    'drivers' => ['Drivers (hybrid fragments joined)',
        "SELECT driver_id, full_name, home_region_id, account_status, licence_expiry,
       availability, rating_avg, total_jobs, acceptance_rate
FROM driver
ORDER BY rating_avg DESC, total_jobs DESC"],
    'roaming' => ['Customers who used both regions',
        "SELECT c.full_name, c.home_region_id,
       COUNT(*) AS jobs, COUNT(DISTINCT fn_site_of_id(j.id)) AS sites_used,
       SUM(j.total) AS spent
FROM customer c
JOIN (SELECT customer_id, order_id AS id, total_amount AS total FROM food_order
      UNION ALL
      SELECT customer_id, ride_id, total_amount FROM ride_booking) j USING (customer_id)
GROUP BY c.customer_id, c.full_name, c.home_region_id
HAVING sites_used = 2"],
    'payments' => ['Payments (HQ) matched with their jobs (sites)',
        "SELECT p.payment_id, p.job_type, p.job_id, fn_site_of_id(p.job_id) AS job_site,
       p.method, p.status AS payment_status, p.amount,
       COALESCE(o.status, r.status) AS job_status
FROM payment p
LEFT JOIN food_order   o ON p.job_type = 'FOOD' AND o.order_id = p.job_id
LEFT JOIN ride_booking r ON p.job_type = 'RIDE' AND r.ride_id  = p.job_id
ORDER BY p.payment_id DESC
LIMIT 15"],
];
$key = isset($presets[$_GET['q'] ?? '']) ? $_GET['q'] : 'revenue';
[$title, $sql] = $presets[$key];
$result = rows($sql);

// Lookup: where is a given record stored?
$kinds = [
    'order'    => ['food_order',       'order_id',    'Food order'],
    'ride'     => ['ride_booking',     'ride_id',     'Ride'],
    'merchant' => ['merchant',         'merchant_id', 'Merchant'],
    'item'     => ['menu_item',        'item_id',     'Menu item'],
    'address'  => ['customer_address', 'address_id',  'Address'],
];
$lookup = null;
$kind = isset($kinds[$_GET['kind'] ?? '']) ? $_GET['kind'] : 'order';
if (($_GET['id'] ?? '') !== '') {
    [$t, $col, $label] = $kinds[$kind];
    $id = (int) $_GET['id'];
    $record = row("SELECT * FROM `$t` WHERE `$col` = ?", [$id]);
    $site = val('SELECT fn_site_of_id(?)', [$id]);
    $lookup = compact('t', 'col', 'label', 'id', 'record', 'site');
}

$viewDef = val("SELECT view_definition FROM information_schema.views WHERE table_schema = 'grab_global' AND table_name = 'food_order'");

page_start('Transparency', 'transparency.php');
?>
<p class="intro">The application reads through <code>grab_global</code>. Its views join the fragments back together, so a query
never says which site, fragment or copy the data comes from. That is fragmentation, location and replication transparency.</p>

<div class="card">
  <h2>Run a global query</h2>
  <div class="tabs">
    <?php foreach ($presets as $k => [$t]): ?><a href="?q=<?= $k ?>" class="<?= $k === $key ? 'active' : '' ?>"><?= h($t) ?></a><?php endforeach; ?>
  </div>
  <pre class="sql"><?= h($sql) ?></pre>
  <p class="muted">Not one table name above says Site A, Site B or HQ, yet the answer combines all three sites.</p>
  <?= table($result) ?>
</div>

<div class="grid two">
  <div class="card">
    <h2>Where is this record stored?</h2>
    <form method="get" class="row">
      <select name="kind" style="width:auto"><?php foreach ($kinds as $k => [, , $label]): ?>
        <option value="<?= $k ?>" <?= $k === $kind ? 'selected' : '' ?>><?= $label ?></option><?php endforeach; ?></select>
      <input type="number" name="id" value="<?= h($_GET['id'] ?? '1100001') ?>" style="width:140px">
      <button class="btn">Find</button>
    </form>
    <?php if ($lookup): ?>
      <?php if ($lookup['record']): ?>
        <p>The application asked <code>SELECT * FROM grab_global.<?= h($lookup['t']) ?> WHERE <?= h($lookup['col']) ?> = <?= $lookup['id'] ?></code>
           without naming a site. The row is physically stored at <?= site_badge($lookup['site'], true) ?> in
           <code><?= schema($lookup['site']) ?>.<?= h($lookup['t']) ?></code>. The first digit of the id says which site owns it (<code>fn_site_of_id</code>).</p>
        <?= table([$lookup['record']]) ?>
      <?php else: ?>
        <p class="empty"><?= h($lookup['label']) ?> <?= $lookup['id'] ?> does not exist.</p>
      <?php endif; ?>
    <?php endif; ?>
  </div>
  <div class="card">
    <h2>How the global view is built</h2>
    <p class="muted"><code>grab_global.food_order</code> as stored in MySQL:</p>
    <pre class="sql"><?= h(preg_replace('/`grab_site_[ab]`\.`food_order`\.`(\w+)` AS `\w+`,?\s*/', '', (string) $viewDef)) ?></pre>
    <p class="muted" style="font-size:.85rem">The column list is trimmed for readability: the view is
      <code>SELECT … FROM grab_site_a.food_order UNION ALL SELECT … FROM grab_site_b.food_order</code>.</p>
  </div>
</div>
<?php page_end();
