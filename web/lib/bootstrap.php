<?php
declare(strict_types=1);

require __DIR__ . '/db.php';
require __DIR__ . '/layout.php';
require __DIR__ . '/logic.php';

set_exception_handler(function (Throwable $e) {
    if (ob_get_level() > 0) {
        ob_end_clean();
    }
    render_fatal($e);
});

ob_start();
db();   // fail early with a friendly page if MySQL is not reachable
