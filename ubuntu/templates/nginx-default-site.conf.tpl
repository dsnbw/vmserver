server {
    listen __HTTP_PORT__ default_server;
    listen [::]:__HTTP_PORT__ default_server;
    server_name _;
    root /var/www/html;
    index index.php index.html;
    client_max_body_size 512M;

    # Security Headers
    add_header X-Frame-Options "SAMEORIGIN" always;
    add_header X-Content-Type-Options "nosniff" always;
    add_header Referrer-Policy "strict-origin-when-cross-origin" always;

    location / {
        try_files $uri $uri/ /index.php?$args;
    }

    # Internal X-Accel-Redirect NAS streaming (only accessible via authenticated api/nas_browser.php)
    location /_nas_internal/ {
        internal;
        alias __NAS_REAL__/;
        sendfile on;
        tcp_nopush on;
        add_header Accept-Ranges bytes always;
    }

    # Block direct web access to private scripts, configs, logs, backups, hidden files
    location ~ /\. { deny all; }
    location ~* \.(?:py|json|log|lock|bak|sql|sh|ps1|bat|env|ini|conf)$ { deny all; }

    location ~ \.php$ {
        include snippets/fastcgi-php.conf;
        fastcgi_pass 127.0.0.1:9000;
        fastcgi_param SCRIPT_FILENAME $document_root$fastcgi_script_name;
        include fastcgi_params;
        fastcgi_param NAS_ACCEL 1;
        fastcgi_read_timeout 300;
    }
}
