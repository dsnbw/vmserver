<?php
declare(strict_types=1);

define('VMSERVER_DASH_CONF', '/etc/vmserver/dashboard.json');
define('VMSERVER_STATE_DIR', '/var/lib/vmserver');

function vmserver_config(): array {
    static $cfg = null;
    if ($cfg !== null) return $cfg;
    $defaults = [
        'username'      => 'admin',
        'password_hash' => '',
        'nas_dir'       => '/home/nas',
        'http_port'     => 8080,
        'nas_port'      => 8085,
        'smb_port'      => 4445,
        'ssh_port'      => 2402,
    ];
    if (is_readable(VMSERVER_DASH_CONF)) {
        $raw = json_decode((string)@file_get_contents(VMSERVER_DASH_CONF), true);
        if (is_array($raw)) {
            $cfg = array_merge($defaults, $raw);
            return $cfg;
        }
    }
    $cfg = $defaults;
    return $cfg;
}
