# 线上部署说明

架构：浏览器访问 **nginx（前端静态资源）**，`/api` 由 nginx 反向代理到同 compose 网络内的 **Directus**。

```
浏览器 ──► nginx:${FRONTEND_PORT} ──► /          → frontend/dist（SPA）
              └──► /api/*           → directus:8055/*
```

**本地开发**用 npm 包跑 Directus；**线上**用 Docker Compose（Directus + nginx）。推荐通过 **SSH + rsync** 从本机一键发布。

---

## 一、部署配置（可配置）

复制部署配置模板并编辑：

```bash
cp deploy/deploy.env.example deploy/deploy.env
```

| 变量 | 说明 | 示例 |
|------|------|------|
| `DEPLOY_HOST` | 服务器 IP 或域名 | `10.192.3.74` |
| `DEPLOY_USER` | SSH 用户 | `root` |
| `DEPLOY_PATH` | 远程项目目录 | `/root/web/nodemp` |
| `FRONTEND_PORT` | CRM 对外端口（nginx） | `8080` |
| `DIRECTUS_PORT` | Directus 管理端口 | `8055` |
| `PUBLIC_URL` | 用户访问 CRM 的完整 URL | `http://10.192.3.74:8080` |
| `DEPLOY_SYNC_ENV` | 全量部署时是否同步本地 `.env`（默认 `0`） | `0` |
| `RSYNC_SSH` | rsync 使用的 SSH 命令（可指定密钥） | `ssh -i ~/.ssh/id_rsa` |

`deploy/deploy.env` **勿提交 git**（已在 `.gitignore`）。

### 服务器 `.env`

线上 Docker 使用服务器上的 `${DEPLOY_PATH}/.env`，与本地开发 `.env` 分开维护。首次部署在服务器创建：

```bash
ssh root@10.192.3.74
mkdir -p /root/web/nodemp
cd /root/web/nodemp
cp .env.example .env   # 全量同步后执行；或手动创建
```

生产环境关键项：

```env
SECRET=<随机 64 位 hex>
ADMIN_EMAIL=admin@qq.com
ADMIN_PASSWORD=admin123456

PUBLIC_URL=http://10.192.3.74:8080
FRONTEND_PORT=8080
DIRECTUS_PORT=8055
```

`PUBLIC_URL` 与 `FRONTEND_PORT` 必须与 `deploy/deploy.env` 中一致。

---

## 二、服务器前置条件

远程机器需已安装：

- Docker 与 Docker Compose
- 开放 `FRONTEND_PORT`（默认 8080）；`DIRECTUS_PORT` 可选（建议仅内网）

**不再需要** 服务器安装 `sqlite3`（数据库管理已改为 Directus CLI + schema snapshot）。

本机需已配置 SSH 免密或可用密码登录：

```bash
ssh root@10.192.3.74
```

---

## 三、一键部署（推荐）

在项目根目录执行（读取 `deploy/deploy.env`）：

### 首次全量部署

```bash
# 1. 配置 deploy/deploy.env 与服务器 .env
# 2. 首次一步完成（同步 + 建库 + 启动）
npm run deploy:first
```

### 日常发版

```bash
npm run deploy
```

默认 **release** 模式：构建前端 + 全量 rsync（extensions、compose、脚本等）+ `docker compose up -d`；若 `schema/snapshot.yaml` 相对上次发版有变更，自动执行 `migrate`（含备份）。

除 `backup` 外，上述命令执行前会**自动运行** `scripts/pre-deploy-check.sh`（SSH、Docker、端口与目录占用等）。首次部署时端口或目录（被非 nodemp 项目占用）冲突会阻塞发版；日常发版会校验目录存在且为 nodemp 项目。单独预检：`npm run deploy:check`。跳过预检：`bash scripts/deploy.sh --skip-check …`。

仅改前端、追求速度时：

```bash
npm run deploy:frontend
```

强制 Schema 迁移（不依赖 snapshot 比对）：

```bash
npm run deploy:migrate
```

### 其他命令

```bash
bash scripts/deploy.sh first         # 首次：全量同步 + init-db + compose up -d
bash scripts/deploy.sh full          # 全量同步 + compose up（未初始化时自动 init）
bash scripts/deploy.sh init          # first 的别名
bash scripts/deploy.sh migrate       # 全量同步 + 远程 schema migrate（含备份）
bash scripts/deploy.sh backup        # 远程仅备份 database/data.db
bash scripts/deploy.sh up            # 仅远程 docker compose up -d
bash scripts/deploy.sh --no-build frontend   # 跳过构建，直接同步已有 dist
bash scripts/deploy.sh --skip-check first    # 跳过远程预检（不推荐）
npm run deploy:check                         # 仅预检，不部署
```

