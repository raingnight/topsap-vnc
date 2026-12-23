# topsap-vnc

把天融信 TopSAP（SSL VPN）官方 Linux GUI 客户端跑在 Docker 里，通过 VNC
手动登录，支持短信验证码等二次认证；登录成功后提供 SOCKS5 代理。

和纯命令行版（如 libra146/docker-topsap 用 expect 自动填账号密码）不同，
这里跑的是官方图形界面，登录流程和你在 Windows 上用客户端完全一样，
所以服务端开启短信 2FA 也能过。

## 原理

容器内三个部分：

- `sv_websrv`：TopSAP 后端服务，监听 127.0.0.1:7443，登录成功后创建 tun0
- TigerVNC + flwm：提供 5901 端口的远程桌面
- TopSAP Electron GUI：在 VNC 桌面里运行，你手动填服务器、账号、密码、短信码

一个 watcher 进程盯着 tun0，出现后自动设置 MTU、NAT，并启动 Dante
SOCKS5（1080 端口）；隧道断开时停掉代理，重新登录后自动恢复。

客户端 deb 包在构建时从天融信官网下载并校验 SHA256（锁定版本
3.6.3.33.2.22375，amd64/arm64），本仓库不分发厂商软件。

## 快速开始

需要 Docker Engine + Compose v2，宿主机为 Linux（x86_64 或 arm64），
且有 `/dev/net/tun`。

```bash
./setup.sh                  # 生成机器 UUID 和 VNC 密码（写入 .env）
docker compose up -d --build
```

然后用 VNC 客户端连接 `127.0.0.1:5901`，密码是 `.env` 里的
`VNC_PASSWORD`（setup.sh 会打印）。在桌面里完成 TopSAP 登录：
填服务器地址、用户名、密码，收到短信后输入验证码。

登录成功后，应用配置 SOCKS5 代理 `127.0.0.1:1080` 即可访问内网，例如：

```bash
curl --socks5-hostname 127.0.0.1:1080 https://内网地址/
```

查看日志：

```bash
docker compose logs -f
docker compose exec topsap tail -f /var/log/sv_websrv.log /var/log/topsap-gui.log
```

## 配置

| 变量 | 默认 | 说明 |
|---|---|---|
| `VNC_PASSWORD` | 必填（.env） | VNC 桌面密码，协议限制只取前 8 位 |
| `VNC_GEOMETRY` | `1280x800` | VNC 桌面分辨率 |
| `VPN_MTU` | `1300` | tun0 的 MTU，链路不稳时可调小 |

构建参数（`docker compose build --build-arg ...` 或改 compose.yml）：

| 参数 | 说明 |
|---|---|
| `TOPSAP_DEB_URL` | 覆盖客户端 deb 下载地址（镜像源/新版本） |
| `TOPSAP_DEB_SHA256` | 与上面配套的 SHA256，留空则跳过校验 |

## 注意事项

- **端口只绑回环**：compose 里 5901/1080 都绑 `127.0.0.1`。容器跑在
  服务器上时，用 SSH 隧道转发，不要把 VNC 或无鉴权的 SOCKS5 直接暴露公网：
  `ssh -L 5901:127.0.0.1:5901 -L 1080:127.0.0.1:1080 user@server`
- **机器标识**：TopSAP 用 `/sys/class/dmi/id/product_uuid` 作设备 ID。
  compose 把本地 `product_uuid` 文件挂进去固定它，避免和宿主机或其他
  机器撞 ID 导致账号被服务端禁用。这个文件生成一次后不要删、不要换，
  也不要在多台机器上共用同一个。
- **登录状态不持久**：GUI 配置（服务器地址等）存在 volume 里会保留，
  但 VPN 会话本身重启容器后要重新登录、重新收短信码，这是 2FA 的本意。
- **WSL2**：需要确认 WSL2 内核有 tun 设备（`ls /dev/net/tun`），
  Docker Desktop 的 Linux VM 里一般可用，但网络模式差异可能影响代理访问。
- 容器需要 `NET_ADMIN` 权限和 tun 设备，这是 VPN 客户端的固有要求；
  厂商后端以容器 root 运行，不要把这个容器当作安全边界。

## 常见问题

- **构建时 apt 很慢**：在 `.env` 里加一行 `APT_MIRROR=mirrors.aliyun.com`
  再重新构建，apt 会走国内镜像。
- **构建时下载 deb 失败**：官网对部分境外 IP 会掐断连接。在国内网络
  构建，或用 `TOPSAP_DEB_URL` 指向你自己的镜像地址；也可以手动下载
  官方 deb 后改名为 `packages/topsap.deb` 放进项目目录，构建会优先用它。
- **VNC 连上了但没看到登录窗口**：看 `docker compose logs` 和容器内
  `/var/log/topsap-gui.log`；GUI 偶发崩溃时重启容器即可。
- **登录成功但 SOCKS5 不通**：确认日志里有 “SOCKS5 proxy ready”，
  并检查内网目标是否需要用域名解析（curl 加 `--socks5-hostname`）。
- **短信码输对了还失败**：多半是服务器地址/端口或客户端版本与网关不匹配，
  先在官方 Windows 客户端确认同样的信息能登录。

## 说明

本项目是社区封装，不是天融信官方项目。TopSAP 客户端版权归天融信所有，
请在获得授权的范围内使用，遵守你所在单位的 VPN 使用政策。
