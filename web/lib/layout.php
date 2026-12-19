<?php
declare(strict_types=1);

const NAV = [
    'Overview'       => [['index.php', 'Dashboard']],
    'Customer app'   => [['customer.php', 'Order food'], ['ride.php', 'Book a ride']],
    'Driver app'     => [['driver.php', 'Driver jobs']],
    'Distributed DB' => [['fragmentation.php', 'Fragmentation'], ['transparency.php', 'Transparency'],
                         ['replication.php', 'Replication']],
    'Team work'      => [['procedures.php', 'Procedures, views & triggers']],
];

function page_start(string $title, string $active): void
{
    $customer = $_SESSION['customer_id'] ?? null;
    $driver   = $_SESSION['driver_id'] ?? null;
    $who = [];
    if ($customer) {
        $name = val('SELECT full_name FROM customer WHERE customer_id = ?', [$customer]);
        $who[] = 'Customer: <strong>' . h($name) . '</strong>';
    }
    if ($driver) {
        $name = val('SELECT full_name FROM driver WHERE driver_id = ?', [$driver]);
        $who[] = 'Driver: <strong>' . h($name) . '</strong>';
    }
    ?>
<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title><?= h($title) ?> · GoMakan</title>
<link rel="stylesheet" href="assets/style.css">
</head>
<body>
<aside class="sidebar">
  <a class="brand" href="index.php"><span class="logo">G</span> GoMakan</a>
  <p class="brand-sub">Distributed food delivery &amp; ride-hailing</p>
  <nav>
  <?php foreach (NAV as $group => $links): ?>
    <div class="nav-group"><?= h($group) ?></div>
    <?php foreach ($links as [$href, $label]): ?>
      <a href="<?= h($href) ?>" class="<?= $href === $active ? 'active' : '' ?>"><?= h($label) ?></a>
    <?php endforeach; ?>
  <?php endforeach; ?>
  </nav>
  <div class="legend">
    <?= site_badge('A', true) ?><?= site_badge('B', true) ?><?= site_badge('C', true) ?>
  </div>
</aside>
<main>
  <header class="topbar">
    <h1><?= h($title) ?></h1>
    <div class="who"><?= $who ? implode(' · ', $who) : '<span class="muted">Demo mode: pick a customer or driver to act as</span>' ?></div>
  </header>
  <?php foreach ($_SESSION['flash'] ?? [] as [$type, $msg]): ?>
    <div class="flash <?= h($type) ?>"><?= $msg /* built with h() by the caller */ ?></div>
  <?php endforeach; unset($_SESSION['flash']); ?>
<?php
}

function page_end(): void
{
    ?>
  <footer>BIW 33103 Distributed Database · UTHM · MySQL 8.0 + PHP</footer>
</main>
</body>
</html>
<?php
}

/** Shown when MySQL cannot be reached or the grab_* databases are missing */
function render_fatal(Throwable $e): void
{
    http_response_code(500);
    $c = require __DIR__ . '/../config.php';
    ?>
<!DOCTYPE html>
<html lang="en"><head><meta charset="utf-8"><title>GoMakan · setup needed</title>
<link rel="stylesheet" href="assets/style.css"></head>
<body class="fatal"><div class="card">
  <h1>GoMakan can't reach the database</h1>
  <p class="error-text"><?= h(db_message($e)) ?></p>
  <h3>Check these</h3>
  <ol>
    <li>MySQL is running (Windows service <code>MySQL80</code>, or MySQL in Laragon).</li>
    <li>You ran <code>grab_full_script.sql</code> in MySQL Workbench, so the <code>grab_global</code>, <code>grab_hq</code>,
        <code>grab_site_a</code> and <code>grab_site_b</code> databases exist.</li>
    <li>Your password is in <code>web/config.local.php</code> (copy it from <code>config.local.sample.php</code>).</li>
  </ol>
  <p class="muted">Currently connecting to <code><?= h($c['db_user']) ?>@<?= h($c['db_host']) ?>:<?= h($c['db_port']) ?></code></p>
</div></body></html>
<?php
}
