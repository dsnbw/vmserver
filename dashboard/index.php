<?php
declare(strict_types=1);
require_once __DIR__ . '/auth.php';
vmserver_require_auth(false);
$csrf = vmserver_csrf_token();
$cfg = vmserver_config();
?>
<!DOCTYPE html>
<html lang="vi">
<head>
<meta charset="UTF-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>VMServer — Mobile Home Server</title>
<link rel="manifest" href="/manifest.json">
<style>
  :root{--bg:#0b1220;--card:#111c33;--line:#1e293b;--text:#e2e8f0;--muted:#94a3b8;--accent:#38bdf8;--ok:#22c55e;--warn:#f59e0b;--err:#ef4444}
  *{box-sizing:border-box;margin:0;padding:0}
  body{font-family:system-ui,-apple-system,Segoe UI,Roboto,sans-serif;background:var(--bg);color:var(--text);line-height:1.5}
  header{background:#0f172a;border-bottom:1px solid var(--line);padding:14px 20px;display:flex;align-items:center;justify-content:space-between;position:sticky;top:0;z-index:10}
  .brand{font-weight:700;font-size:18px;color:var(--accent)}
  .nav{display:flex;gap:8px;align-items:center}
  .btn{background:#1e293b;color:var(--text);border:1px solid #334155;padding:7px 13px;border-radius:8px;cursor:pointer;font-size:13px;text-decoration:none}
  .btn:hover{border-color:var(--accent)}
  .btn.active{background:#0284c7;border-color:#0284c7;color:#fff}
  .wrap{max-width:1180px;margin:20px auto;padding:0 16px}
  .grid{display:grid;grid-template-columns:repeat(auto-fit,minmax(240px,1fr));gap:14px;margin-bottom:18px}
  .card{background:var(--card);border:1px solid var(--line);border-radius:14px;padding:18px}
  .card h3{font-size:12px;text-transform:uppercase;letter-spacing:.06em;color:var(--muted);margin-bottom:8px}
  .val{font-size:24px;font-weight:700}
  .sub{font-size:12px;color:var(--muted);margin-top:4px}
  .bar{height:7px;background:#1e293b;border-radius:99px;overflow:hidden;margin-top:10px}
  .bar>span{display:block;height:100%;background:linear-gradient(90deg,#0284c7,#38bdf8);transition:width .3s}
  .svc-grid{display:grid;grid-template-columns:repeat(auto-fit,minmax(200px,1fr));gap:10px;margin-top:10px}
  .svc{display:flex;align-items:center;justify-content:space-between;background:#0f172a;border:1px solid var(--line);padding:10px 12px;border-radius:10px}
  .dot{display:inline-block;width:9px;height:9px;border-radius:50%;margin-right:8px}
  .up{background:var(--ok)} .down{background:var(--err)}
  table{width:100%;border-collapse:collapse;margin-top:10px;font-size:14px}
  th,td{padding:10px 8px;border-bottom:1px solid var(--line);text-align:left}
  th{color:var(--muted);font-size:12px;text-transform:uppercase}
  .tab{display:none} .tab.show{display:block}
  .row{display:flex;gap:8px;flex-wrap:wrap;align-items:center;margin-bottom:12px}
  input[type=text]{padding:8px 10px;border-radius:8px;border:1px solid #334155;background:#0f172a;color:#fff;font-size:13px}
  .tag{display:inline-block;padding:2px 8px;border-radius:99px;font-size:12px;background:#0f172a;border:1px solid #334155;margin:2px}
</style>
</head>
<body>
<header>
  <div class="brand">VMServer Control</div>
  <div class="nav">
    <button class="btn active" onclick="showTab('overview',this)">Tổng quan</button>
    <button class="btn" onclick="showTab('nas',this);loadNas('')">Web NAS</button>
    <a class="btn" href="/logout.php">Đăng xuất</a>
  </div>
</header>

<div class="wrap">
  <div id="tab-overview" class="tab show">
    <div class="grid">
      <div class="card">
        <h3>Thiết bị & Hệ thống</h3>
        <div class="val" id="dev-model">Đang tải...</div>
        <div class="sub" id="dev-os">—</div>
      </div>
      <div class="card">
        <h3>Pin & Nhiệt độ</h3>
        <div class="val" id="batt-val">—</div>
        <div class="sub" id="batt-sub">—</div>
        <div class="bar"><span id="batt-bar" style="width:0%"></span></div>
      </div>
      <div class="card">
        <h3>Bộ nhớ RAM</h3>
        <div class="val" id="ram-val">—</div>
        <div class="sub" id="ram-sub">—</div>
        <div class="bar"><span id="ram-bar" style="width:0%"></span></div>
      </div>
      <div class="card">
        <h3>Lưu trữ (/)</h3>
        <div class="val" id="disk-val">—</div>
        <div class="sub" id="disk-sub">—</div>
        <div class="bar"><span id="disk-bar" style="width:0%"></span></div>
      </div>
    </div>

    <div class="card" style="margin-bottom:18px">
      <h3>Trạng thái Dịch vụ (24/7 Self-Healing)</h3>
      <div class="svc-grid" id="svc-grid"></div>
    </div>

    <div class="card">
      <h3>Website đang lưu trữ (Nginx)</h3>
      <div id="domains-list" style="margin-top:8px">—</div>
    </div>
  </div>

  <div id="tab-nas" class="tab">
    <div class="card">
      <h3>Trình quản lý tệp NAS (An toàn X-Accel-Redirect)</h3>
      <div class="row" style="margin-top:10px">
        <button class="btn" onclick="nasUp()">⬆ Thư mục cha</button>
        <span id="nas-path" style="color:var(--accent);font-family:monospace">/</span>
        <input type="text" id="new-folder" placeholder="Tên thư mục mới...">
        <button class="btn" onclick="nasMkdir()">+ Tạo thư mục</button>
        <input type="file" id="nas-file" style="color:var(--muted);font-size:13px">
        <button class="btn active" onclick="nasUpload()">Tải lên</button>
      </div>
      <table>
        <thead><tr><th>Tên</th><th>Kích thước</th><th>Cập nhật</th><th>Thao tác</th></tr></thead>
        <tbody id="nas-body"></tbody>
      </table>
    </div>
  </div>
</div>

<script>
const CSRF = <?= json_encode($csrf) ?>;
let curNasPath = '';

function showTab(id, el){
  document.querySelectorAll('.tab').forEach(t=>t.classList.remove('show'));
  document.querySelectorAll('.nav .btn').forEach(b=>b.classList.remove('active'));
  document.getElementById('tab-'+id).classList.add('show');
  if(el) el.classList.add('active');
}

async function refreshStats(){
  try{
    const r = await fetch('/api/system_stats.php');
    if(r.status===401){location.href='/login.php';return;}
    const d = await r.json();
    document.getElementById('dev-model').textContent = d.device.model || 'Linux Server';
    document.getElementById('dev-os').textContent = `${d.device.os} | ${d.device.arch} | Load: ${d.cpu.load} | Up: ${d.uptime}`;

    const ramPct = d.memory.total_mb ? Math.round(d.memory.used_mb*100/d.memory.total_mb) : 0;
    document.getElementById('ram-val').textContent = `${d.memory.used_mb} / ${d.memory.total_mb} MB`;
    document.getElementById('ram-sub').textContent = `Khả dụng: ${d.memory.avail_mb} MB | Swap: ${d.memory.swap_used_mb}/${d.memory.swap_total_mb} MB`;
    document.getElementById('ram-bar').style.width = ramPct + '%';

    document.getElementById('disk-val').textContent = `${d.disk.used_gb} / ${d.disk.total_gb} GB`;
    document.getElementById('disk-sub').textContent = `Còn trống: ${d.disk.free_gb} GB (${d.disk.used_pct}%)`;
    document.getElementById('disk-bar').style.width = d.disk.used_pct + '%';

    if(d.battery && d.battery.level !== null){
      document.getElementById('batt-val').textContent = `${d.battery.level}% · ${d.battery.temperature ?? '?'}°C`;
      document.getElementById('batt-sub').textContent = `${d.battery.status || 'Unknown'} (${d.battery.source || 'sensor'})`;
      document.getElementById('batt-bar').style.width = Math.min(100, Math.max(0, d.battery.level)) + '%';
    } else {
      document.getElementById('batt-val').textContent = 'AC / N/A';
      document.getElementById('batt-sub').textContent = 'Không có cảm biến pin';
    }

    const sg = document.getElementById('svc-grid');
    sg.innerHTML = '';
    for(const [k,v] of Object.entries(d.services)){
      const div = document.createElement('div');
      div.className = 'svc';
      div.innerHTML = `<span><span class="dot ${v?'up':'down'}"></span><b>${k}</b></span>`
        + `<button class="btn" onclick="restartSvc('${k}')">↻</button>`;
      sg.appendChild(div);
    }

    const dl = document.getElementById('domains-list');
    dl.innerHTML = d.domains.length
      ? d.domains.map(x=>`<span class="tag">${x}</span>`).join('')
      : '<span style="color:var(--muted)">Chưa có tên miền nào (Thêm bằng lệnh: dsnvps)</span>';
  }catch(e){}
}

async function restartSvc(name){
  if(!confirm('Khởi động lại dịch vụ ' + name + '?')) return;
  const r = await fetch('/api/control_service.php', {
    method:'POST',
    headers:{'Content-Type':'application/json','X-CSRF-Token':CSRF},
    body:JSON.stringify({service:name,action:'restart'})
  });
  const d = await r.json();
  alert(d.ok ? 'Đã khởi động lại ' + name : ('Lỗi: ' + (d.error||'unknown')));
  setTimeout(refreshStats, 1200);
}

async function loadNas(path){
  curNasPath = path || '';
  document.getElementById('nas-path').textContent = '/' + curNasPath;
  const r = await fetch('/api/nas_browser.php?action=list&path=' + encodeURIComponent(curNasPath));
  const d = await r.json();
  const tb = document.getElementById('nas-body');
  tb.innerHTML = '';
  if(!d.ok){tb.innerHTML=`<tr><td colspan="4">${d.error}</td></tr>`;return;}
  for(const item of d.items){
    const tr = document.createElement('tr');
    const full = curNasPath ? (curNasPath + '/' + item.name) : item.name;
    const nameHtml = item.is_dir
      ? `<a href="#" style="color:var(--accent)" onclick="loadNas(${JSON.stringify(full)});return false">📁 ${item.name}</a>`
      : `📄 ${item.name}`;
    const acts = item.is_dir
      ? `<button class="btn" onclick="nasDelete(${JSON.stringify(full)})">Xóa</button>`
      : `<a class="btn" href="/api/nas_browser.php?action=download&path=${encodeURIComponent(full)}">Tải</a> <button class="btn" onclick="nasDelete(${JSON.stringify(full)})">Xóa</button>`;
    tr.innerHTML = `<td>${nameHtml}</td><td>${item.size_h}</td><td>${item.mtime}</td><td>${acts}</td>`;
    tb.appendChild(tr);
  }
}

function nasUp(){
  if(!curNasPath) return;
  const parts = curNasPath.split('/').filter(Boolean);
  parts.pop();
  loadNas(parts.join('/'));
}

async function nasMkdir(){
  const name = document.getElementById('new-folder').value.trim();
  if(!name) return;
  const r = await fetch('/api/nas_browser.php?action=mkdir',{
    method:'POST',headers:{'Content-Type':'application/json','X-CSRF-Token':CSRF},
    body:JSON.stringify({path:curNasPath,name})
  });
  const d = await r.json();
  if(!d.ok) alert(d.error);
  document.getElementById('new-folder').value='';
  loadNas(curNasPath);
}

async function nasUpload(){
  const inp = document.getElementById('nas-file');
  if(!inp.files.length) return;
  const fd = new FormData();
  fd.append('path', curNasPath);
  fd.append('file', inp.files[0]);
  fd.append('csrf_token', CSRF);
  const r = await fetch('/api/nas_browser.php?action=upload',{method:'POST',body:fd});
  const d = await r.json();
  if(!d.ok) alert(d.error);
  inp.value='';
  loadNas(curNasPath);
}

async function nasDelete(path){
  if(!confirm('Xóa ' + path + '?')) return;
  const r = await fetch('/api/nas_browser.php?action=delete',{
    method:'POST',headers:{'Content-Type':'application/json','X-CSRF-Token':CSRF},
    body:JSON.stringify({path})
  });
  const d = await r.json();
  if(!d.ok) alert(d.error);
  loadNas(curNasPath);
}

refreshStats();
setInterval(refreshStats, 5000);
</script>
</body>
</html>
