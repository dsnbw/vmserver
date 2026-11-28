<?php
declare(strict_types=1);
require_once dirname(__DIR__) . '/auth.php';
vmserver_require_auth(true);

header('Content-Type: application/json; charset=utf-8');

function read_meminfo(): array {
    $vals = [];
    foreach (@file('/proc/meminfo') ?: [] as $line) {
        if (preg_match('/^(\w+):\s+(\d+)/', $line, $m)) {
            $vals[$m[1]] = (int)$m[2];
        }
    }
    $total = (int)round(($vals['MemTotal'] ?? 0) / 1024);
    $avail = (int)round(($vals['MemAvailable'] ?? ($vals['MemFree'] ?? 0)) / 1024);
    $swapT = (int)round(($vals['SwapTotal'] ?? 0) / 1024);
    $swapF = (int)round(($vals['SwapFree'] ?? 0) / 1024);
    return [
        'total_mb'      => $total,
        'used_mb'       => max(0, $total - $avail),
        'avail_mb'      => $avail,
        'swap_total_mb' => $swapT,
        'swap_used_mb'  => max(0, $swapT - $swapF),
    ];
}

function proc_running(string $pattern): bool {
    $cmd = 'pgrep -f ' . escapeshellarg($pattern) . ' >/dev/null 2>&1';
    exec($cmd, $out, $rc);
    return $rc === 0;
}

$osName = 'Linux';
if (is_readable('/etc/os-release')) {
    if (preg_match('/^PRETTY_NAME="([^"]+)"/m', (string)file_get_contents('/etc/os-release'), $m)) {
        $osName = $m[1];
    }
}

$model = trim((string)@shell_exec('getprop ro.product.model 2>/dev/null'));
$brand = trim((string)@shell_exec('getprop ro.product.brand 2>/dev/null'));
if ($model === '' && is_readable('/sys/class/dmi/id/product_name')) {
    $model = trim((string)@file_get_contents('/sys/class/dmi/id/product_name'));
}
$deviceLabel = trim($brand . ' ' . $model) ?: php_uname('n');

$load = function_exists('sys_getloadavg') ? sys_getloadavg() : [0, 0, 0];
$uptimeSec = (int)explode(' ', trim((string)@file_get_contents('/proc/uptime')))[0];
$upStr = sprintf('%dd %dh %dm', intdiv($uptimeSec, 86400), intdiv($uptimeSec % 86400, 3600), intdiv($uptimeSec % 3600, 60));

$diskTotal = (float)@disk_total_space('/') ?: 1.0;
$diskFree  = (float)@disk_free_space('/') ?: 0.0;
$diskUsed  = max(0.0, $diskTotal - $diskFree);

$battery = ['level' => null, 'temperature' => null, 'status' => null, 'source' => null];
$battFile = VMSERVER_STATE_DIR . '/battery_state.json';
if (is_readable($battFile)) {
    $b = json_decode((string)@file_get_contents($battFile), true);
    if (is_array($b)) {
        $battery = array_merge($battery, $b);
    }
}

$domains = [];
foreach (glob('/etc/nginx/conf.d/*.conf') ?: [] as $f) {
    $name = basename($f, '.conf');
    if (in_array($name, ['php-fpm', '00-default-ssl-reject', 'dsnvps.demo', 'dsnvps.local', 'vmserver.local'], true)) {
        continue;
    }
    $domains[] = $name;
}
sort($domains);

echo json_encode([
    'ok'     => true,
    'device' => ['model' => $deviceLabel, 'os' => $osName, 'arch' => php_uname('m')],
    'cpu'    => ['load' => sprintf('%.2f %.2f %.2f', $load[0], $load[1], $load[2])],
    'uptime' => $upStr,
    'memory' => read_meminfo(),
    'disk'   => [
        'total_gb' => round($diskTotal / 1073741824, 1),
        'used_gb'  => round($diskUsed / 1073741824, 1),
        'free_gb'  => round($diskFree / 1073741824, 1),
        'used_pct' => (int)round(($diskUsed / $diskTotal) * 100),
    ],
    'battery'  => $battery,
    'services' => [
        'nginx'       => proc_running('nginx: master process'),
        'php'         => proc_running('php-fpm: master process'),
        'mariadb'     => proc_running('mariadbd|mysqld'),
        'cloudflared' => proc_running('cloudflared tunnel'),
        'filebrowser' => proc_running('filebrowser'),
        'smbd'        => proc_running('smbd'),
        'postgres'    => proc_running('postgres -D'),
    ],
    'domains'  => $domains,
]);
