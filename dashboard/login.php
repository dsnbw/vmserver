<?php
declare(strict_types=1);
require_once __DIR__ . '/auth.php';

if (vmserver_is_logged_in()) {
    header('Location: /');
    exit;
}

$error = '';
$clientIp = $_SERVER['HTTP_CF_CONNECTING_IP'] ?? $_SERVER['REMOTE_ADDR'] ?? '127.0.0.1';

if ($_SERVER['REQUEST_METHOD'] === 'POST') {
    $csrf = $_POST['csrf_token'] ?? '';
    $user = trim((string)($_POST['username'] ?? ''));
    $pass = (string)($_POST['password'] ?? '');
    $cfg  = vmserver_config();

    if (!vmserver_verify_csrf($csrf)) {
        $error = 'Phiên làm việc hết hạn, vui lòng thử lại.';
    } elseif (!vmserver_rate_limit_check($clientIp)) {
        $error = 'Quá nhiều lần đăng nhập sai. Vui lòng chờ 10 phút.';
    } elseif (empty($cfg['password_hash'])) {
        $error = 'Chưa cấu hình mật khẩu quản trị trong /etc/vmserver/dashboard.json.';
    } elseif (hash_equals($cfg['username'], $user) && password_verify($pass, $cfg['password_hash'])) {
        session_regenerate_id(true);
        $_SESSION['vmserver_auth'] = true;
        $_SESSION['vmserver_user'] = $user;
        vmserver_rate_limit_record($clientIp, true);
        header('Location: /');
        exit;
    } else {
        vmserver_rate_limit_record($clientIp, false);
        $error = 'Sai tên đăng nhập hoặc mật khẩu.';
    }
}
$token = vmserver_csrf_token();
?>
<!DOCTYPE html>
<html lang="vi">
<head>
<meta charset="UTF-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>VMServer — Đăng nhập</title>
<link rel="manifest" href="/manifest.json">
<style>
  *{box-sizing:border-box;margin:0;padding:0}
  body{font-family:system-ui,-apple-system,Segoe UI,Roboto,sans-serif;background:#0b1220;color:#e2e8f0;min-height:100vh;display:flex;align-items:center;justify-content:center;padding:16px}
  .card{background:#111c33;border:1px solid #1e293b;border-radius:16px;padding:32px;width:100%;max-width:380px;box-shadow:0 20px 50px rgba(0,0,0,.45)}
  h1{font-size:22px;color:#38bdf8;margin-bottom:6px;text-align:center}
  .sub{font-size:13px;color:#94a3b8;text-align:center;margin-bottom:24px}
  label{display:block;font-size:13px;color:#cbd5e1;margin-bottom:6px}
  input{width:100%;padding:11px 13px;border-radius:10px;border:1px solid #334155;background:#0f172a;color:#f8fafc;margin-bottom:16px;font-size:14px}
  input:focus{outline:none;border-color:#38bdf8}
  button{width:100%;padding:12px;border:none;border-radius:10px;background:#0284c7;color:#fff;font-weight:600;font-size:15px;cursor:pointer}
  button:hover{background:#0369a1}
  .err{background:#450a0a;border:1px solid #991b1b;color:#fecaca;padding:10px 12px;border-radius:10px;font-size:13px;margin-bottom:16px}
</style>
</head>
<body>
<form class="card" method="post" action="/login.php" autocomplete="on">
  <h1>VMServer Control</h1>
  <div class="sub">Mobile-to-Server Management Dashboard</div>
  <?php if ($error !== ''): ?><div class="err"><?= htmlspecialchars($error, ENT_QUOTES, 'UTF-8') ?></div><?php endif; ?>
  <input type="hidden" name="csrf_token" value="<?= htmlspecialchars($token, ENT_QUOTES, 'UTF-8') ?>">
  <label for="u">Tài khoản</label>
  <input id="u" name="username" type="text" value="admin" required autofocus>
  <label for="p">Mật khẩu</label>
  <input id="p" name="password" type="password" required>
  <button type="submit">Đăng nhập</button>
</form>
</body>
</html>
