# Tailscale-Private-DERP

自建一个只给自己 tailnet 用的 Tailscale DERP 中继服务器。用 Docker Compose 一条命令启动，陌生设备无法使用。

- **从官方源码构建**：`tailscale.com/cmd/derper`，版本固定，升级要手动改。
- **只认自己的设备**：derper 开启 `-verify-clients`，每个连接都会去问同机的 tailscaled 这台设备在不在你的 tailnet 里，不在就断开。
- **域名、IP 都能用**：有域名时自动申请 Let's Encrypt 证书。没有域名时直接用公网 IP 和自签名证书。
- **端口可改**：80、443 被占用时可以换成高位端口。
- **不改宿主机网络**：用于验证的 tailscaled 以 userspace 模式运行，不创建网卡，不改路由和 iptables。

## 目录

- [它是做什么的](#它是做什么的)
- [部署前准备](#部署前准备)
- [部署步骤](#部署步骤)
- [给 AI 的部署说明](#给-ai-的部署说明)
- [日常运维](#日常运维)
- [常见问题](#常见问题)
- [中国大陆服务器](#中国大陆服务器)
- [使用 Headscale](#使用-headscale)
- [安全说明](#安全说明)
- [选服务器与成本](#选服务器与成本)
- [文件说明](#文件说明)

## 它是做什么的

Tailscale 的设备之间会先尝试直接连接（打洞）。直连失败时，流量要经过一个中继服务器转发，这个中继就是 DERP。官方 DERP 节点大多在海外，国内访问慢。自建一个离你近的 DERP 能明显改善直连失败时的速度。

```
设备 A ──┐                      ┌── 设备 B
         │   直连失败时          │
         └──► 你的 DERP 服务器 ◄─┘
              ├─ derper     转发流量、提供 STUN
              └─ tailscale  登录你的 tailnet，告诉 derper 谁是自己人
```

需要知道的几点：

- DERP 转发的是 WireGuard 加密后的数据，服务器看不到内容。
- DERP 不是控制服务器。设备仍然通过 Tailscale 官方（或 Headscale）登录，DERP 只负责中继。
- 能直连时设备不会走 DERP。`tailscale status` 显示 `direct` 是正常的。

## 部署前准备

逐项确认，全部满足再开始。

| 项目 | 要求 |
|---|---|
| 服务器 | 有公网 IPv4 的 Linux 云主机或 VPS。1 核 CPU、512 MB 内存就够 |
| Docker | Docker 20.10 及以上，以及 Docker Compose（`docker compose` 或旧版 `docker-compose` 均可） |
| Tailscale 账号 | 已经有一个 tailnet，设备已经能正常登录 |
| 地址 | **二选一**：一个解析到服务器的域名，或者直接用服务器公网 IP |
| 端口 | 下表中的端口能从公网访问 |

| 端口 | 协议 | 用途 | 必需吗 |
|---|---|---|---|
| 443（或你自定的端口） | TCP | DERP 中继本身 | 必需 |
| 3478 | UDP | STUN，帮设备发现自己的公网地址 | 强烈建议 |
| 80 | TCP | Let's Encrypt 申请证书 | 只有域名模式需要 |

检查 Docker 是否就绪：

```sh
docker --version
docker compose version || docker-compose version
```

> 本文命令统一写作 `docker compose`。如果你的服务器只有旧版，把它换成 `docker-compose`，用法相同。

## 部署步骤

下面每一步都写了做完后应该看到什么。和描述不一致时先别往下走，去看[常见问题](#常见问题)。

### 第 1 步：下载项目

在服务器上执行：

```sh
git clone https://github.com/CplusHua/Tailscale-Private-DERP.git
cd Tailscale-Private-DERP
```

### 第 2 步：填写配置

```sh
cp .env.example .env
```

用编辑器打开 `.env`。根据你有没有域名，按下面其中一种填写。

**方式 A：有域名（推荐）**

先在 DNS 服务商处加一条 A 记录，把域名指向服务器公网 IP。用 Cloudflare 时要关闭代理（灰色云朵），否则 DERP 连不上。

```dotenv
DERP_HOSTNAME=derp.example.com
DERP_CERT_MODE=letsencrypt
DERP_ACME_EMAIL=你的邮箱
DERP_HTTP_PORT=80
DERP_HTTPS_PORT=443
```

**方式 B：没有域名，直接用 IP**

```dotenv
DERP_HOSTNAME=203.0.113.10      # 换成服务器的公网 IPv4
DERP_CERT_MODE=manual
DERP_HTTPS_PORT=443             # 443 被占用时可改成高位端口，例如 33443
DERP_HTTP_PORT=80               # 80 被占用时可改成高位端口，例如 33480
```

所有配置项：

| 变量 | 说明 | 默认值 |
|---|---|---|
| `DERP_HOSTNAME` | 设备访问服务器用的域名或公网 IP | 必填 |
| `DERP_CERT_MODE` | `letsencrypt`（域名）或 `manual`（IP，或自备证书） | `letsencrypt` |
| `DERP_ACME_EMAIL` | Let's Encrypt 通知邮箱 | 空 |
| `DERP_HTTP_PORT` | 宿主机 HTTP 端口。域名模式必须是 80 | `80` |
| `DERP_HTTPS_PORT` | 宿主机 DERP 端口 | `443` |
| `DERP_STUN_PORT` | 宿主机 STUN 端口（UDP） | `3478` |
| `TAILSCALE_VERSION` | derper 和 tailscale 容器共用的版本 | `v1.104.7` |
| `GOPROXY` | 构建镜像时下载 Go 依赖用的代理 | `https://proxy.golang.org,direct` |
| `TS_HOSTNAME` | 验证用的 tailscale 容器在管理后台显示的名字 | `derper` |
| `TS_AUTHKEY` | 预授权密钥。留空就用浏览器登录 | 空 |
| `TS_EXTRA_ARGS` | 额外的 `tailscale up` 参数。只有 Headscale 用户需要 | 空 |

### 第 3 步：放行端口

在云服务商的**安全组**里放行第 2 步用到的端口：TCP `DERP_HTTPS_PORT`、UDP `DERP_STUN_PORT`，域名模式再加 TCP 80。

服务器本机的防火墙一般不用改。Docker 发布的端口会自己写入 iptables 规则。

### 第 4 步：构建镜像

```sh
docker compose build
```

第一次大约需要 2 到 5 分钟，要从网络下载 Go 依赖。结尾出现 `naming to docker.io/local/tailscale-derper` 或 `Successfully tagged` 即为成功。服务器在中国大陆、卡在 `go: downloading` 时，看[中国大陆服务器](#中国大陆服务器)。

### 第 5 步：启动 tailscale 容器并登录

derper 要靠这个容器判断谁是自己人，所以**必须先让它登录**，再启动 derper。

```sh
docker compose up -d --no-deps tailscale
docker compose logs tailscale | grep -A3 'To authenticate'
```

会看到一个链接：

```
To authenticate, visit:

	https://login.tailscale.com/a/xxxxxxxxxxxx
```

在浏览器打开链接，用**你设备登录 Tailscale 的同一个账号**登录。然后确认登录成功：

```sh
docker compose exec tailscale tailscale status | head -3
```

能看到你 tailnet 里其他设备的列表，就说明成功了。

### 第 6 步：关闭这台设备的 key 过期

这一步很重要。进入 [Tailscale 管理后台 Machines 页面](https://login.tailscale.com/admin/machines)，找到名为 `derper` 的设备，在 "..." 菜单里选 **Disable key expiry**。

不做这一步，它的 key 默认 180 天后过期。过期之后 derper 会拒绝所有设备，包括你自己的。

### 第 7 步：启动 derper

```sh
docker compose up -d
docker compose ps
```

两个容器都是 `Up` 即可。约 30 秒后 `tailscale-derper` 会显示 `(healthy)`。

在你自己的电脑上测试能否访问（把地址和端口换成你的）：

```sh
curl -k https://derp.example.com:443/derp/probe -o /dev/null -w '%{http_code}\n'
```

输出 `200` 说明 DERP 端口通了。

### 第 8 步：记下证书指纹（只有 IP 模式需要）

```sh
docker compose logs derper | grep -A1 'self-signed'
```

会看到类似这样一行：

```
{"Name":"custom","RegionID":900,"HostName":"203.0.113.10","CertName":"sha256-raw:0123abcd..."}
```

把 `CertName` 的完整值复制下来，下一步要用。设备靠它确认连的是你的服务器。

### 第 9 步：把服务器加入 DERP map

打开 [Tailscale 管理后台 Access controls 页面](https://login.tailscale.com/admin/acls/file)，在策略文件最外层（和 `acls`、`grants` 同级）加入 `derpMap`。

**方式 A（域名）：**

```json
"derpMap": {
  "OmitDefaultRegions": false,
  "Regions": {
    "900": {
      "RegionID": 900,
      "RegionCode": "private",
      "RegionName": "Private DERP",
      "Nodes": [{
        "Name": "private-1",
        "RegionID": 900,
        "HostName": "derp.example.com",
        "DERPPort": 443,
        "STUNPort": 3478
      }]
    }
  }
}
```

**方式 B（IP）：**

```json
"derpMap": {
  "OmitDefaultRegions": false,
  "Regions": {
    "900": {
      "RegionID": 900,
      "RegionCode": "private",
      "RegionName": "Private DERP",
      "Nodes": [{
        "Name": "private-1",
        "RegionID": 900,
        "HostName": "203.0.113.10",
        "IPv4": "203.0.113.10",
        "DERPPort": 443,
        "STUNPort": 3478,
        "CanPort80": false,
        "CertName": "sha256-raw:第 8 步复制的完整指纹"
      }]
    }
  }
}
```

填写要点：

- `DERPPort` 要和 `.env` 里的 `DERP_HTTPS_PORT` 一致，`STUNPort` 要和 `DERP_STUN_PORT` 一致。
- `OmitDefaultRegions` 保持 `false`，你的服务器挂了时设备还能用官方中继。改成 `true` 就只用你的服务器。
- 设备上什么都不用改。保存后大约一分钟内，设备会自动拿到新配置。

### 第 10 步：确认生效

**在任意一台装了 Tailscale 的设备上：**

```sh
tailscale netcheck
```

在 `DERP latency` 列表里能看到 `Private DERP` 和延迟数字，就说明设备连上了你的服务器。

**在服务器上，查看现在有哪些设备连着：**

```sh
docker compose exec derper wget -qO- 'http://127.0.0.1/debug/clients/?all=1&format=json' | grep -E '"(remote|home)"'
```

能看到你设备的公网 IP，说明它们已经在用这台中继。陌生设备连上来会被立即断开，日志里会出现 `not authorized`：

```sh
docker compose logs derper | grep 'not authorized'
```

**想亲眼看到流量走中继：** 让一台设备连手机热点，然后在它上面执行：

```sh
tailscale ping <另一台设备的名字>
```

前几次回复出现 `via DERP(private)`，之后变成直连，都是正常的。

部署完成。

## 给 AI 的部署说明

这一节给 AI 编程助手（Claude Code、Cursor、Codex 等）看。把这个仓库交给 AI，并告诉它服务器的 SSH 地址，就可以按下面的流程部署。

**需要向用户确认的信息：**

1. 服务器 SSH 地址、端口、用户名。
2. 用域名还是 IP。用域名时，域名是否已经解析到服务器（用 `dig +short <域名>` 核实）。
3. 80、443 是否已被服务器上的其他服务占用（用 `ss -lntup` 核实）。被占用就改用高位端口。

**流程：**

1. 检查服务器：`docker --version`，`docker compose version || docker-compose version`。旧版 Compose 用 `docker-compose`。
2. 在服务器目标目录执行 `git clone https://github.com/CplusHua/Tailscale-Private-DERP.git`。服务器访问不了 GitHub 时，从本地复制仓库文件过去，不要复制本地的 `.env`、`data/`、`tailscale/`。
3. 在服务器上根据 `.env.example` 生成 `.env`，按第 2 步填写，并设置 `chmod 600 .env`。
4. 构建镜像：`docker compose build`。服务器在中国大陆时设置 `GOPROXY=https://goproxy.cn,direct`。构建仍然失败时，在本地执行 `docker buildx build --platform linux/amd64` 构建，再用 `docker save | gzip` 打包、`docker load` 导入到服务器。`tailscale/tailscale` 镜像拉不下来时同样处理。
5. `docker compose up -d --no-deps tailscale`，从日志中取出 `https://login.tailscale.com/a/...` 链接交给用户，**等待用户登录**。用 `docker compose exec tailscale tailscale status` 确认状态为已登录后再继续。
6. 提醒用户在管理后台为 `derper` 设备关闭 key expiry。
7. `docker compose up -d`。
8. 验证，以下全部满足才算完成：
   - `docker compose ps` 中两个容器都在运行，derper 为 `healthy`。
   - 在服务器外执行 `curl -k https://<地址>:<DERP_HTTPS_PORT>/derp/probe`，返回 HTTP 200。
   - IP 模式下，从 `docker compose logs derper` 中取出 `CertName`。
9. 把第 9 步的 `derpMap`（填好地址、端口和 `CertName`）交给用户，让用户粘贴到管理后台。
10. 用户添加后，用第 10 步的 `debug/clients` 命令确认用户的设备已经连上。

**注意事项：**

- 不要在 derper 前面加 Nginx 等 HTTP 反向代理。DERP 会在 TLS 里切换到自己的协议，反向代理会把它弄坏。
- 不要删除服务器上的 `data/` 和 `tailscale/` 目录。前者是 DERP 私钥和证书，删了指纹会变；后者是登录状态，删了要重新登录。
- 如果服务器上已有防火墙或 NAT 规则，不要执行 `firewall-cmd --reload` 之类会清空 Docker 规则的命令。

## 日常运维

| 操作 | 命令 |
|---|---|
| 查看状态 | `docker compose ps` |
| 查看 derper 日志 | `docker compose logs -f derper` |
| 查看已连接的设备 | `docker compose exec derper wget -qO- 'http://127.0.0.1/debug/clients/?all=1&format=json'` |
| 查看流量统计 | `docker compose exec derper wget -qO- http://127.0.0.1/debug/varz \| grep ^derp_` |
| 重启 | `docker compose restart` |
| 停止 | `docker compose down` |

**升级版本：** 改 `.env` 里的 `TAILSCALE_VERSION`（版本号见 [Tailscale 发布页](https://github.com/tailscale/tailscale/releases)），然后执行：

```sh
docker compose build
docker compose up -d
```

derper 和 tailscale 容器会一起升级，版本始终保持一致。

**备份：** 只需要备份 `.env`、`data/`、`tailscale/` 三项。迁移到新服务器时把它们带过去，证书指纹和登录状态都不会变。

## 常见问题

| 现象 | 原因和解决 |
|---|---|
| `tailscale netcheck` 里看不到 `Private DERP` | 1. 检查管理后台的 `derpMap` 有没有保存成功。2. 检查 `DERPPort` 是否等于 `DERP_HTTPS_PORT`。3. 在设备上执行 `curl -k https://<地址>:<端口>/derp/probe`，不是 200 就说明安全组没放行 |
| 看得到 `Private DERP` 但没有延迟数字 | UDP 3478 不通。检查安全组有没有放行 **UDP** 3478 |
| 设备连不上，derper 日志有 `not authorized` | 这台设备不在 tailscale 容器登录的那个 tailnet 里。确认第 5 步用的是同一个账号 |
| 所有设备都连不上 | 执行 `docker compose exec tailscale tailscale status`。显示已登出或 key 过期时，重新执行第 5 步登录，并做第 6 步 |
| IP 模式下设备报证书错误 | `CertName` 填错，或者删过 `data/` 导致证书重新生成了。按第 8 步重新取指纹并更新 `derpMap` |
| 域名模式证书申请失败 | 1. `dig +short <域名>` 要返回服务器 IP。2. TCP 80 要能从公网访问。3. Cloudflare 必须关闭代理（灰色云朵） |
| 构建卡在 `go: downloading` | 网络访问不了 Go 官方代理，见[中国大陆服务器](#中国大陆服务器) |
| `tailscale status` 一直显示 `direct`，从不走 DERP | 正常现象。能直连时设备不会走中继，DERP 只在直连失败时使用 |
| `docker compose` 报 `is not a docker command` | 服务器是旧版 Compose，把命令换成 `docker-compose` |

## 中国大陆服务器

**Go 依赖下载慢或失败：** 在 `.env` 里加一行，再重新构建：

```dotenv
GOPROXY=https://goproxy.cn,direct
```

**Docker Hub 镜像拉不下来（`golang`、`alpine`、`tailscale/tailscale`）：** 在能访问的电脑上构建、拉取，再传到服务器：

```sh
# 在本地电脑上
docker buildx build --platform linux/amd64 -t local/tailscale-derper:v1.104.7 --load .
docker pull --platform linux/amd64 tailscale/tailscale:v1.104.7
docker save --platform linux/amd64 local/tailscale-derper:v1.104.7 | gzip > derper.tgz
docker save --platform linux/amd64 tailscale/tailscale:v1.104.7 | gzip > tailscale.tgz
scp derper.tgz tailscale.tgz user@服务器:/tmp/

# 在服务器上
gunzip -c /tmp/derper.tgz | docker load
gunzip -c /tmp/tailscale.tgz | docker load
docker compose up -d --no-build      # 后续步骤都加 --no-build，避免重新构建
```

服务器是 ARM 架构时，把 `linux/amd64` 换成 `linux/arm64`。用 `uname -m` 查看架构：`x86_64` 对应 amd64，`aarch64` 对应 arm64。

## 使用 Headscale

用 Headscale 自建控制服务器时，有两处不同。

**1. 让 tailscale 容器登录到你的 Headscale。** 在 `.env` 里加：

```dotenv
TS_EXTRA_ARGS=--login-server=https://headscale.example.com
```

然后照常执行第 5 步，按 Headscale 的方式批准这台设备。

**2. DERP map 写在 Headscale 配置里。** 新建 `/etc/headscale/derp.yaml`：

```yaml
regions:
  900:
    regionid: 900
    regioncode: private
    regionname: Private DERP
    nodes:
      - name: private-1
        regionid: 900
        hostname: derp.example.com
        derpport: 443
        stunport: 3478
```

IP 模式再加上 `ipv4: 203.0.113.10` 和 `certname: "sha256-raw:..."`。然后在 Headscale 的 `config.yaml` 里引用它：

```yaml
derp:
  server:
    enabled: false
  urls: []        # 清空则不使用官方中继。想保留官方中继作为后备，就不要清空
  paths:
    - /etc/headscale/derp.yaml
```

重启 Headscale 即可。详见 [Headscale DERP 文档](https://github.com/juanfont/headscale/blob/main/docs/ref/derp.md)。

## 安全说明

- **只有你的设备能用。** derper 对每个连接都会问一次同机的 tailscaled，设备不在 tailnet 里就断开。tailscale 容器停止或登出时，derper 拒绝所有设备，宁可不可用也不放外人进来。两个容器都设置了自动重启。
- **STUN 对所有人开放。** STUN 只回复请求方自己的公网地址，不转发任何流量，风险很低。
- **derper 容器权限最小化。** 去掉了全部 Linux capabilities，只保留绑定低端口所需的 `NET_BIND_SERVICE`，并禁止提权。
- **这些文件不要提交或公开**（`.gitignore` 已排除）：

| 路径 | 内容 |
|---|---|
| `.env` | 你的域名、邮箱，可能还有 `TS_AUTHKEY` |
| `data/` | DERP 节点私钥和证书 |
| `tailscale/` | tailscale 容器的登录状态，等同于这台设备的身份 |

## 选服务器与成本

- DERP 需要一台长期运行、能直接监听 TCP 和 UDP 端口的主机。云函数（阿里云函数计算、腾讯云云函数、Vercel 等）不行。
- 设备主要在中国大陆时，优先选香港节点，其次东京。也可以用大陆服务器，前提是有公网 IP。
- Oracle Cloud 的 Always Free ARM 主机可以免费使用，但只能开在账号注册时选定的区域，而且经常没有空余资源。
- 费用主要是主机和流量。DERP 只在直连失败时转发流量，大多数情况下流量很小。

## 文件说明

| 文件 | 作用 |
|---|---|
| `docker-compose.yml` | 定义 `derper` 和 `tailscale` 两个服务 |
| `Dockerfile` | 从 Tailscale 官方源码编译 derper |
| `.env.example` | 配置模板，复制成 `.env` 再修改 |
| `derp-map.example.hujson` | DERP map 模板（域名模式） |

## 参考

- [官方 derper 说明](https://github.com/tailscale/tailscale/tree/main/cmd/derper)
- [Tailscale 自建 DERP 文档](https://tailscale.com/kb/1118/custom-derp-servers)
- [Tailscale 策略文件中的 derpMap](https://tailscale.com/kb/1337/acl-syntax)
- [Headscale DERP 配置](https://github.com/juanfont/headscale/blob/main/docs/ref/derp.md)
