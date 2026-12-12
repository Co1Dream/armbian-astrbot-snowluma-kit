#!/usr/bin/env bash
set -euo pipefail

echo "=== [1/5] 安装基础依赖 (Armbian / Debian ARM64) ==="
apt-get update
apt-get install -y git curl wget tar xvfb ffmpeg python3 python3-venv python3-pip \
  libgbm1 libnss3 libatk1.0-0 libatk-bridge2.0-0 libcups2 libdrm2 libxkbcommon0 \
  libxcomposite1 libxdamage1 libxfixes3 libxrandr2 libasound2 libgtk-3-0

echo "=== [2/5] 安装 AstrBot 至 /opt/AstrBot ==="
if [ ! -d /opt/AstrBot ]; then
  git clone --depth=1 https://github.com/AstrBotDevs/AstrBot.git /opt/AstrBot
fi
cd /opt/AstrBot
python3 -m venv .venv
/opt/AstrBot/.venv/bin/pip install --upgrade pip
/opt/AstrBot/.venv/bin/pip install -r requirements.txt

echo "=== [3/5] 预装桌宠后端插件 ==="
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
mkdir -p /opt/AstrBot/data/plugins
cp -r "${SCRIPT_DIR}/astrbot_plugin_xiaoshandian_pet_api" /opt/AstrBot/data/plugins/

echo "=== [4/5] 安装 systemd 服务模板 ==="
cp "${SCRIPT_DIR}/systemd/"*.service /etc/systemd/system/
systemctl daemon-reload
systemctl enable astrbot.service

echo "=== [5/5] 后续两步手动确认 ==="
echo "1. 下载 SnowLuma (linux-arm64) 解压到 /opt/SnowLuma，确认 webui.json 监听 0.0.0.0:5099 后执行："
echo "   systemctl enable --now snowluma.service"
echo "2. 安装官方 LinuxQQ 3.2.32-52194 (arm64 .deb)：dpkg -i QQ_3.2.32_*_arm64*.deb && apt-get -f install -y"
echo "   然后执行：systemctl enable --now linuxqq.service"
echo "3. 启动 AstrBot：systemctl start astrbot.service"
echo "   WebUI: http://<设备IP>:6185 | SnowLuma: http://<设备IP>:5099"
echo "   在 SnowLuma -> WS 客户端 填入 ws://127.0.0.1:6199/ws 及 AstrBot OneBot Token 即可完成连接！"