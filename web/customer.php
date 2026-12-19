<?php
require __DIR__ . '/lib/bootstrap.php';

if (is_post()) {
    try {
        switch (post('action')) {
            case 'act_as':
                $_SESSION['customer_id'] = (int) post('customer_id');
                break;
            case 'switch':
                unset($_SESSION['customer_id']);
                break;
            case 'cancel':
                cancel_job((int) $_SESSION['customer_id'], post('type') === 'RIDE' ? 'RIDE' : 'FOOD', (int) post('id'));
                flash('ok', 'Cancelled. Any card or e-wallet payment was refunded at HQ (Site C).');
                break;
        }
    } catch (AppError | PDOException $e) {
        flash('error', h($e instanceof AppError ? $e->getMessage() : db_message($e)));
    }
    redirect('customer.php' . (isset($_GET['region']) ? '?region=' . urlencode($_GET['region']) : ''));
}

$cid = $_SESSION['customer_id'] ?? null;
page_start('Order food', 'customer.php');

if (!$cid):
    $customers = rows('SELECT c.customer_id, c.full_name, c.phone, r.region_name, c.wallet_balance, c.account_status
                       FROM customer c JOIN region r ON r.region_id = c.home_region_id ORDER BY c.customer_id');
?>
<p class="intro">Choose a customer to act as. (Demo mode - every sample account's password is <code>Password@123</code>.)
Customer accounts are stored once at HQ; Site A and Site B only hold a copy of the name and phone.</p>
<div class="card">
  <div class="table-wrap"><table class="data">
    <thead><tr><th>#</th><th>Name</th><th>Phone</th><th>Home region</th><th class="num">E-wallet</th><th>Status</th><th></th></tr></thead>
    <tbody>
    <?php foreach ($customers as $c): ?>
      <tr>
        <td><?= $c['customer_id'] ?></td><td><?= h($c['full_name']) ?></td><td><?= h($c['phone']) ?></td>
        <td><?= h($c['region_name']) ?></td><td class="num"><?= rm($c['wallet_balance']) ?></td>
        <td><?= status_badge($c['account_status']) ?></td>
        <td><form method="post" class="inline"><input type="hidden" name="action" value="act_as">
            <input type="hidden" name="customer_id" value="<?= $c['customer_id'] ?>">
            <button class="btn small">Act as</button></form></td>
      </tr>
    <?php endforeach; ?>
    </tbody>
  </table></div>
</div>
<?php
    page_end();
    exit;
endif;

$c = row('SELECT c.*, r.region_name FROM customer c JOIN region r ON r.region_id = c.home_region_id WHERE customer_id = ?', [$cid]);
$region = $_GET['region'] ?? $c['home_region_id'];
$regions = rows('SELECT * FROM region ORDER BY region_id');
if (!in_array($region, array_column($regions, 'region_id'), true)) $region = $c['home_region_id'];

$addresses = rows('SELECT a.*, z.zone_name, z.region_id FROM customer_address a JOIN zone z USING (zone_id)
                   WHERE a.customer_id = ? ORDER BY a.address_id', [$cid]);
$merchants = rows('SELECT m.*, z.zone_name, (SELECT COUNT(*) FROM menu_item i WHERE i.merchant_id = m.merchant_id AND i.is_available = 1) AS items
                   FROM merchant m JOIN zone z USING (zone_id) WHERE z.region_id = ? ORDER BY m.is_open DESC, m.rating_avg DESC', [$region]);
$jobs = rows("SELECT * FROM (
        SELECT 'FOOD' AS type, o.order_id AS id, o.order_time AS at, m.merchant_name AS detail,
               o.total_amount AS total, o.payment_method, o.status, o.promo_code
        FROM food_order o JOIN merchant m USING (merchant_id) WHERE o.customer_id = ?
      UNION ALL
        SELECT 'RIDE', r.ride_id, r.request_time, CONCAT(r.pickup_address, ' → ', r.dropoff_address),
               r.total_amount, r.payment_method, r.status, r.promo_code
        FROM ride_booking r WHERE r.customer_id = ?
    ) j ORDER BY at DESC", [$cid, $cid]);
?>
<div class="grid two">
  <div class="card">
    <div class="spread">
      <h2><?= h($c['full_name']) ?></h2>
      <form method="post" class="inline"><input type="hidden" name="action" value="switch"><button class="btn secondary small">Switch customer</button></form>
    </div>
    <div class="row"><?= status_badge($c['account_status']) ?> <span class="muted"><?= h($c['phone']) ?> · <?= h($c['email']) ?></span></div>
    <div class="stats">
      <div class="stat"><b><?= rm($c['wallet_balance']) ?></b><span>e-wallet (kept at HQ only)</span></div>
      <div class="stat"><b><?= h($c['region_name']) ?></b><span>home region</span></div>
    </div>
  </div>
  <div class="card">
    <h2>My addresses</h2>
    <p class="muted" style="margin-top:-6px">Each address is stored at the site of its region.</p>
    <?php foreach ($addresses as $a): ?>
      <div class="menu-item"><div><b><?= h($a['label']) ?></b> · <?= h($a['address_line']) ?></div><?= site_badge(site_of_id($a['address_id'])) ?></div>
    <?php endforeach; ?>
    <?php if (!$addresses): ?><p class="empty">No saved address yet - add one when you order.</p><?php endif; ?>
  </div>
</div>

<div class="card">
  <div class="spread">
    <h2>Restaurants</h2>
    <div class="tabs" style="margin:0">
      <?php foreach ($regions as $r): ?>
        <a href="?region=<?= h($r['region_id']) ?>" class="<?= $r['region_id'] === $region ? 'active' : '' ?>"><?= h($r['region_name']) ?></a>
      <?php endforeach; ?>
    </div>
  </div>
  <p class="muted">Listed from <code>grab_global.merchant</code>; these merchants are stored at <?= site_badge(site_of_region($region), true) ?></p>
  <div class="grid three">
  <?php foreach ($merchants as $m): ?>
    <a class="card tight merchant" href="order.php?merchant=<?= $m['merchant_id'] ?>">
      <span class="spread"><span class="name"><?= h($m['merchant_name']) ?></span>
        <?= $m['is_open'] ? status_badge('OPEN') : '<span class="pill bad">CLOSED</span>' ?></span>
      <span class="muted"><?= h($m['cuisine']) ?> · <?= h($m['zone_name']) ?></span>
      <span class="muted"><?= $m['rating_avg'] ? '★ ' . h($m['rating_avg']) : 'No ratings yet' ?> · <?= $m['items'] ?> items ·
        <?= h(substr($m['open_time'], 0, 5)) ?>–<?= h(substr($m['close_time'], 0, 5)) ?></span>
    </a>
  <?php endforeach; ?>
  </div>
</div>

<div class="card">
  <h2>My orders and rides <span class="muted" style="font-weight:400;font-size:.85rem">(both regions, one query through grab_global)</span></h2>
  <div class="table-wrap"><table class="data">
    <thead><tr><th>Job</th><th>Stored at</th><th>Time</th><th>Detail</th><th>Promo</th><th>Payment</th><th class="num">Total</th><th>Status</th><th></th></tr></thead>
    <tbody>
    <?php foreach ($jobs as $j): ?>
      <tr>
        <td><?= $j['type'] === 'FOOD' ? '🍜 Food' : '🚗 Ride' ?> #<?= $j['id'] ?></td>
        <td><?= site_badge(site_of_id($j['id'])) ?></td>
        <td><?= h(substr($j['at'], 0, 16)) ?></td>
        <td><?= h($j['detail']) ?></td>
        <td><?= h($j['promo_code']) ?></td>
        <td><?= h($j['payment_method']) ?></td>
        <td class="num"><?= rm($j['total']) ?></td>
        <td><?= status_badge($j['status']) ?></td>
        <td><?php if (in_array($j['status'], ['PLACED', 'REQUESTED'], true)): ?>
          <form method="post" class="inline" onsubmit="return confirm('Cancel this <?= strtolower($j['type']) ?>?')">
            <input type="hidden" name="action" value="cancel"><input type="hidden" name="type" value="<?= $j['type'] ?>">
            <input type="hidden" name="id" value="<?= $j['id'] ?>"><button class="btn danger small">Cancel</button></form>
        <?php endif; ?></td>
      </tr>
    <?php endforeach; ?>
    </tbody>
  </table></div>
  <?php if (!$jobs): ?><p class="empty">No orders yet.</p><?php endif; ?>
</div>
<?php page_end();
