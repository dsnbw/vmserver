__NGX_USER_LINE__
worker_processes __NGX_WORKERS__;
pid /run/nginx.pid;
error_log /var/log/nginx/error.log warn;
include /etc/nginx/modules-enabled/*.conf;

events {
    worker_connections 1024;
    multi_accept on;
}

http {
    fastcgi_cache_path /dev/shm/nginx_cache levels=1:2 keys_zone=VMSERVER_CACHE:32m inactive=60m max_size=128m;
    fastcgi_cache_key "$scheme$request_method$host$request_uri";
    fastcgi_cache_use_stale error timeout invalid_header updating http_500 http_503;

    sendfile on;
    sendfile_max_chunk 1m;
    tcp_nopush on;
    tcp_nodelay on;
    types_hash_max_size 2048;
    server_tokens off;
    port_in_redirect off;
    absolute_redirect off;
    ignore_invalid_headers on;
    reset_timedout_connection on;

    client_max_body_size 512M;
    client_body_timeout 300s;
    client_body_buffer_size 256k;
    keepalive_timeout 25;
    keepalive_requests 1000;

    open_file_cache max=10000 inactive=60s;
    open_file_cache_valid 30s;
    open_file_cache_min_uses 2;
    open_file_cache_errors off;

    include /etc/nginx/mime.types;
    default_type application/octet-stream;

    ssl_protocols TLSv1.2 TLSv1.3;
    ssl_prefer_server_ciphers off;

    access_log off;

    gzip on;
    gzip_vary on;
    gzip_proxied any;
    gzip_comp_level 5;
    gzip_min_length 256;
    gzip_buffers 16 8k;
    gzip_http_version 1.1;
    gzip_types text/plain text/css application/json application/javascript text/xml application/xml application/xml+rss text/javascript image/svg+xml font/woff2;

    include /etc/nginx/conf/ddos1.conf;
    include /etc/nginx/conf/real-ip-cloudflare.conf;
    include /etc/nginx/conf/websocket.conf;
    include /etc/nginx/conf.d/*.conf;
    include /etc/nginx/sites-enabled/*;
}
