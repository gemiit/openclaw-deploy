#!/bin/sh
set -eu
umask 077

templates=${1:?provide the deployment template directory}
state=${OPENCLAW_STATE_DIR:?set OPENCLAW_STATE_DIR}
config=${OPENCLAW_CONFIG_PATH:?set OPENCLAW_CONFIG_PATH}

node <<'NODE'
const env = process.env;
function requireValue(name, pattern) {
  const value = env[name] || '';
  if (!value || value.includes('REPLACE') || !pattern.test(value)) {
    throw new Error(`Set ${name} to a valid value in .env`);
  }
  return value;
}

requireValue('OPENCLAW_GATEWAY_TOKEN', /^\S+$/);
requireValue('KIMI_API_KEY', /^\S+$/);
requireValue('OPENCLAW_TEAM_MODEL', /^kimi\/[a-z0-9.\[\]-]+$/);
requireValue('FEISHU_CHIEF_APP_ID', /^cli_[a-zA-Z0-9]+$/);
requireValue('FEISHU_CHIEF_APP_SECRET', /^\S+$/);
requireValue('FEISHU_CHIEF_OWNER_OPEN_ID', /^ou_[a-zA-Z0-9]+$/);
NODE

lock=$state/.openclaw-deploy-init.lock
if ! mkdir "$lock"; then
  printf '%s\n' 'Initialization lock exists. Check that no initializer is running before clearing it.' >&2
  exit 1
fi
staged_config=
cleanup() {
  if [ -n "$staged_config" ]; then
    rm -f "$staged_config" "$staged_config.bak" "$staged_config.bak.1"
  fi
  rmdir "$lock"
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM

if [ -e "$config" ]; then
  node dist/index.js config validate
  printf '%s\n' 'OpenClaw configuration already exists.'
  exit 0
fi

staged_config=$(mktemp "$state/.openclaw-deploy-config.XXXXXXXX")
printf '{}\n' > "$staged_config"

# The installer persists package records in the state directory. Use a staging
# config so the gateway cannot see an incomplete set of channel bindings.
OPENCLAW_CONFIG_PATH=$staged_config node dist/index.js plugins install npm:@openclaw/kimi-provider@2026.12.7 --force --accept-capabilities
OPENCLAW_CONFIG_PATH=$staged_config node dist/index.js plugins install npm:@openclaw/feishu@2026.12.7 --force --accept-capabilities
OPENCLAW_CONFIG_PATH=$staged_config node dist/index.js plugins install npm:@openclaw/parallel-plugin@2026.12.7 --force --accept-capabilities

copy_if_missing() {
  if [ ! -e "$2" ]; then
    cp "$1" "$2"
  fi
}

for name in agents channels gateway plugins tools; do
  copy_if_missing "$templates/config/$name.json" "$state/$name.json"
done

for agent_template in "$templates"/agents/*; do
  [ -f "$agent_template/AGENTS.md" ] || continue
  workspace=$state/workspaces/${agent_template##*/}
  mkdir -p "$workspace"
  for name in AGENTS.md SOUL.md IDENTITY.md USER.md; do
    [ -f "$agent_template/$name" ] || continue
    copy_if_missing "$agent_template/$name" "$workspace/$name"
  done
done

cp "$templates/config/openclaw.json" "$staged_config"
OPENCLAW_CONFIG_PATH=$staged_config node dist/index.js config validate
mv "$staged_config" "$config"
printf '%s\n' 'OpenClaw configuration is ready.'