> rsync 全量同步**排除** `database/*.db`、`database/backups/`、`uploads/*`，不会覆盖生产数据库与上传文件。

---

## 四、手动部署（可选）

### 4.1 本地打包前端

```bash
cd frontend && npm run build
```

确认 `frontend/.env.production` 中 `VITE_API_BASE=/api`。

### 4.2 需要同步的文件

**每次发版（仅前端）**

| 路径 | 说明 |
|------|------|
| `frontend/dist/` | 构建产物（覆盖远程同名目录） |

**首次 / 全量**

| 路径 | 说明 |
|------|------|
| `frontend/dist/` | 前端构建产物 |
| `schema/snapshot.yaml` | 业务 Schema |
| `deploy/nginx/default.conf` | nginx 配置 |
| `docker-compose.yml` | Directus + nginx |
| `.env` | 服务器环境变量（单独维护，勿覆盖生产库） |
| `uploads/` | 上传目录（空目录结构；**不同步已有文件**） |
| `extensions/` | Directus 扩展 + migrations |
| `scripts/` | init/migrate/deploy 脚本 |

**不要同步：** `.git/`、`node_modules/`、`frontend/src/`、`database/*.db`、`database/backups/`、`uploads/*`（已有文件）、`deploy/deploy.env`

### 4.3 手动 rsync 示例

```bash
# 仅前端
rsync -avz --delete frontend/dist/ root@10.192.3.74:/root/web/nodemp/frontend/dist/

# 全量（排除开发目录与生产数据）
rsync -avz \
  --exclude '.git' \
  --exclude 'node_modules' \
  --exclude 'frontend/node_modules' \
  --exclude 'frontend/src' \
  --exclude 'database/data.db' \
  --exclude 'database/*.db' \
  --exclude 'database/backups' \
  --exclude 'uploads/*' \
  --exclude 'deploy/deploy.env' \
  ./ root@10.192.3.74:/root/web/nodemp/
```

### 4.4 远程启动

```bash
ssh root@10.192.3.74 'cd /root/web/nodemp && docker compose up -d'
```

首次初始化数据库：

```bash
ssh root@10.192.3.74 'cd /root/web/nodemp && bash scripts/init-db.sh'
```

- **CRM**：`http://10.192.3.74:8080`（或你配置的 `PUBLIC_URL`）
- **Directus**（可选）：`http://10.192.3.74:8055`

---

## 五、HTTPS（可选）

nginx 容器内监听 80，宿主机映射为 `FRONTEND_PORT`。若需 HTTPS：

- 在服务器前加负载均衡 / CDN 终止 TLS；或
- certbot + 宿主机 nginx 反代到 `FRONTEND_PORT`；或
- 扩展 `deploy/nginx/default.conf` 添加 443 与证书。

无论哪种方式，`PUBLIC_URL` 须使用 `https://` 与对外域名一致。

---

## 六、常见错误

### `SQLITE_CANTOPEN: unable to open database file`

Directus 容器以 **uid 1000** 运行：

```bash
ssh root@10.192.3.74
cd /root/web/nodemp
docker compose down
mkdir -p database uploads
chown -R 1000:1000 database uploads
chmod -R u+rwX,g+rwX database uploads
docker compose up -d directus
docker compose logs -f directus
```

### `no such table: directus_collections`

Directus 系统库未初始化。先执行 `bash scripts/deploy.sh init` 或远程 `bash scripts/init-db.sh`。

### 已有生产库 Schema 升级

```bash
# 1. 备份
bash scripts/deploy.sh backup

# 2. 审查 dry-run（迁移前存档输出）
ssh root@10.192.3.74 'cd /root/web/nodemp && bash scripts/directus-cli.sh schema apply --dry-run /directus/schema/snapshot.yaml'

# 3. 迁移（含自动备份）
bash scripts/deploy.sh migrate
```

若 dry-run 出现 **drop collection / drop field**（闭包表 metadata 删除除外），暂停并人工审查 snapshot。

**回滚：**

```bash
docker compose stop directus
cp database/backups/data-YYYYMMDD-HHMMSS.db database/data.db
docker compose start directus
```

### SSH / rsync 失败

- 确认 `deploy/deploy.env` 中 `DEPLOY_HOST`、`DEPLOY_PATH` 正确
- 测试：`ssh root@10.192.3.74 'echo ok'`
- 需指定密钥时设置 `RSYNC_SSH="ssh -i /path/to/key"`
