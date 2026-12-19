<?php
require __DIR__ . '/lib/bootstrap.php';

$cid = $_SESSION['customer_id'] ?? null;
if (!$cid) {
    flash('info', 'Pick a customer to act as first.');
    redirect('customer.php');
}
$merchantId = (int) ($_GET['merchant'] ?? 0);
$m = row('SELECT m.*, z.zone_name, z.region_id, z.surge_multiplier, r.region_name
          FROM merchant m JOIN zone z USING (zone_id) JOIN region r ON r.region_id = z.region_id
          WHERE m.merchant_id = ?', [$merchantId]);
if (!$m) {
    flash('error', 'Merchant not found.');
    redirect('customer.php');
}
$site = site_of_id($merchantId);

if (is_post()) {
    try {
        $newAddress = post('address_id') === 'new'
            ? ['zone_id' => (int) post('new_zone_id'), 'line' => (string) post('new_address')]
            : null;
        $orderId = place_food_order((int) $cid, $merchantId, (array) ($_POST['qty'] ?? []),
                                    $newAddress ? null : (int) post('address_id'), $newAddress,
                                    (string) post('promo'), (string) post('payment_method'));
        $o = row('SELECT * FROM food_order WHERE order_id = ?', [$orderId]);
        flash('ok', sprintf(
            'Order <b>#%d</b> placed: %s subtotal + %s delivery − %s discount = <b>%s</b>.<br>'
            . 'Stored at %s in <code>%s.food_order</code>%s',
            $orderId, rm($o['subtotal']), rm($o['delivery_fee']), rm($o['discount_amount']), rm($o['total_amount']),
            site_badge($site, true), schema($site),
            $o['payment_method'] === 'CASH' ? '; cash is collected on delivery.'
                : '; payment recorded at ' . site_badge('C', true) . ' in <code>grab_hq.payment</code>.'));
        redirect('customer.php?region=' . urlencode($m['region_id']));
    } catch (AppError | PDOException $e) {
        flash('error', h($e instanceof AppError ? $e->getMessage() : db_message($e)));
        redirect('order.php?merchant=' . $merchantId);
    }
}

$items = rows('SELECT * FROM menu_item WHERE merchant_id = ? ORDER BY category, item_name', [$merchantId]);
$addresses = rows('SELECT a.*, z.zone_name FROM customer_address a JOIN zone z USING (zone_id)
                   WHERE a.customer_id = ? AND z.region_id = ? ORDER BY a.is_default DESC, a.address_id', [$cid, $m['region_id']]);
$zones = rows('SELECT * FROM zone WHERE region_id = ? ORDER BY zone_name', [$m['region_id']]);
$promos = rows("SELECT * FROM promo WHERE is_active = 1 AND service_scope IN ('FOOD','ALL') AND CURDATE() BETWEEN valid_from AND valid_to");
$wallet = val('SELECT wallet_balance FROM customer WHERE customer_id = ?', [$cid]);
$fee = fare_rate($m['region_id'], 1);

page_start($m['merchant_name'], 'customer.php');
?>
<p><a href="customer.php?region=<?= h($m['region_id']) ?>">← Back to restaurants</a></p>
<form method="post">
<div class="grid two">
  <div class="card">
    <div class="spread"><h2><?= h($m['merchant_name']) ?></h2><?= site_badge($site, true) ?></div>
    <p class="muted"><?= h($m['cuisine']) ?> · <?= h($m['address_line']) ?><br>
      Open <?= h(substr($m['open_time'], 0, 5)) ?>–<?= h(substr($m['close_time'], 0, 5)) ?>
      · <?= $m['rating_avg'] ? '★ ' . h($m['rating_avg']) : 'no ratings yet' ?>
      <?= $m['is_open'] ? '' : ' · <span class="pill bad">CLOSED</span>' ?></p>
    <?php $cat = null; foreach ($items as $it): ?>
      <?php if ($it['category'] !== $cat): $cat = $it['category']; ?><h3><?= h($cat) ?></h3><?php endif; ?>
      <div class="menu-item">
        <div><?= h($it['item_name']) ?><br><span class="muted"><?= rm($it['price']) ?></span>
          <?= $it['is_available'] ? '' : ' <span class="pill muted">sold out</span>' ?></div>
        <input class="qty" type="number" name="qty[<?= $it['item_id'] ?>]" min="0" max="50" value="0"
               <?= $it['is_available'] && $m['is_open'] ? '' : 'disabled' ?>>
      </div>
    <?php endforeach; ?>
  </div>

  <div class="card">
    <h2>Checkout</h2>
    <label>Deliver to</label>
    <select name="address_id" id="address_id" onchange="document.getElementById('newaddr').style.display = this.value === 'new' ? 'block' : 'none'">
      <?php foreach ($addresses as $a): ?>
        <option value="<?= $a['address_id'] ?>"><?= h($a['label']) ?> · <?= h($a['address_line']) ?> (<?= h($a['zone_name']) ?>)</option>
      <?php endforeach; ?>
      <option value="new" <?= $addresses ? '' : 'selected' ?>>+ New address in <?= h($m['region_name']) ?>…</option>
    </select>
    <div id="newaddr" style="display:<?= $addresses ? 'none' : 'block' ?>">
      <label>Area</label>
      <select name="new_zone_id"><?php foreach ($zones as $z): ?><option value="<?= $z['zone_id'] ?>"><?= h($z['zone_name']) ?> (<?= h($z['postcode']) ?>)</option><?php endforeach; ?></select>
      <label>Full address</label>
      <input type="text" name="new_address" placeholder="e.g. No. 5, Jalan Bunga Raya, Taman Universiti">
      <p class="muted" style="font-size:.82rem">A new address is saved at <?= site_badge($site, true) ?>, the same site as this restaurant.</p>
    </div>

    <label>Promo code (optional)</label>
    <input type="text" name="promo" placeholder="e.g. MAKANJIMAT" list="promos">
    <datalist id="promos"><?php foreach ($promos as $p): ?><option value="<?= h($p['promo_code']) ?>"><?= h($p['description']) ?></option><?php endforeach; ?></datalist>

    <label>Payment</label>
    <select name="payment_method">
      <option value="EWALLET">E-wallet (balance <?= rm($wallet) ?>)</option>
      <option value="CARD">Card</option>
      <option value="CASH">Cash on delivery</option>
    </select>

    <p class="muted" style="font-size:.85rem;margin-top:14px">
      Delivery fee = (<?= rm($fee['base_fare']) ?> + <?= rm($fee['per_km']) ?>/km) × surge <?= h($m['surge_multiplier']) ?>
      in <?= h($m['zone_name']) ?>. Distance is worked out from the restaurant and address locations.</p>
    <button class="btn" <?= $m['is_open'] ? '' : 'disabled' ?>>Place order</button>
  </div>
</div>
</form>
<?php page_end();
