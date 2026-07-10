---
name: deploy
description: >-
  Deploy nodemp CRM to production via SSH + rsync + Docker Compose. Distinguishes
  first-time vs routine deployment; runs port and remote directory preflight checks
  before first deploy. Use when the user asks to deploy, release, go live, 上线，
  部署，发版，deploy:full, deploy:migrate, or configure deploy/deploy.env.
disable-model-invocation: false
argument-hint: [frontend|full|migrate|backup]
---

# nodemp 生产部署

通过 **SSH + rsync + Docker Compose** 将 nodemp 发布到远程服务器。

```
浏览器 → nginx:${FRONTEND_PORT} → /          → frontend/dist
                      └── /api/* → directus:8055
```

## 第一步：判定部署类型

**不要假设是首次还是日常发版。** 运行任意部署命令（`npm run deploy` / `deploy:first` 等）时，`deploy.sh` 会**自动**调用 `scripts/pre-deploy-check.sh`（`backup` 除外）。也可单独预检：

```bash
npm run deploy:check
# 或 bash scripts/pre-deploy-check.sh
```

跳过预检（不推荐）：`bash scripts/deploy.sh --skip-check first`

判定逻辑（**本机 `deploy/deploy.log`**，看 `initialized` 字段）：

| 条件 | `deploy_type` | 含义 |
|------|---------------|------|
| 日志中已有相同 `host` + `path` 且 `initialized: true`（或 `mode` 为 `first`/`init`） | `existing` | 日常发版 |
| 无 initialized 记录 | `first` | 首次部署（做端口/目录冲突预检） |
| 无 initialized 且远程目录被其他项目占用 | `first_conflict` | 需重新规划目录/端口 |

`deploy/deploy.log` 是**本机部署日志**（JSON Lines，每行一条），由 `scripts/deploy.sh` 在每次部署成功后追加，**勿提交 git**。  
**首次 vs 日常** 以 `initialized` 为准，不能只看是否有 `frontend` 记录。

```bash
# 查看是否已完成首次初始化
grep '"initialized":true' deploy/deploy.log
```

---

## 首次部署

### 0. 本地配置

```bash
cp deploy/deploy.env.example deploy/deploy.env
# 编辑 DEPLOY_HOST、DEPLOY_PATH、FRONTEND_PORT、DIRECTUS_PORT、PUBLIC_URL
```

### 1. 预检

`npm run deploy:first` 等命令会**自动**运行预检；也可单独执行：

```bash
npm run deploy:check
```

**首次部署必须确认：**

- [ ] SSH 可连接
- [ ] 远程已安装 Docker + Docker Compose
- [ ] `FRONTEND_PORT` 未被占用
- [ ] `DIRECTUS_PORT` 未被占用
- [ ] `DEPLOY_PATH` 不存在、为空、或已是 nodemp 项目（被其他项目占用则阻塞，与端口同等严格）

预检未通过 → **停止部署**，先处理冲突。

### 2. 服务器 `.env`

远程创建（**不要**用 `DEPLOY_SYNC_ENV=1` 覆盖生产 `.env`）：

```bash
ssh ${DEPLOY_USER}@${DEPLOY_HOST}
mkdir -p ${DEPLOY_PATH}
cd ${DEPLOY_PATH}
# 全量同步后：cp .env.example .env
```

生产 `.env` 关键项（须与 `deploy/deploy.env` 端口一致）：

```env
SECRET=<随机 64 位 hex>
ADMIN_EMAIL=admin@qq.com
ADMIN_PASSWORD=<强密码>
PUBLIC_URL=http://<host>:<FRONTEND_PORT>
FRONTEND_PORT=8080
DIRECTUS_PORT=8055
```

生成 SECRET：`openssl rand -hex 32`

### 3. 首次部署（一步完成）

**不要**先 `deploy:full` 再 `init`（会导致 Directus 先建空库、跳过 bootstrap、无管理员）。

```bash
npm run deploy:first         # 构建 + rsync + init-db + docker compose up -d
# 等价于：bash scripts/deploy.sh first
```

`deploy.sh` 会在成功后向 `deploy/deploy.log` 写入 `initialized: true`。

