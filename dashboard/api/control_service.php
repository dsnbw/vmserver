<?php
declare(strict_types=1);
require_once dirname(__DIR__) . '/auth.php';
vmserver_require_auth(true);
header('Content-Type: application/json; charset=utf-8');

if ($_SERVER['REQUEST_METHOD'] !== 'POST') {
    http_response_code(405);
    echo json_encode(['ok' => false, 'error' => 'Method not allowed']);
    exit;
}

if (!vmserver_verify_csrf($_SERVER['HTTP_X_CSRF_TOKEN'] ?? null)) {
    http_response_code(403);
    echo json_encode(['ok' => false, 'error' => 'Invalid CSRF token']);
    exit;
}

$input = json_decode((string)file_get_contents('php://input'), true) ?: [];
$svc   = (string)($input['service'] ?? '');

$allowed = [
    'nginx'       => '. /etc/dsnvps/menu/inc/dsnvps-common.sh && dsnvps_svc reload nginx',
    'php'         => '. /etc/dsnvps/menu/inc/dsnvps-common.sh && dsnvps_svc reload php',
    'mariadb'     => '. /etc/dsnvps/menu/inc/dsnvps-common.sh && dsnvps_svc restart mariadb',
    'filebrowser' => 'bash /etc/dsnvps/menu/nas/dsnvps-nas-manager.sh restart',
    'smbd'        => 'pkill -x smbd 2>/dev/null; smbd -D',
];

if (!isset($allowed[$svc])) {
    http_response_code(400);
    echo json_encode(['ok' => false, 'error' => 'Service not allowlisted']);
    exit;
}

exec('bash -c ' . escapeshellarg($allowed[$svc]) . ' >/dev/null 2>&1', $out, $rc);
echo json_encode(['ok' => $rc === 0, 'service' => $svc]);
