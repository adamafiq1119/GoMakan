<?php
require __DIR__ . '/lib/bootstrap.php';

if (is_post()) {
    try {
        switch (post('action')) {
            case 'update_promo':
                $value = (float) post('discount_value');
                $n = run('UPDATE grab_hq.promo SET discount_value = ?, is_active = ? WHERE promo_code = ?',
                         [money2($value), post('is_active') === '1' ? 1 : 0, post('promo_code')]);
                flash('ok', $n
                    ? 'Updated <b>' . h(post('promo_code')) . '</b> once, at HQ (Site C). The replication triggers copied the change to Site A and Site B in the same transaction - see the table below.'
                    : 'Nothing changed (same values as before).');
                break;
            case 'damage_a':
                run('UPDATE grab_site_a.fare_rate SET per_km = per_km + 1.11 ORDER BY fare_id LIMIT 1');
                flash('error', 'Simulated failure: one fare rate was changed <b>directly at Site A</b>, bypassing HQ. Its copy no longer matches.');
                break;
            case 'damage_b':
                $code = val("SELECT promo_code FROM grab_site_b.promo
                             WHERE promo_code NOT IN (SELECT promo_code FROM grab_site_b.food_order   WHERE promo_code IS NOT NULL)
                               AND promo_code NOT IN (SELECT promo_code FROM grab_site_b.ride_booking WHERE promo_code IS NOT NULL)
                             ORDER BY promo_code LIMIT 1");
                if (!$code) throw new AppError('No unused promo left at Site B to delete.');
                run('DELETE FROM grab_site_b.promo WHERE promo_code = ?', [$code]);
                flash('error', 'Simulated failure: promo <b>' . h($code) . '</b> was lost <b>at Site B only</b>.');
                break;
            case 'resync':
                $site = post('site') === 'B' ? 'B' : 'A';
                run('CALL grab_hq.sp_resync_replicas(?)', [$site]);
                flash('ok', 'Ran <code>CALL grab_hq.sp_resync_replicas(\'' . $site . '\')</code>: ' . site_badge($site, true) . ' was rebuilt from the HQ primary copies.');
                break;
        }
    } catch (AppError | PDOException $e) {
        flash('error', h($e instanceof AppError ? $e->getMessage() : db_message($e)));
    }
    redirect('replication.php');
}

$status = rows('SELECT * FROM replica_status');
$promos = rows('SELECT h.promo_code, h.discount_type, h.discount_value AS hq, a.discount_value AS site_a, b.discount_value AS site_b,
                       h.is_active AS hq_active, a.is_active AS a_active, b.is_active AS b_active
                FROM grab_hq.promo h
                LEFT JOIN grab_site_a.promo a USING (promo_code)
                LEFT JOIN grab_site_b.promo b USING (promo_code) ORDER BY h.promo_code');
$fares = rows('SELECT h.fare_id, h.region_id, t.type_name, h.per_km AS hq, a.per_km AS site_a, b.per_km AS site_b
               FROM grab_hq.fare_rate h JOIN grab_hq.vehicle_type t USING (vehicle_type_id)
               LEFT JOIN grab_site_a.fare_rate a USING (fare_id)
               LEFT JOIN grab_site_b.fare_rate b USING (fare_id) ORDER BY h.fare_id');
$log = rows('SELECT log_id, table_name, operation, row_key, target_sites, logged_at FROM grab_hq.replication_log ORDER BY log_id DESC LIMIT 12');

page_start('Replication', 'replication.php');
?>
<p class="intro">Shared tables (region, vehicle_type, fare_rate, promo, customer contact) have their <b>primary copy at HQ</b>
and a replica at each regional site. Triggers on the HQ tables apply every change to both replicas in the same transaction
(synchronous primary-copy replication).</p>

<div class="grid two">
  <div class="card">
    <h2>1. Replica health</h2>
    <table class="data">
      <thead><tr><th>Table</th><th class="num">HQ</th><th class="num">Site A</th><th class="num">Site B</th><th>Status</th></tr></thead>
      <tbody>
      <?php foreach ($status as $r): ?>
        <tr class="<?= $r['status'] === 'IN SYNC' ? '' : 'mismatch' ?>"><td><?= h($r['table_name']) ?></td><td class="num"><?= $r['hq_rows'] ?></td>
            <td class="num"><?= $r['site_a_rows'] ?></td><td class="num"><?= $r['site_b_rows'] ?></td><td><?= status_badge($r['status']) ?></td></tr>
      <?php endforeach; ?>
      </tbody>
    </table>
    <p class="muted" style="font-size:.85rem">Row counts and a checksum of every row are compared (<code>grab_global.replica_status</code>).</p>
  </div>

  <div class="card">
    <h2>2. Change a promo at HQ</h2>
    <form method="post">
      <input type="hidden" name="action" value="update_promo">
      <label>Promo</label>
      <select name="promo_code"><?php foreach ($promos as $p): ?><option value="<?= h($p['promo_code']) ?>"><?= h($p['promo_code']) ?> (<?= h($p['discount_type']) ?>, now <?= h($p['hq']) ?>)</option><?php endforeach; ?></select>
      <div class="grid two" style="gap:10px">
        <div><label>New discount value</label><input type="number" name="discount_value" step="0.01" min="0.01" value="6.00"></div>
        <div><label>Active</label><select name="is_active"><option value="1">Yes</option><option value="0">No</option></select></div>
      </div>
      <p><button class="btn">Update at HQ only</button></p>
    </form>
  </div>
</div>

<div class="card">
  <h2>3. Failure and recovery</h2>
  <p class="muted">Break a replica directly (as if a site crashed or was edited by mistake), watch the health check catch it, then rebuild the site from HQ.</p>
  <div class="row">
    <form method="post" class="inline"><input type="hidden" name="action" value="damage_a"><button class="btn danger">Damage Site A replica</button></form>
    <form method="post" class="inline"><input type="hidden" name="action" value="damage_b"><button class="btn danger">Damage Site B replica</button></form>
    <span style="width:20px"></span>
    <form method="post" class="inline"><input type="hidden" name="action" value="resync"><input type="hidden" name="site" value="A"><button class="btn">Resync Site A</button></form>
    <form method="post" class="inline"><input type="hidden" name="action" value="resync"><input type="hidden" name="site" value="B"><button class="btn">Resync Site B</button></form>
  </div>
</div>

<div class="grid two">
  <div class="card">
    <h2>Promo: the three copies</h2>
    <table class="data">
      <thead><tr><th>Promo</th><th class="num">HQ</th><th class="num">Site A</th><th class="num">Site B</th><th>Active (HQ/A/B)</th></tr></thead>
      <tbody>
      <?php foreach ($promos as $p): $bad = $p['hq'] !== $p['site_a'] || $p['hq'] !== $p['site_b'] || $p['hq_active'] !== $p['a_active'] || $p['hq_active'] !== $p['b_active']; ?>
        <tr class="<?= $bad ? 'mismatch' : '' ?>"><td><?= h($p['promo_code']) ?></td><td class="num"><?= h($p['hq']) ?></td>
            <td class="num"><?= $p['site_a'] ?? '<span class="null">missing</span>' ?></td><td class="num"><?= $p['site_b'] ?? '<span class="null">missing</span>' ?></td>
            <td><?= (int) $p['hq_active'] ?> / <?= h($p['a_active'] ?? '-') ?> / <?= h($p['b_active'] ?? '-') ?></td></tr>
      <?php endforeach; ?>
      </tbody>
    </table>
  </div>
  <div class="card">
    <h2>Fare rate per km: the three copies</h2>
    <table class="data">
      <thead><tr><th>Region</th><th>Vehicle</th><th class="num">HQ</th><th class="num">Site A</th><th class="num">Site B</th></tr></thead>
      <tbody>
      <?php foreach ($fares as $f): $bad = $f['hq'] !== $f['site_a'] || $f['hq'] !== $f['site_b']; ?>
        <tr class="<?= $bad ? 'mismatch' : '' ?>"><td><?= h($f['region_id']) ?></td><td><?= h($f['type_name']) ?></td><td class="num"><?= h($f['hq']) ?></td>
            <td class="num"><?= $f['site_a'] ?? '<span class="null">missing</span>' ?></td><td class="num"><?= $f['site_b'] ?? '<span class="null">missing</span>' ?></td></tr>
      <?php endforeach; ?>
      </tbody>
    </table>
  </div>
</div>

<div class="card">
  <h2>Replication log <span class="muted" style="font-weight:400;font-size:.85rem">(grab_hq.replication_log, newest first)</span></h2>
  <?= table($log) ?>
</div>
<?php page_end();
