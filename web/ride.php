<?php
require __DIR__ . '/lib/bootstrap.php';

$cid = $_SESSION['customer_id'] ?? null;
if (!$cid) {
    flash('info', 'Pick a customer to act as first, then book a ride.');
    redirect('customer.php');
}

$quote = null;
$form = $_SESSION['ride_form'] ?? ['pickup_zone' => '', 'dropoff_zone' => '', 'vehicle_type' => 2,
                                    'pickup_address' => '', 'dropoff_address' => '', 'promo' => '', 'payment_method' => 'EWALLET'];
if (is_post()) {
    $form = [
        'pickup_zone'     => (int) post('pickup_zone'),
        'dropoff_zone'    => (int) post('dropoff_zone'),
        'vehicle_type'    => (int) post('vehicle_type'),
        'pickup_address'  => (string) post('pickup_address'),
        'dropoff_address' => (string) post('dropoff_address'),
        'promo'           => (string) post('promo'),
        'payment_method'  => (string) post('payment_method'),
    ];
    $_SESSION['ride_form'] = $form;
    try {
        $quote = quote_ride((int) $cid, $form['pickup_zone'], $form['dropoff_zone'], $form['vehicle_type'],
                            $form['promo'], $form['payment_method']);
        if (post('action') === 'book') {
            $rideId = book_ride((int) $cid, $quote, $form['pickup_address'], $form['dropoff_address']);
            unset($_SESSION['ride_form']);
            flash('ok', sprintf('Ride <b>#%d</b> requested (%s, about %s). Stored at %s in <code>%s.ride_booking</code>. '
                . 'A driver in that region can now accept it on the <a href="driver.php">Driver jobs</a> page.',
                $rideId, h($quote['vehicle']['type_name']), rm($quote['total']),
                site_badge($quote['site'], true), schema($quote['site'])));
            redirect('customer.php?region=' . urlencode($quote['region_id']));
        }
    } catch (AppError | PDOException $e) {
        flash('error', h($e instanceof AppError ? $e->getMessage() : db_message($e)));
        redirect('ride.php');
    }
}

$zones = rows('SELECT z.*, r.region_name FROM zone z JOIN region r USING (region_id) ORDER BY r.region_name, z.zone_name');
$types = rows("SELECT * FROM vehicle_type WHERE service_scope IN ('RIDE','BOTH') ORDER BY vehicle_type_id");
$wallet = val('SELECT wallet_balance FROM customer WHERE customer_id = ?', [$cid]);

function zone_select(string $name, array $zones, $selected): string
{
    $html = '<select name="' . $name . '" required><option value="">Choose an area…</option>';
    $group = null;
    foreach ($zones as $z) {
        if ($z['region_name'] !== $group) {
            $html .= ($group ? '</optgroup>' : '') . '<optgroup label="' . h($z['region_name']) . '">';
            $group = $z['region_name'];
        }
        $sel = (int) $selected === (int) $z['zone_id'] ? ' selected' : '';
        $surge = (float) $z['surge_multiplier'] > 1 ? ' · surge ×' . $z['surge_multiplier'] : '';
        $html .= '<option value="' . $z['zone_id'] . '"' . $sel . '>' . h($z['zone_name']) . $surge . '</option>';
    }
    return $html . '</optgroup></select>';
}

page_start('Book a ride', 'ride.php');
?>
<p class="intro">A ride is stored at the site of its <b>pickup</b> area (derived horizontal fragmentation), so pickup and drop-off
must be in the same region. The fare uses that region's rate from the replicated <code>fare_rate</code> table.</p>
<form method="post">
<div class="grid two">
  <div class="card">
    <h2>Where to?</h2>
    <label>Pickup area</label><?= zone_select('pickup_zone', $zones, $form['pickup_zone']) ?>
    <label>Pickup address</label><input type="text" name="pickup_address" value="<?= h($form['pickup_address']) ?>" placeholder="e.g. UTHM Main Gate">
    <label>Drop-off area</label><?= zone_select('dropoff_zone', $zones, $form['dropoff_zone']) ?>
    <label>Drop-off address</label><input type="text" name="dropoff_address" value="<?= h($form['dropoff_address']) ?>" placeholder="e.g. Terminal Bas Batu Pahat">
    <label>Car type</label>
    <select name="vehicle_type">
      <?php foreach ($types as $t): ?>
        <option value="<?= $t['vehicle_type_id'] ?>" <?= (int) $form['vehicle_type'] === (int) $t['vehicle_type_id'] ? 'selected' : '' ?>>
          <?= h($t['type_name']) ?> (<?= $t['seat_capacity'] ?> seats)</option>
      <?php endforeach; ?>
    </select>
    <label>Promo code (optional)</label><input type="text" name="promo" value="<?= h($form['promo']) ?>" placeholder="e.g. RIDE20">
    <label>Payment</label>
    <select name="payment_method">
      <?php foreach (['EWALLET' => 'E-wallet (balance ' . rm($wallet) . ')', 'CARD' => 'Card', 'CASH' => 'Cash'] as $k => $v): ?>
        <option value="<?= $k ?>" <?= $form['payment_method'] === $k ? 'selected' : '' ?>><?= h($v) ?></option>
      <?php endforeach; ?>
    </select>
    <p style="margin-top:14px"><button class="btn secondary" name="action" value="quote">Get fare</button></p>
  </div>

  <div class="card">
    <h2>Fare</h2>
    <?php if ($quote): ?>
      <table class="data">
        <tr><td>Route</td><td><?= h($quote['pickup']['zone_name']) ?> → <?= h($quote['dropoff']['zone_name']) ?></td></tr>
        <tr><td>Distance / time</td><td><?= h($quote['km']) ?> km · about <?= $quote['minutes'] ?> min</td></tr>
        <tr><td>Car</td><td><?= h($quote['vehicle']['type_name']) ?></td></tr>
        <tr><td>Surge at pickup</td><td>× <?= h($quote['surge']) ?></td></tr>
        <tr><td>Fare</td><td><?= rm($quote['fare']) ?></td></tr>
        <tr><td>Promo</td><td><?= $quote['promo'] ? h($quote['promo']) . ' − ' . rm($quote['discount']) : '-' ?></td></tr>
        <tr><td><b>Total</b></td><td><b><?= rm($quote['total']) ?></b></td></tr>
        <tr><td>Will be stored at</td><td><?= site_badge($quote['site'], true) ?> <code><?= schema($quote['site']) ?>.ride_booking</code></td></tr>
      </table>
      <p style="margin-top:14px"><button class="btn" name="action" value="book">Confirm booking</button></p>
    <?php else: ?>
      <p class="empty">Fill in the trip and press <b>Get fare</b>.</p>
    <?php endif; ?>
  </div>
</div>
</form>
<?php page_end();
