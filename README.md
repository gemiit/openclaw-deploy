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

验证时可以在飞书私聊分别让 `chief` 读取 `https://example.com` 的正文、用浏览器打开该页面，以及运行 `pwd` 查看工作目录。

## 更新已有部署

### 1. 查看变更

在部署机的仓库目录、同一个 shell 中执行。后续命令使用这里记录的提交和路径。

```sh
previous_commit=$(git rev-parse HEAD)
git switch main &&
git pull --ff-only &&
git diff --name-status "$previous_commit" HEAD
```

文档更新到这一步即可。需要更新实例时，通过现有容器查出实际挂载目录，停止 Gateway 后备份。

```sh
gateway_id=$(docker compose ps -a -q openclaw-gateway)
state_dir=$(docker inspect --format '{{range .Mounts}}{{if eq .Destination "/home/node/.openclaw"}}{{.Source}}{{end}}{{end}}' "$gateway_id")

test -n "$state_dir" &&
docker compose stop openclaw-gateway &&
mkdir -p backups &&
backup=$(mktemp -d "$PWD/backups/update.XXXXXXXX") &&
(
  umask 077
  printf '%s\n' "$previous_commit" > "$backup/commit" &&
  printf '%s\n' "$state_dir" > "$backup/state-dir" &&
  install -m 600 .env "$backup/.env" &&
  sudo tar -C "$state_dir" -czf - . > "$backup/state.tar.gz" &&
  printf '备份目录 %s\n' "$backup"
)
```

### 2. 应用变更

如果本次变更涉及环境变量，查看差异并编辑部署机的 `.env`。

```sh
git diff "$previous_commit" HEAD -- .env.example docker-compose.yml
vi .env
```

若切换状态目录，将备份解压到 `.env` 指定的新目录，并把同一 shell 中的 `state_dir` 改为新目录的绝对路径，再应用后续变更。

如果镜像版本变更，拉取新镜像。后续插件安装和配置校验会使用这份镜像。

```sh
docker compose pull openclaw-gateway
```

如果新增或升级 npm 插件，先按发布说明输入完整包名和版本，例如 `npm:@scope/package@版本`，然后安装。 [插件管理](https://docs.openclaw.ai/plugins/manage-plugins)

```sh
printf '插件包名和版本：'
IFS= read -r plugin_spec
test -n "$plugin_spec" &&
docker compose run --rm --no-deps --entrypoint node openclaw-init \
  dist/index.js plugins install "$plugin_spec" --force --accept-capabilities
```

对本次需要应用的每个配置或工作区模板运行 `merge_template`。它以旧模板为基准合并运行文件和新模板。有冲突时原文件仍可用，先手工合并相关字段再继续。

```sh
merge_template() (
  set -eu
  template=$1
  case "$template" in
    config/*) target="$state_dir/${template#config/}" ;;
    agents/*) target="$state_dir/workspaces/${template#agents/}" ;;
    *) printf '请选择 config/ 或 agents/ 下的模板\n' >&2; exit 1 ;;
  esac
  git ls-files --error-unmatch -- "$template" >/dev/null
  test -f "$template"
  if ! sudo test -e "$target"; then
    parent=$(dirname "$target")
    sudo test -d "$parent" || sudo install -d -m 700 -o 1000 -g 1000 "$parent"
    sudo install -m 600 -o 1000 -g 1000 "$template" "$target"
    exit 0
  fi
  scratch=$(mktemp -d)
  trap 'rm -rf "$scratch"' EXIT
  git show "$previous_commit:$template" > "$scratch/base"
  sudo cat "$target" > "$scratch/current"
  git merge-file -p "$scratch/current" "$scratch/base" "$template" > "$scratch/merged"
  sudo install -m 600 -o 1000 -g 1000 "$scratch/merged" "$target"
)

# 将路径换成本次更新中需要应用的文件。
merge_template config/gateway.json
```

`git pull` 更新仓库模板。Gateway 从挂载的状态目录读取实际配置和工作区，已有配置时重新运行 `openclaw-init` 只会校验配置。

### 3. 校验并启动

```sh
docker compose config --quiet &&
docker compose run --rm --no-deps --entrypoint node openclaw-init dist/index.js config validate &&
docker compose up -d --force-recreate --wait openclaw-gateway
```

启动后用 `docker compose ps` 确认服务健康，再按本次变更验证功能。遇到配置警告时，可在 Gateway 容器内用 `node dist/index.js config get <配置路径>` 查看实际生效的值。改过飞书路由、模型或工具时，用白名单账号私聊 `chief` 做一次对应的验证。

### 回滚

将 `backup` 指向第 1 步输出的备份目录。以下命令切回当时的仓库提交和 `.env`，并将状态恢复到备份时间点。回滚前的状态会移到单独目录。

```sh
state_dir=$(cat "$backup/state-dir")
test -n "$state_dir" && test -s "$backup/state.tar.gz" &&
docker compose stop openclaw-gateway &&
git switch --detach "$(cat "$backup/commit")" &&
install -m 600 "$backup/.env" .env &&
hold=$(sudo mktemp -d "${state_dir}.before-restore.XXXXXXXX") &&
sudo mv "$state_dir" "$hold/state" &&
sudo install -d -m 700 -o 1000 -g 1000 "$state_dir" &&
sudo tar -C "$state_dir" -xzf "$backup/state.tar.gz"
```

恢复完成后，执行第 3 步校验并启动。
