<?php
declare(strict_types=1);

// ---------------------------------------------------------------------
// Database access + small helpers shared by every page.
// The connection opens on grab_global (the transparency layer); pages
// name a site schema only when they WRITE a row or when they show
// fragments on purpose (fragmentation / replication screens).
// ---------------------------------------------------------------------

if (session_status() === PHP_SESSION_NONE) {
    session_start();
}

const SITES = [
    'A' => ['schema' => 'grab_site_a', 'name' => 'Site A', 'region' => 'Johor',        'css' => 'site-a'],
    'B' => ['schema' => 'grab_site_b', 'name' => 'Site B', 'region' => 'Klang Valley', 'css' => 'site-b'],
    'C' => ['schema' => 'grab_hq',     'name' => 'Site C', 'region' => 'HQ',           'css' => 'site-c'],
];

function db(): PDO
{
    static $pdo = null;
    if ($pdo instanceof PDO) {
        return $pdo;
    }
    $c = require __DIR__ . '/../config.php';
    $dsn = sprintf('mysql:host=%s;port=%d;dbname=grab_global;charset=utf8mb4', $c['db_host'], (int) $c['db_port']);
    $pdo = new PDO($dsn, (string) $c['db_user'], (string) $c['db_pass'], [
        PDO::ATTR_ERRMODE            => PDO::ERRMODE_EXCEPTION,
        PDO::ATTR_DEFAULT_FETCH_MODE => PDO::FETCH_ASSOC,
        PDO::ATTR_EMULATE_PREPARES   => false,
    ]);
    return $pdo;
}

/** All rows of a query */
function rows(string $sql, array $params = []): array
{
    $st = db()->prepare($sql);
    $st->execute($params);
    return $st->fetchAll();
}

/** First row of a query, or null */
function row(string $sql, array $params = []): ?array
{
    $st = db()->prepare($sql);
    $st->execute($params);
    $r = $st->fetch();
    return $r === false ? null : $r;
}

/** First column of the first row, or null */
function val(string $sql, array $params = [])
{
    $st = db()->prepare($sql);
    $st->execute($params);
    $v = $st->fetchColumn();
    return $v === false ? null : $v;
}

/** Run an INSERT / UPDATE / DELETE, return affected rows */
function run(string $sql, array $params = []): int
{
    $st = db()->prepare($sql);
    $st->execute($params);
    return $st->rowCount();
}

/** Run $fn inside one transaction (all sites are on one server, so a
 *  single transaction is atomic across Site A/B and HQ). */
function in_transaction(callable $fn)
{
    $pdo = db();
    $pdo->beginTransaction();
    try {
        $result = $fn();
        $pdo->commit();
        return $result;
    } catch (Throwable $e) {
        if ($pdo->inTransaction()) {
            $pdo->rollBack();
        }
        throw $e;
    }
}

/** Site code that owns a site-generated id (1... = A, 2... = B) */
function site_of_id($id): string
{
    $d = substr((string) $id, 0, 1);
    if ($d === '1') return 'A';
    if ($d === '2') return 'B';
    throw new InvalidArgumentException("Id $id does not belong to Site A or B");
}

/** Site code that stores a region's fragments */
function site_of_region(string $regionId): string
{
    $s = val('SELECT site_code FROM region WHERE region_id = ?', [$regionId]);
    if (!$s) throw new RuntimeException("Unknown region $regionId");
    return $s;
}

/** Schema name of a site - always taken from the SITES whitelist */
function schema(string $site): string
{
    if (!isset(SITES[$site])) throw new InvalidArgumentException("Unknown site $site");
    return SITES[$site]['schema'];
}

/** Readable message from a database error (shows SIGNAL / CHECK text) */
function db_message(Throwable $e): string
{
    if ($e instanceof PDOException && isset($e->errorInfo[2])) {
        return 'MySQL error ' . ($e->errorInfo[1] ?? '') . ': ' . $e->errorInfo[2];
    }
    return $e->getMessage();
}

// ---------------------------------------------------------------- output

function h($v): string
{
    return htmlspecialchars((string) ($v ?? ''), ENT_QUOTES, 'UTF-8');
}

function rm($v): string
{
    return 'RM ' . number_format((float) $v, 2);
}

function site_badge(string $site, bool $long = false): string
{
    $s = SITES[$site] ?? null;
    if (!$s) return '';
    $text = $long ? "{$s['name']} · {$s['region']}" : $s['name'];
    return '<span class="badge ' . $s['css'] . '" title="' . h($s['schema']) . '">' . h($text) . '</span>';
}

function status_badge(?string $status): string
{
    $map = [
        'OPEN' => 'ok', 'DELIVERED' => 'ok', 'COMPLETED' => 'ok', 'SUCCESS' => 'ok', 'ACTIVE' => 'ok', 'AVAILABLE' => 'ok', 'IN SYNC' => 'ok',
        'CANCELLED' => 'bad', 'FAILED' => 'bad', 'SUSPENDED' => 'bad', 'OUT OF SYNC' => 'bad',
        'REFUNDED' => 'muted', 'OFFLINE' => 'muted', 'PENDING' => 'warn', 'ON_JOB' => 'info',
    ];
    $cls = $map[$status ?? ''] ?? 'info';
    return '<span class="pill ' . $cls . '">' . h(str_replace('_', ' ', (string) $status)) . '</span>';
}

function flash(string $type, string $message): void
{
    $_SESSION['flash'][] = [$type, $message];
}

function redirect(string $url): void
{
    header('Location: ' . $url);
    exit;
}

/** Generic HTML table for a result set */
function table(array $rows, array $options = []): string
{
    if (!$rows) {
        return '<p class="empty">' . h($options['empty'] ?? 'No rows.') . '</p>';
    }
    $cols = array_keys($rows[0]);
    $html = '<div class="table-wrap"><table class="data"><thead><tr>';
    foreach ($cols as $c) {
        $html .= '<th>' . h($c) . '</th>';
    }
    $html .= '</tr></thead><tbody>';
    foreach ($rows as $r) {
        $html .= '<tr>';
        foreach ($cols as $c) {
            $v = $r[$c];
            $html .= '<td>' . ($v === null ? '<span class="null">NULL</span>' : h($v)) . '</td>';
        }
        $html .= '</tr>';
    }
    return $html . '</tbody></table></div>';
}

function post(string $key, $default = '')
{
    return isset($_POST[$key]) ? (is_string($_POST[$key]) ? trim($_POST[$key]) : $_POST[$key]) : $default;
}

function is_post(): bool
{
    return ($_SERVER['REQUEST_METHOD'] ?? 'GET') === 'POST';
}
