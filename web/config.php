<?php
// ---------------------------------------------------------------------
// Database connection settings for the GoMakan web interface.
//
// Do NOT type your MySQL password in this file (it is pushed to GitHub).
// Instead copy config.local.sample.php to config.local.php and put your
// password there - config.local.php is ignored by git.
// ---------------------------------------------------------------------
$config = [
    'db_host' => '127.0.0.1',
    'db_port' => 3306,
    'db_user' => 'root',
    'db_pass' => '',
];

if (is_file(__DIR__ . '/config.local.php')) {
    $config = array_merge($config, require __DIR__ . '/config.local.php');
}

// Environment variables override both files (used for automated testing)
foreach (['db_host' => 'GOMAKAN_DB_HOST', 'db_port' => 'GOMAKAN_DB_PORT',
          'db_user' => 'GOMAKAN_DB_USER', 'db_pass' => 'GOMAKAN_DB_PASS'] as $key => $env) {
    $value = getenv($env);
    if ($value !== false) {
        $config[$key] = $value;
    }
}

return $config;
