# Armbian (ARM64) AstrBot + SnowLuma + Windows 桌面桌宠 一键部署套件

一套专为 **黑豹 X2 / 树莓派 / 各类 ARM64 Armbian 软路由** 整理的原生零魔改部署模板（`AstrBot` + `SnowLuma` + 原生 `LinuxQQ 3.2.32-52194` + Windows WPF 桌面桌宠），**0 个人隐私、0 API Key 残留**。

## 目录结构
- `install.sh`：Armbian/Debian ARM64 一键安装脚本
- `systemd/`：`astrbot.service`、`snowluma.service`、`linuxqq.service` 开机自启模板
- `astrbot_plugin_xiaoshandian_pet_api/`：桌宠后端 HTTP 插件（端口 `8099`，支持看屏吐槽、投喂小鱼干、背包图鉴、反思记忆等）
- `windows-pet/`：Windows 端零依赖 WPF 桌宠（修改 `pet.ps1` 顶部 IP 后双击 `Start_Xiaoshandian_Pet.bat` 启动）

## 3 步快速上手
1. 在 Armbian（ARM64）上拉取仓库并运行 `bash install.sh`；
2. 解压 `SnowLuma`（linux-arm64）至 `/opt/SnowLuma` 并安装官方 `LinuxQQ 3.2.32-52194`（arm64 `.deb`），启动 3 个 systemd 服务；
3. 打开 SnowLuma WebUI（`:5099`）注入并扫码登录 QQ，在 **WS 客户端** 填入 `ws://127.0.0.1:6199/ws` 和 AstrBot OneBot Token，即可上线！