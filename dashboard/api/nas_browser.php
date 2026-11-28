<?php
declare(strict_types=1);
require_once dirname(__DIR__) . '/auth.php';
vmserver_require_auth(true);

$cfg = vmserver_config();
$nasRoot = realpath($cfg['nas_dir'] ?? '/home/nas');
if ($nasRoot === false || !is_dir($nasRoot)) {
    @mkdir('/home/nas', 0775, true);
    $nasRoot = realpath('/home/nas') ?: '/home/nas';
}

function safe_resolve(string $root, string $rel, bool $mustExist = true): ?string {
    $rel = ltrim(str_replace(['\\', "\0"], ['/', ''], $rel), '/');
    if (str_contains($rel, '..')) return null;
    $target = $rel === '' ? $root : ($root . '/' . $rel);
    if ($mustExist) {
        $real = realpath($target);
        if ($real === false) return null;
        if ($real !== $root && !str_starts_with($real, $root . '/')) return null;
        return $real;
    }
    $parent = realpath(dirname($target));
    if ($parent === false || ($parent !== $root && !str_starts_with($parent, $root . '/'))) return null;
    return $parent . '/' . basename($target);
}

function human_size(int $bytes): string {
    $u = ['B', 'KB', 'MB', 'GB', 'TB'];
    $i = 0; $v = (float)$bytes;
    while ($v >= 1024 && $i < count($u) - 1) { $v /= 1024; $i++; }
    return round($v, 1) . ' ' . $u[$i];
}

$action = (string)($_GET['action'] ?? 'list');

if ($action === 'download') {
    $rel = (string)($_GET['path'] ?? '');
    $full = safe_resolve($nasRoot, $rel, true);
    if ($full === null || !is_file($full)) {
        http_response_code(404);
        exit('Not found');
    }
    $relFromRoot = ltrim(substr($full, strlen($nasRoot)), '/');
    header('Content-Disposition: attachment; filename="' . rawurlencode(basename($full)) . '"');
    if (!empty($_SERVER['NAS_ACCEL'])) {
        header('X-Accel-Redirect: /_nas_internal/' . implode('/', array_map('rawurlencode', explode('/', $relFromRoot))));
        exit;
    }
    header('Content-Type: application/octet-stream');
    header('Content-Length: ' . filesize($full));
    readfile($full);
    exit;
}

header('Content-Type: application/json; charset=utf-8');

if ($action === 'list') {
    $rel = (string)($_GET['path'] ?? '');
    $dir = safe_resolve($nasRoot, $rel, true);
    if ($dir === null || !is_dir($dir)) {
        echo json_encode(['ok' => false, 'error' => 'Invalid directory']);
        exit;
    }
    $items = [];
    foreach (scandir($dir) ?: [] as $entry) {
        if ($entry === '.' || $entry === '..' || str_starts_with($entry, '.')) continue;
        $p = $dir . '/' . $entry;
        $isDir = is_dir($p);
        $items[] = [
            'name'   => $entry,
            'is_dir' => $isDir,
            'size_h' => $isDir ? '—' : human_size((int)@filesize($p)),
            'mtime'  => date('Y-m-d H:i', (int)@filemtime($p)),
        ];
    }
    usort($items, fn($a, $b) => ($b['is_dir'] <=> $a['is_dir']) ?: strcasecmp($a['name'], $b['name']));
    echo json_encode(['ok' => true, 'items' => $items]);
    exit;
}

// Mutating actions require POST + CSRF
if ($_SERVER['REQUEST_METHOD'] !== 'POST') {
    http_response_code(405);
    echo json_encode(['ok' => false, 'error' => 'POST required']);
    exit;
}

if ($action === 'upload') {
    if (!vmserver_verify_csrf($_POST['csrf_token'] ?? null)) {
        http_response_code(403);
        echo json_encode(['ok' => false, 'error' => 'Invalid CSRF']);
        exit;
    }
    $dir = safe_resolve($nasRoot, (string)($_POST['path'] ?? ''), true);
    if ($dir === null || !is_dir($dir) || empty($_FILES['file']['tmp_name'])) {
        echo json_encode(['ok' => false, 'error' => 'Invalid upload target']);
        exit;
    }
    $name = preg_replace('/[^A-Za-z0-9._ -]/', '_', basename((string)$_FILES['file']['name']));
    $dest = $dir . '/' . $name;
    $ok = move_uploaded_file($_FILES['file']['tmp_name'], $dest);
    echo json_encode(['ok' => $ok, 'error' => $ok ? '' : 'Upload failed']);
    exit;
}

if (!vmserver_verify_csrf($_SERVER['HTTP_X_CSRF_TOKEN'] ?? null)) {
    http_response_code(403);
    echo json_encode(['ok' => false, 'error' => 'Invalid CSRF']);
    exit;
}
$body = json_decode((string)file_get_contents('php://input'), true) ?: [];

if ($action === 'mkdir') {
    $parent = safe_resolve($nasRoot, (string)($body['path'] ?? ''), true);
    $name = preg_replace('/[^A-Za-z0-9._ -]/', '_', trim((string)($body['name'] ?? '')));
    if ($parent === null || $name === '' || $name === '.' || $name === '..') {
        echo json_encode(['ok' => false, 'error' => 'Invalid folder name']);
        exit;
    }
    $ok = @mkdir($parent . '/' . $name, 0775);
    echo json_encode(['ok' => $ok, 'error' => $ok ? '' : 'Cannot create directory']);
    exit;
}

if ($action === 'delete') {
    $target = safe_resolve($nasRoot, (string)($body['path'] ?? ''), true);
    if ($target === null || $target === $nasRoot) {
        echo json_encode(['ok' => false, 'error' => 'Invalid path']);
        exit;
    }
    $ok = is_dir($target) ? @rmdir($target) : @unlink($target);
    echo json_encode(['ok' => $ok, 'error' => $ok ? '' : 'Cannot delete (directory must be empty)']);
    exit;
}

echo json_encode(['ok' => false, 'error' => 'Unknown action']);
