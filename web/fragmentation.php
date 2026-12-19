<?php
require __DIR__ . '/lib/bootstrap.php';

$horizontal = array_column(rows("SELECT DISTINCT global_table FROM fragment_catalog
                                 WHERE frag_type IN ('PRIMARY HORIZONTAL','DERIVED HORIZONTAL') ORDER BY global_table"), 'global_table');
$table = in_array($_GET['table'] ?? '', $horizontal, true) ? $_GET['table'] : 'food_order';

// "try it" demos: each runs inside a transaction that is always rolled back
$demo = null;
if (is_post()) {
    $tests = [
        'wrong_zone' => ['A Klang Valley zone (KLV) inserted into Site A',
            "INSERT INTO grab_site_a.zone (region_id, zone_name, postcode, latitude, longitude) VALUES ('KLV', 'Ampang', '68000', 3.15, 101.76)"],
        'wrong_ride' => ['A ride with a Bangsar (Site B) pickup inserted into Site A',
            "INSERT INTO grab_site_a.ride_booking (customer_id, vehicle_type_id, pickup_zone_id, dropoff_zone_id, pickup_address, dropoff_address, distance_km, duration_min)
             VALUES (1, 2, 201, 101, 'Bangsar', 'Parit Raja', 5.00, 10)"],
        'right_zone' => ['A Johor zone (JHR) inserted into Site A',
            "INSERT INTO grab_site_a.zone (region_id, zone_name, postcode, latitude, longitude) VALUES ('JHR', 'Senggarang', '83200', 1.72, 102.98)"],
    ];
    $key = post('demo');
    if (isset($tests[$key])) {
        [$label, $sql] = $tests[$key];
        $pdo = db();
        $pdo->beginTransaction();
        try {
            $pdo->exec($sql);
            $demo = ['ok', $label, $sql, 'Accepted - the row belongs to this fragment. (Rolled back, nothing was saved.)'];
        } catch (PDOException $e) {
            $demo = ['error', $label, $sql, 'Rejected - ' . db_message($e)];
        }
        $pdo->rollBack();
    }
}

$catalog = rows('SELECT * FROM fragment_catalog ORDER BY global_table, site_code');
$pred = array_values(array_filter($catalog, fn($r) => $r['global_table'] === $table));
$frag = [];
foreach (['A', 'B'] as $s) {
    $db = schema($s);
    $frag[$s] = ['count' => val("SELECT COUNT(*) FROM $db.`$table`"), 'rows' => rows("SELECT * FROM $db.`$table` LIMIT 8")];
}
$total = val("SELECT COUNT(*) FROM `$table`");

function columns(string $schema, string $table): array
{
    return array_column(rows('SELECT column_name AS c FROM information_schema.columns
                              WHERE table_schema = ? AND table_name = ? ORDER BY ordinal_position', [$schema, $table]), 'c');
}

page_start('Fragmentation', 'fragmentation.php');
?>
<p class="intro">Each regional table is split by region. Johor rows live only at Site A, Klang Valley rows only at Site B.
The fragment predicate is enforced in the database itself (CHECK on <code>zone</code> + local foreign keys).</p>

<div class="card">
  <h2>Horizontal fragmentation</h2>
  <div class="tabs">
    <?php foreach ($horizontal as $t): ?><a href="?table=<?= h($t) ?>" class="<?= $t === $table ? 'active' : '' ?>"><?= h($t) ?></a><?php endforeach; ?>
  </div>
  <table class="data">
    <thead><tr><th>Fragment</th><th>Stored at</th><th>Type</th><th>Definition</th><th class="num">Rows</th></tr></thead>
    <tbody>
    <?php foreach ($pred as $p): ?>
      <tr><td><?= h($p['fragment_name']) ?></td><td><?= site_badge($p['site_code'], true) ?> <code><?= h($p['schema_name']) ?>.<?= h($p['local_table']) ?></code></td>
          <td><?= h($p['frag_type']) ?></td><td><code><?= h($p['predicate']) ?></code></td><td class="num"><?= $frag[$p['site_code']]['count'] ?></td></tr>
    <?php endforeach; ?>
    <tr><td colspan="4"><b>Reconstruction</b> <code><?= h($table) ?> = <?= h($pred[0]['fragment_name'] ?? '') ?> ∪ <?= h($pred[1]['fragment_name'] ?? '') ?></code>
        (<code>grab_global.<?= h($table) ?></code>)</td><td class="num"><b><?= $total ?></b></td></tr>
    </tbody>
  </table>
</div>

<?php foreach (['A', 'B'] as $s): ?>
<div class="card site-card <?= SITES[$s]['css'] ?>">
  <div class="spread"><h2><?= site_badge($s, true) ?> <code><?= schema($s) ?>.<?= h($table) ?></code></h2>
    <span class="muted">showing 8 of <?= $frag[$s]['count'] ?> rows</span></div>
  <?= table($frag[$s]['rows']) ?>
</div>
<?php endforeach; ?>

<div class="card">
  <h2>Try it: can a row be stored at the wrong site?</h2>
  <p class="muted">Each attempt runs inside a transaction that is rolled back, so nothing is saved.</p>
  <form method="post" class="row">
    <button class="btn danger" name="demo" value="wrong_zone">Insert a KLV zone into Site A</button>
    <button class="btn danger" name="demo" value="wrong_ride">Insert a Bangsar ride into Site A</button>
    <button class="btn" name="demo" value="right_zone">Insert a Johor zone into Site A</button>
  </form>
  <?php if ($demo): ?>
    <div class="flash <?= $demo[0] ?>" style="margin-top:14px"><b><?= h($demo[1]) ?></b><pre class="sql"><?= h(preg_replace('/\s+/', ' ', $demo[2])) ?></pre><?= h($demo[3]) ?></div>
  <?php endif; ?>
</div>

<div class="grid two">
  <div class="card">
    <h2>Vertical fragmentation: customer</h2>
    <p class="muted">Sites get only the columns a rider needs. Personal and financial columns stay at HQ.</p>
    <div class="frag-cols">
      <div class="frag-box site-c"><?= site_badge('C', true) ?><br><code>grab_hq.customer</code>
        <p><?= h(implode(', ', columns('grab_hq', 'customer'))) ?></p></div>
      <div class="frag-box site-a"><?= site_badge('A') ?> <?= site_badge('B') ?><br><code>customer_contact</code> (replicated)
        <p><?= h(implode(', ', columns('grab_site_a', 'customer_contact'))) ?></p></div>
    </div>
  </div>
  <div class="card">
    <h2>Hybrid fragmentation: driver</h2>
    <p class="muted">Split vertically (KYC vs operations), then the operational part is split by region.</p>
    <div class="frag-cols">
      <div class="frag-box site-c"><?= site_badge('C', true) ?><br><code>grab_hq.driver_profile</code>
        <p><?= h(implode(', ', columns('grab_hq', 'driver_profile'))) ?></p></div>
      <div class="frag-box site-b"><?= site_badge('A') ?> <?= site_badge('B') ?><br><code>driver_ops</code> (by region)
        <p><?= h(implode(', ', columns('grab_site_a', 'driver_ops'))) ?></p></div>
    </div>
    <p class="muted" style="font-size:.85rem">Rebuilt by <code>grab_global.driver</code> = driver_profile ⋈ (driver_ops<sub>A</sub> ∪ driver_ops<sub>B</sub>).
      <a href="driver.php">See it on a driver's page →</a></p>
  </div>
</div>

<div class="card">
  <h2>Allocation: the fragment catalogue <span class="muted" style="font-weight:400;font-size:.85rem">(grab_global.fragment_catalog)</span></h2>
  <div class="table-wrap"><table class="data">
    <thead><tr><th>Global table</th><th>Fragment</th><th>Site</th><th>Stored in</th><th>Type</th><th>Definition</th></tr></thead>
    <tbody>
    <?php foreach ($catalog as $c): ?>
      <tr><td><?= h($c['global_table']) ?></td><td><?= h($c['fragment_name']) ?></td><td><?= site_badge($c['site_code']) ?></td>
          <td><code><?= h($c['schema_name']) ?>.<?= h($c['local_table']) ?></code></td><td><?= h($c['frag_type']) ?></td><td><?= h($c['predicate']) ?></td></tr>
    <?php endforeach; ?>
    </tbody>
  </table></div>
</div>
<?php page_end();