若误跑过 `deploy:full` 未 init，可再执行 `npm run deploy:first`；`init-db.sh` 会检测「有库无用户」并补建管理员。

### 4. 验证

```bash
curl -s -o /dev/null -w "%{http_code}" "${PUBLIC_URL}"
ssh ${DEPLOY_USER}@${DEPLOY_HOST} "cd ${DEPLOY_PATH} && docker compose ps"
```

- CRM：`${PUBLIC_URL}`
- Directus（可选）：`http://${DEPLOY_HOST}:${DIRECTUS_PORT}`
- 部署日志：确认 `deploy/deploy.log` 已追加且含 `"initialized":true`

### 5. 目录权限（若 SQLITE_CANTOPEN）

Directus 容器 uid 1000：

```bash
ssh ${DEPLOY_USER}@${DEPLOY_HOST} "cd ${DEPLOY_PATH} && docker compose down && mkdir -p database uploads && chown -R 1000:1000 database uploads && docker compose up -d"
```

---

## 日常发版

`deploy/deploy.log` 中已有 `initialized: true` 时 **跳过** 端口占用检查。

| 场景 | 命令 |
|------|------|
| **日常发版（默认）** | `npm run deploy` — 同步前后端；`snapshot.yaml` 变更时自动 migrate |
| 仅前端 UI（最快） | `npm run deploy:frontend` |
| 全量同步 + 重启（不检测 snapshot） | `npm run deploy:full` |
| 强制 Schema 迁移 | `npm run deploy:migrate` |
| 仅备份 | `bash scripts/deploy.sh backup`（不跑预检） |
| 跳过构建 | `bash scripts/deploy.sh --no-build frontend` |
| 跳过预检 | `bash scripts/deploy.sh --skip-check release` |

Schema 迁移前建议 dry-run：

```bash
ssh ${DEPLOY_USER}@${DEPLOY_HOST} "cd ${DEPLOY_PATH} && bash scripts/directus-cli.sh schema apply --dry-run /directus/schema/snapshot.yaml"
```

若 dry-run 出现 **drop collection / drop field**（闭包表 metadata 除外）→ 暂停，人工审查。

---

## 目录或端口冲突

预检报 `first_conflict`、端口占用或 `needs_user_choice: true` 时：

1. **立即停止部署**，不要自动改 `deploy/deploy.env`
2. **必须问询用户**，把预检列出的可用选项呈现给用户选择
3. 用户确认后，再更新配置并重跑预检

### 获取可用方案（捆绑推荐）

```bash
bash scripts/pre-deploy-check.sh --json | jq '.available_deploy_options'
```

JSON 关键字段：

- `available_deploy_options` — **推荐用这个**：每项包含 `deploy_path`、`frontend_port`、`directus_port`、`public_url`（整组方案，不要拆开选）
- `available_frontend_ports` / `available_directus_ports` / `available_deploy_paths` — 兼容字段，仅供调试

### 问询用户（必做）

**禁止**自行挑选端口或目录。**必须**用**捆绑编号列表**询问用户（前端端口 + Directus 端口 + 部署目录 + CRM 地址为一组）：

```markdown
预检发现冲突，请确认部署配置：

**当前配置（不可用）**
- 部署目录：/root/web/nodemp（已被占用）
- 前端端口：8080（已被 nginx 占用）
- Directus 端口：8055

**请选择一套部署方案**（以下来自 `bash scripts/pre-deploy-check.sh --json` 的 `available_deploy_options`）
1. 前端 8081 · Directus 8056 · 目录 /root/web/nodemp-8081
   CRM: http://10.192.3.74:8081
2. 前端 8082 · Directus 8057 · 目录 /root/web/nodemp-8082
   CRM: http://10.192.3.74:8082
3. 前端 8090 · Directus 9055 · 目录 /root/web/nodemp-8090
   CRM: http://10.192.3.74:8090
...（根据实际检测结果列出）

请回复方案编号（例如：选 1）。
```

等用户回复后，**执行配置同步脚本**（不要手改遗漏）：

