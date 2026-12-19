<?php
require __DIR__ . '/lib/bootstrap.php';

// Lists every stored procedure, function, view and trigger in the project schemas, so each member's
// work shows up here automatically once their SQL file is loaded. Nothing is hard-coded.
const PROJECT_SCHEMAS = "('grab_hq','grab_site_a','grab_site_b','grab_global')";

$routines = rows('SELECT routine_schema AS db, routine_name AS name, routine_type AS type,
                         COALESCE(NULLIF(routine_comment, \'\'), \'\') AS note, created
                  FROM information_schema.routines WHERE routine_schema IN ' . PROJECT_SCHEMAS . '
                  ORDER BY routine_type DESC, routine_schema, routine_name');
$views = rows('SELECT table_schema AS db, table_name AS name FROM information_schema.views
               WHERE table_schema IN ' . PROJECT_SCHEMAS . ' ORDER BY table_schema, table_name');
$triggers = rows('SELECT trigger_schema AS db, trigger_name AS name, action_timing AS timing,
                         event_manipulation AS event, event_object_table AS on_table
                  FROM information_schema.triggers WHERE trigger_schema IN ' . PROJECT_SCHEMAS . '
                  ORDER BY trigger_schema, event_object_table, trigger_name');

$known = [];
foreach ($routines as $r) $known[$r['db'] . '.' . $r['name']] = $r['type'];
$knownViews = array_flip(array_map(fn($v) => $v['db'] . '.' . $v['name'], $views));

$selected = (string) ($_GET['run'] ?? $_POST['routine'] ?? '');
$params = [];
if (isset($known[$selected])) {
    [$sdb, $sname] = explode('.', $selected, 2);
    $params = rows('SELECT parameter_mode AS mode, parameter_name AS name, dtd_identifier AS type
                    FROM information_schema.parameters
                    WHERE specific_schema = ? AND specific_name = ? AND ordinal_position > 0
                    ORDER BY ordinal_position', [$sdb, $sname]);
}

$output = null;
if (is_post() && isset($known[$selected])) {
    [$sdb, $sname] = explode('.', $selected, 2);
    $pdo  = db();
    $args = [];
    $bind = [];
    $outs = [];
    $set  = [];
    foreach ($params as $i => $p) {
        $raw = $_POST['p'][$i] ?? '';
        $value = $raw === '' ? null : $raw;
        if ($p['mode'] === 'IN' || $p['mode'] === null) {
            $args[] = '?';
            $bind[] = $value;
        } else {
            $var = '@gm_out_' . $i;
            if ($p['mode'] === 'INOUT') $set[] = [$var, $value];
            $args[] = $var;
            $outs[$p['name']] = $var;
        }
    }
    $sql = $known[$selected] === 'FUNCTION'
        ? "SELECT `$sdb`.`$sname`(" . implode(', ', $args) . ') AS result'
        : "CALL `$sdb`.`$sname`(" . implode(', ', $args) . ')';
    $shown = $sql;
    foreach ($bind as $b) {
        $shown = preg_replace('/\?/', $b === null ? 'NULL' : $pdo->quote($b), $shown, 1);
    }
    $output = ['sql' => $shown, 'sets' => [], 'outs' => null, 'error' => null];
    try {
        foreach ($set as [$var, $v]) run("SET $var = ?", [$v]);
        $st = $pdo->prepare($sql);
        $st->execute($bind);
        do {
            if ($st->columnCount() > 0) $output['sets'][] = $st->fetchAll();
        } while ($st->nextRowset());
        $st->closeCursor();
        if ($outs) {
            $sel = [];
            foreach ($outs as $name => $var) $sel[] = "$var AS `" . str_replace('`', '', $name) . '`';
            $output['outs'] = row('SELECT ' . implode(', ', $sel));
        }
    } catch (PDOException $e) {
        if ($pdo->inTransaction()) $pdo->rollBack();
        $output['error'] = db_message($e);
    }
}

$viewOut = null;
$viewName = (string) ($_GET['view'] ?? '');
if (isset($knownViews[$viewName])) {
    [$vdb, $vname] = explode('.', $viewName, 2);
    $viewOut = rows("SELECT * FROM `$vdb`.`$vname` LIMIT 200");
}

function site_of_schema(string $db): string
{
    return ['grab_site_a' => 'A', 'grab_site_b' => 'B', 'grab_hq' => 'C'][$db] ?? '';
}
function schema_badge(string $db): string
{
    $s = site_of_schema($db);
    return $s ? site_badge($s) : '<span class="pill muted">global</span>';
}

page_start('Procedures, views & triggers', 'procedures.php');
?>
<p class="intro">Every stored procedure, function, view and trigger in the GoMakan databases, read live from
<code>information_schema</code>. When a team member loads their SQL file, their objects appear here and can be run
from the browser with no PHP changes.</p>

<?php if ($output): ?>
<div class="card" id="result" style="border-left:4px solid <?= $output['error'] ? 'var(--bad)' : 'var(--brand)' ?>">
  <h2>Result</h2>
  <pre class="sql"><?= h($output['sql']) ?></pre>
  <?php if ($output['error']): ?>
    <div class="flash error"><?= h($output['error']) ?></div>
  <?php else: ?>
    <?php foreach ($output['sets'] as $i => $set): ?>
      <?php if (count($output['sets']) > 1): ?><h3>Result set <?= $i + 1 ?></h3><?php endif; ?>
      <?= table($set) ?>
    <?php endforeach; ?>
    <?php if ($output['outs']): ?><h3>OUT parameters</h3><?= table([$output['outs']]) ?><?php endif; ?>
    <?php if (!$output['sets'] && !$output['outs']): ?><div class="flash ok">Done - the procedure returned no rows.</div><?php endif; ?>
  <?php endif; ?>
</div>
<?php endif; ?>

<?php if (isset($known[$selected])): ?>
<div class="card">
  <div class="spread"><h2>Run <code><?= h($selected) ?></code></h2><?= schema_badge(explode('.', $selected)[0]) ?></div>
  <form method="post" action="procedures.php?run=<?= urlencode($selected) ?>#result">
    <input type="hidden" name="routine" value="<?= h($selected) ?>">
    <?php foreach ($params as $i => $p): ?>
      <label><?= h($p['name']) ?> <span class="muted" style="font-weight:400"><?= h($p['mode'] ?? 'IN') ?> · <?= h($p['type']) ?></span></label>
      <?php if ($p['mode'] === 'OUT'): ?>
        <input type="text" disabled placeholder="returned by the procedure">
      <?php else: ?>
        <input type="text" name="p[<?= $i ?>]" value="<?= h($_POST['p'][$i] ?? '') ?>" placeholder="leave empty for NULL">
      <?php endif; ?>
    <?php endforeach; ?>
    <?php if (!$params): ?><p class="muted">No parameters.</p><?php endif; ?>
    <p><button class="btn">Run</button> <a class="btn secondary" href="procedures.php">Close</a></p>
  </form>
</div>
<?php endif; ?>

<?php if ($viewOut !== null): ?>
<div class="card" id="view">
  <div class="spread"><h2>View <code><?= h($viewName) ?></code></h2><a class="btn secondary small" href="procedures.php">Close</a></div>
  <p class="muted">First 200 rows.</p>
  <?= table($viewOut) ?>
</div>
<?php endif; ?>

<div class="card">
  <h2>Stored procedures and functions (<?= count($routines) ?>)</h2>
  <div class="table-wrap"><table class="data">
    <thead><tr><th>Site</th><th>Name</th><th>Type</th><th>Comment</th><th></th></tr></thead>
    <tbody>
    <?php foreach ($routines as $r): ?>
      <tr><td><?= schema_badge($r['db']) ?></td><td><code><?= h($r['db']) ?>.<?= h($r['name']) ?></code></td><td><?= h($r['type']) ?></td>
          <td class="muted"><?= h($r['note']) ?></td>
          <td><a class="btn small" href="?run=<?= urlencode($r['db'] . '.' . $r['name']) ?>">Run…</a></td></tr>
    <?php endforeach; ?>
    </tbody>
  </table></div>
</div>

<div class="grid two">
  <div class="card">
    <h2>Views (<?= count($views) ?>)</h2>
    <div class="table-wrap"><table class="data">
      <thead><tr><th>Site</th><th>Name</th><th></th></tr></thead>
      <tbody>
      <?php foreach ($views as $v): ?>
        <tr><td><?= schema_badge($v['db']) ?></td><td><code><?= h($v['db']) ?>.<?= h($v['name']) ?></code></td>
            <td><a class="btn secondary small" href="?view=<?= urlencode($v['db'] . '.' . $v['name']) ?>#view">Open</a></td></tr>
      <?php endforeach; ?>
      </tbody>
    </table></div>
  </div>
  <div class="card">
    <h2>Triggers (<?= count($triggers) ?>)</h2>
    <p class="muted" style="margin-top:-6px">Triggers run by themselves when their table changes.</p>
    <div class="table-wrap"><table class="data">
      <thead><tr><th>Site</th><th>Trigger</th><th>When</th><th>On table</th></tr></thead>
      <tbody>
      <?php foreach ($triggers as $t): ?>
        <tr><td><?= schema_badge($t['db']) ?></td><td><code><?= h($t['name']) ?></code></td>
            <td><?= h($t['timing']) ?> <?= h($t['event']) ?></td><td><?= h($t['on_table']) ?></td></tr>
      <?php endforeach; ?>
      </tbody>
    </table></div>
  </div>
</div>
<?php page_end();
