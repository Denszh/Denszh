#!/bin/bash
# 刷新 Denszh README 里 tokscale 统计图的版本参数（防 GitHub camo 缓存）
# 说明: README 的 "Token Usage by Model" 文本块已移除，这里只负责统计图 URL 的 v= 参数。
# 流程: 拉取最新 token 数据 → 与上次快照比对 → 有变化才更新 v 参数 → 分支 → PR → 自动合并
set -euo pipefail

# launchd 环境 PATH 不包含 homebrew，显式设置
export PATH="/opt/homebrew/bin:/usr/local/bin:$HOME/.bun/bin:/usr/bin:/bin:/usr/sbin:/sbin"

REPO="$HOME/imports/denszh-repo"
LOG="$HOME/.config/tokscale/readme-update.log"
TMP_JSON="$HOME/.config/tokscale/readme-models.json"
LAST_SUM="$HOME/.config/tokscale/readme-models.sum"

log() { echo "[$(date '+%Y-%m-%d %H:%M:%S')] $*" >>"$LOG"; }

log "=== 开始 ==="

cd "$REPO"
git checkout main >>"$LOG" 2>&1 || true
git pull --rebase --autostash --quiet 2>>"$LOG" || { log "git pull 失败"; exit 1; }

# 1. 生成最新模型统计 JSON
cd /tmp
if ! bunx tokscale@latest models --json --group-by model 2>/dev/null > "$TMP_JSON"; then
    log "生成 models JSON 失败"
    exit 1
fi

# 2. 与上次快照比对（去掉无关字段后算摘要）
SUM=$(python3 - "$TMP_JSON" << 'PYEOF'
import json, sys, hashlib
d = json.load(open(sys.argv[1]))
rows = sorted(
    (e['model'], e['input'] + e['output'] + e['cacheRead'] + e['cacheWrite'])
    for e in d['entries']
)
payload = json.dumps([rows, d['totalMessages']], sort_keys=True)
print(hashlib.sha256(payload.encode()).hexdigest())
PYEOF
)

if [ -f "$LAST_SUM" ] && [ "$(cat "$LAST_SUM")" = "$SUM" ]; then
    log "token 数据无变化，跳过"
    exit 0
fi
echo "$SUM" > "$LAST_SUM"
log "token 数据有变化，刷新图片版本参数"
cd "$REPO"

# 3. 更新 README 里统计图的版本参数（URL 变化 → camo 重新抓取）
export REPO
python3 << 'PYEOF'
import re, os
from datetime import datetime
path = os.path.join(os.environ['REPO'], 'README.md')
readme = open(path).read()
v = datetime.now().strftime('%Y%m%d%H%M')
new = re.sub(
    r'https://tokscale\.ai/api/embed/Denszh/svg\?[^)\s"]*',
    f'https://tokscale.ai/api/embed/Denszh/svg?template=graph&color=purple&graph=1&v={v}',
    readme, count=1)
open(path, 'w').write(new)
PYEOF

if git diff --quiet README.md; then
    log "README 无变化，跳过"
    exit 0
fi

# 4. 提交 + PR + 自动合并
BRANCH="update-usage-$(date +%Y%m%d-%H%M)"
git checkout -b "$BRANCH" >>"$LOG" 2>&1
git add README.md
git commit -m "docs: refresh tokscale stats image" >>"$LOG" 2>&1
git push -u origin "$BRANCH" >>"$LOG" 2>&1
PR_URL=$(gh pr create --head "$BRANCH" --title "docs: refresh tokscale stats image" --body "自动刷新 tokscale 统计图版本参数，避免 GitHub 图片缓存" 2>>"$LOG")
log "创建 PR: $PR_URL"
gh pr merge --merge --delete-branch >>"$LOG" 2>&1
log "PR 已合并"
git checkout main >>"$LOG" 2>&1
git reset --hard origin/main >>"$LOG" 2>&1

log "=== 完成 ==="