```bash
# 方式 A：按编号（推荐）
bash scripts/apply-deploy-config.sh --option 1

# 方式 B：显式传参
bash scripts/apply-deploy-config.sh /root/web/nodemp-8081 8081 8056
```

脚本会自动更新：

| 文件 | 更新项 |
|------|--------|
| `deploy/deploy.env` | `DEPLOY_PATH`、`FRONTEND_PORT`、`DIRECTUS_PORT`、`PUBLIC_URL` |
| 根目录 `.env` | `FRONTEND_PORT`、`DIRECTUS_PORT`、`PUBLIC_URL`（线上 Docker 段） |
| `deploy/nginx/default.conf` | 顶部部署注释（记录当前端口/目录；容器内仍 `listen 80` → `directus:8055`，宿主机映射由 `FRONTEND_PORT` 控制） |

然后：

```bash
bash scripts/pre-deploy-check.sh --json | jq '.available_deploy_options'   # deploy.sh 失败时可单独查看方案
npm run deploy:full                # 再继续部署
```

### 冲突判定规则

| 检查项 | 阻塞条件 | Agent 行为 |
|--------|----------|------------|
| `DEPLOY_PATH` | 目录非空且缺少 `docker-compose.yml` + `.env` | 列出 `available_deploy_options` 捆绑方案，等用户选编号 |
| `FRONTEND_PORT` | 首次部署时被其他进程监听 | 同上（整组方案，勿拆开选） |
| `DIRECTUS_PORT` | 首次部署时占用 | 同上（整组方案，勿拆开选） |

**重要：** 可用方案必须来自 `bash scripts/pre-deploy-check.sh --json` 的 `available_deploy_options`；用户确认后执行 `bash scripts/apply-deploy-config.sh` 同步 env 与 nginx 注释。

---

## rsync 安全规则

全量同步**排除**（不会覆盖生产数据）：

- `database/*.db`、`database/backups/`
- `uploads/*`（已有文件）
- `deploy/deploy.env`、`deploy/deploy.log`、`.env`（默认）

**禁止**在未确认的情况下设置 `DEPLOY_SYNC_ENV=1` 覆盖远程 `.env`。

---

## 部署命令速查

```bash
# 预检
bash scripts/pre-deploy-check.sh
bash scripts/pre-deploy-check.sh --json | jq '.available_deploy_options'

# 用户选定方案后同步配置
bash scripts/apply-deploy-config.sh --option 1
bash scripts/apply-deploy-config.sh /root/web/nodemp-8081 8081 8056

# 首次
npm run deploy:full && bash scripts/deploy.sh init

# 日常
npm run deploy
npm run deploy:migrate
bash scripts/deploy.sh backup
```

---

## Agent 执行清单

部署任务按此顺序执行，并在每步向用户汇报结果：

```
- [ ] 读取 deploy/deploy.env
- [ ] 检查 deploy/deploy.log 是否已有当前目标记录
- [ ] 运行 `npm run deploy:check` 或直接 `npm run deploy:first`（deploy.sh 会自动预检）
- [ ] 根据 deploy_type 选择首次 / 日常流程
- [ ] 首次：确认远程 .env 已配置
- [ ] 执行对应 deploy 命令
- [ ] 验证 HTTP 与 docker compose ps
- [ ] 确认 deploy/deploy.log 已追加记录
- [ ] 输出 CRM URL 与 Directus URL
```

遇阻塞或警告时：
1. 运行 `bash scripts/pre-deploy-check.sh --json`，读取 `available_deploy_options`
2. **停止部署**，用**捆绑编号列表**问询用户（前端 + Directus + 目录 + CRM URL 为一组）
3. **等用户明确回复后**执行 `bash scripts/apply-deploy-config.sh --option <编号>`（或显式三参数），重跑预检，通过后才继续

---

## 参考

- 详细说明：[deploy/README.md](../../../deploy/README.md)
- 部署脚本：[scripts/deploy.sh](../../../scripts/deploy.sh)
- 预检脚本：[scripts/pre-deploy-check.sh](../../../scripts/pre-deploy-check.sh)
- 配置同步：[scripts/apply-deploy-config.sh](../../../scripts/apply-deploy-config.sh)
