<?php
declare(strict_types=1);
require_once __DIR__ . '/config.php';

if (session_status() === PHP_SESSION_NONE) {
    $isHttps = (!empty($_SERVER['HTTPS']) && $_SERVER['HTTPS'] !== 'off')
        || (($_SERVER['HTTP_X_FORWARDED_PROTO'] ?? '') === 'https');
    session_set_cookie_params([
        'lifetime' => 86400 * 7,
        'path'     => '/',
        'secure'   => $isHttps,
        'httponly' => true,
        'samesite' => 'Lax',
    ]);
    session_start();
}

function vmserver_csrf_token(): string {
    if (empty($_SESSION['csrf_token'])) {
        $_SESSION['csrf_token'] = bin2hex(random_bytes(32));
    }
    return $_SESSION['csrf_token'];
}

function vmserver_verify_csrf(?string $token): bool {
    return is_string($token)
        && !empty($_SESSION['csrf_token'])
        && hash_equals($_SESSION['csrf_token'], $token);
}

function vmserver_is_logged_in(): bool {
    return !empty($_SESSION['vmserver_auth']) && $_SESSION['vmserver_auth'] === true;
}

function vmserver_require_auth(bool $json = false): void {
    if (vmserver_is_logged_in()) return;
    if ($json) {
        http_response_code(401);
        header('Content-Type: application/json');
        echo json_encode(['ok' => false, 'error' => 'Unauthorized']);
        exit;
    }
    header('Location: /login.php');
    exit;
}

function vmserver_rate_limit_check(string $ip): bool {
    $file = sys_get_temp_dir() . '/vmserver_login_' . hash('sha256', $ip) . '.json';
    $now = time();
    $data = ['attempts' => []];
    if (is_file($file)) {
        $parsed = json_decode((string)@file_get_contents($file), true);
        if (is_array($parsed) && isset($parsed['attempts'])) {
            $data['attempts'] = array_values(array_filter($parsed['attempts'], fn($t) => ($now - (int)$t) < 600));
        }
    }
    return count($data['attempts']) < 8;
}

function vmserver_rate_limit_record(string $ip, bool $clear = false): void {
    $file = sys_get_temp_dir() . '/vmserver_login_' . hash('sha256', $ip) . '.json';
    if ($clear) {
        @unlink($file);
        return;
    }
    $now = time();
    $attempts = [];
    if (is_file($file)) {
        $parsed = json_decode((string)@file_get_contents($file), true);
        if (is_array($parsed) && isset($parsed['attempts'])) {
            $attempts = array_values(array_filter($parsed['attempts'], fn($t) => ($now - (int)$t) < 600));
        }
    }
    $attempts[] = $now;
    @file_put_contents($file, json_encode(['attempts' => $attempts]), LOCK_EX);
}
