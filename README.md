# OpenClaw 部署

目前运行一个主 Agent `chief`。它采用 OpenClaw 官方 **Chief of Staff**（`coordinator`）角色，通过飞书私聊接收任务，由 Kimi Coding 执行。只有白名单用户可以私聊。

部署使用 OpenClaw `2026.12.7-browser`，飞书、Kimi 和 Parallel 插件均固定为 `2026.12.7`。[角色目录](agents/chief/)中的四个 Markdown 文件是同版本官方 CLI 生成的原件，初始化时复制到运行工作区。 [官方角色模板](https://docs.openclaw.ai/cli/agents#role-templates)

## 首次部署

### 1. 准备凭证

- **飞书**。创建一个企业自建应用，开启机器人能力，将应用的可用范围设为你的账号。开通接收私聊消息 `im:message.p2p_msg:readonly` 和以应用身份发送消息 `im:message:send_as_bot` 的权限。 [飞书接收消息事件](https://open.feishu.cn/document/server-docs/im-v1/message/events/receive)
- **飞书用户 ID**。获取你在这个应用下的 `open_id`。按手机号或邮箱查询时，使用该应用的身份并设置 `user_id_type=open_id`，查询受应用的通讯录权限及数据范围限制。 [飞书用户 ID 查询](https://open.feishu.cn/document/server-docs/contact-v3/user/batch_get_id)
- **Kimi**。在 Kimi Code Console 创建会员 API Key。默认模型为 `kimi/k3.1-pro`，可用 `OPENCLAW_TEAM_MODEL` 指定会员支持的模型。 [Kimi Code Console](https://www.kimi.com/code/console) · [模型与会员要求](https://www.kimi.com/code/docs/en/kimi-code/models.html)

### 2. 创建本地配置和数据目录

在 Docker 已启动的 Linux 部署机上，从仓库根目录执行。

```sh
cp -n .env.example .env
chmod 600 .env
openssl rand -hex 32
sudo install -d -m 700 -o 1000 -g 1000 data/state
```

在 `.env` 中填写以下值。

| 变量 | 值 |
| --- | --- |
| `OPENCLAW_GATEWAY_TOKEN` | 上一步生成的随机值 |
| `KIMI_API_KEY` | Kimi Code 会员 API Key |
| `FEISHU_CHIEF_APP_ID` | 飞书应用的 App ID |
| `FEISHU_CHIEF_APP_SECRET` | 飞书应用的 App Secret |
| `FEISHU_CHIEF_OWNER_OPEN_ID` | 你的 `open_id` |

`.env` 和默认数据目录 `data/` 已被 Git 忽略。如果通过 `OPENCLAW_TEAM_STATE_DIR` 更改状态目录，请把对应目录的所有者设为容器使用的 UID/GID `1000:1000`。

### 3. 初始化并启动

```sh
docker compose config --quiet
docker compose pull openclaw-gateway
docker compose run --rm openclaw-init
docker compose up -d --wait openclaw-gateway
```

初始化会安装插件、校验部署配置，并把角色文件复制到默认路径 `data/state/workspaces/chief/`。状态持久化在宿主机，管理端口默认监听 `127.0.0.1:18790`。

Gateway 启动后，在飞书应用的事件订阅页选择 **使用长连接接收事件**，订阅 `im.message.receive_v1`，保存并发布版本。飞书的 WebSocket 连接由 Gateway 发起。 [飞书事件订阅](https://open.feishu.cn/document/server-docs/event-subscription-guide/overview)

### 4. 验证

```sh
docker compose ps
docker compose logs --tail=100 openclaw-gateway
docker compose exec -T openclaw-gateway node dist/index.js channels status --probe
docker compose exec -T openclaw-gateway node dist/index.js agents list --bindings
docker compose exec -T openclaw-gateway node dist/index.js models list --provider kimi
```

确认飞书账号绑定到 `chief`。用白名单账号私聊机器人，收到回复后，再核对白名单外的账号无法获得回复。模型列表用于确认模型配置，私聊回复用于验证实际调用。

## 联网与执行工具

- `web_search` 用免密钥的 Parallel Search (Free) 查找公开网页。 [搜索文档](https://docs.openclaw.ai/tools/parallel-search)
- `web_fetch` 读取指定 URL 的正文。 [网页读取文档](https://docs.openclaw.ai/tools/web-fetch)
- `browser` 使用镜像内置的无界面 Chromium 和托管的 `openclaw` 浏览器配置。为兼容容器环境，Chromium 以 `browser.noSandbox: true` 启动。 [浏览器容器排障](https://docs.openclaw.ai/tools/browser-linux-troubleshooting)
- `exec` 在 Gateway 容器中执行命令，后台进程由 `process` 查看和管理。 [命令执行文档](https://docs.openclaw.ai/tools/exec)

首次初始化会应用以上配置。已有部署使用仓库默认工具和插件配置时，在更新仓库后执行以下命令。

```sh
docker compose stop openclaw-gateway &&
docker compose run --rm --no-deps --entrypoint sh openclaw-init -ec '
  node dist/index.js plugins install npm:@openclaw/parallel-plugin@2026.12.7 --force --accept-capabilities
  cp /opt/openclaw-deploy/config/tools.json /opt/openclaw-deploy/config/plugins.json "$OPENCLAW_STATE_DIR/"
  node -p "JSON.stringify({browser: require(\"/opt/openclaw-deploy/config/openclaw.json\").browser})" |
    node dist/index.js config patch --stdin
  node dist/index.js config validate
' &&
docker compose up -d --wait openclaw-gateway
```

如果已有自定义配置，在状态目录的 `tools.json` 和 `plugins.json` 中合并仓库新增的工具与插件设置，再执行配置校验和启动。

验证时可以在飞书私聊分别让 `chief` 读取 `https://example.com` 的正文、用浏览器打开该页面，以及运行 `pwd` 查看工作目录。

## 日常维护

- 修改 `.env` 后执行 `docker compose up -d --force-recreate --wait openclaw-gateway`。
- [config/](config/) 和 [agents/](agents/) 是初始化模板。运行中的配置和工作区位于状态目录。修改角色时先备份，再更新实际工作区文件。对已有部署重新运行初始化只会校验配置。
- 备份时先停止 Gateway，将 `.env` 和整个状态目录存入受限目录，再启动服务。状态目录包含会话、记忆、认证数据和插件记录。
