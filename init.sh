#!/bin/bash

# 确保以 root 权限运行
if [ "$EUID" -ne 0 ]; then
    echo "❌ 错误：请使用 root 权限或 sudo 运行此脚本！"
    exit 1
fi

WEB_ROOT="/var/www/cloudflare-challenge"

echo "========== 1. 检测并安装 Nginx =========="
if command -v nginx >/dev/null 2>&1; then
    echo "✅ 检测到 Nginx 已安装。"
else
    echo "⚠️ 未检测到 Nginx，正在判断系统类型并尝试安装..."
    
    # 检测包管理器
    if command -v apt-get >/dev/null 2>&1; then
        echo "-> 正在通过 apt 安装 Nginx (Debian/Ubuntu)..."
        apt-get update -y && apt-get install nginx -y
        NGINX_CONF_DIR="/etc/nginx/sites-enabled"
        NGINX_CONF="$NGINX_CONF_DIR/cloudflare_auth.conf"
        # 顺便删掉默认的 default 冲突配置
        rm -f /etc/nginx/sites-enabled/default
    elif command -v dnf >/dev/null 2>&1 || command -v yum >/dev/null 2>&1; then
        echo "-> 正在通过 yum/dnf 安装 Nginx (CentOS/RHEL/Rocky)..."
        if command -v dnf >/dev/null 2>&1; then
            dnf install epel-release -y && dnf install nginx -y
        else
            yum install epel-release -y && yum install nginx -y
        fi
        NGINX_CONF_DIR="/etc/nginx/conf.d"
        NGINX_CONF="$NGINX_CONF_DIR/cloudflare_auth.conf"
    else
        echo "❌ 错误：无法识别的系统包管理器，请手动安装 Nginx。"
        exit 1
    fi
fi

# 兜底设置 Nginx 配置路径
if [ -z "$NGINX_CONF" ]; then
    if [ -d "/etc/nginx/conf.d" ]; then
        NGINX_CONF="/etc/nginx/conf.d/cloudflare_auth.conf"
    else
        NGINX_CONF="/etc/nginx/nginx.conf"
    fi
fi

echo "========== 2. 输入验证数据 =========="
read -p "请输入完整的验证 URL: " AUTH_URL
read -p "请输入期望的响应内容 (Body): " AUTH_BODY

if [ -z "$AUTH_URL" ] || [ -z "$AUTH_BODY" ]; then
    echo "❌ 错误：URL 或 响应内容不能为空！"
    exit 1
fi

# 提取文件名
FILE_NAME=$(basename "$AUTH_URL")
CHALLENGE_DIR="$WEB_ROOT/.well-known/acme-challenge"

echo "-> 正在创建验证目录..."
mkdir -p "$CHALLENGE_DIR"

echo "-> 正在写入验证文件..."
echo -n "$AUTH_BODY" > "$CHALLENGE_DIR/$FILE_NAME"

# 权限设置
chown -R www-data:www-data "$WEB_ROOT" 2>/dev/null || chown -R nginx:nginx "$WEB_ROOT" 2>/dev/null
chmod -R 755 "$WEB_ROOT"

echo "========== 3. 配置 Nginx 规则 =========="
# 如果配置文件还不存在，或者里面没有 acme-challenge，就写入配置
if [ ! -f "$NGINX_CONF" ] || ! grep -q "acme-challenge" "$NGINX_CONF"; then
    echo "-> 正在写入 Nginx 规则至 $NGINX_CONF ..."
    
    cat << EOF > "$NGINX_CONF"
server {
    listen 80 default_server;
    listen [::]:80 default_server;
    server_name _; 

    location /.well-known/acme-challenge/ {
        root $WEB_ROOT;
        try_files \$uri =404;
        default_type text/plain;
    }
}
EOF
fi

echo "========== 4. 启动并重载 Nginx =========="
systemctl enable nginx >/dev/null 2>&1
systemctl restart nginx

# 验证 Nginx 状态
if systemctl is-active --quiet nginx; then
    echo "✅ Nginx 运行正常！"
else
    echo "❌ 警告：Nginx 启动失败，请检查端口 80 是否被其他程序（如 Apache/Caddy）占用。"
    exit 1
fi

echo "========================================="
echo "🎉 所有配置已完成！"
echo "你可以尝试在本地或浏览器访问以下地址测试："
echo "curl -i $AUTH_URL"
echo "========================================="
