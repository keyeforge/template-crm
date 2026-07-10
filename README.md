# nodemp

基于 **Directus 11** 的 CRM 管理后台：后端为 Directus + SQLite，前端为独立的 React SPA，通过 REST API 读写数据。业务涵盖产品、客户、联系人、商机、报价，以及部门 / 角色 / 策略 / 账号等权限管理。

```
┌─────────────────┐   /api 代理   ┌──────────────────┐
│  React 前端      │ ────────────► │  Directus 11     │
│  localhost:5173 │  @directus/sdk │  localhost:8055  │
└─────────────────┘               └────────┬─────────┘
                                           │
                                  ┌────────▼─────────┐
                                  │ SQLite data.db   │
                                  │ + Hook 扩展      │
                                  └──────────────────┘
```

## 技术栈

| 层级 | 组件 |
|------|------|
| 后端 | Directus 11.17.0、SQLite3 |
| 前端 | React 19、TypeScript、Vite 8、Ant Design 6、Pro Components |
| 权限 | Directus 策略 + `policy_data_scopes` 数据范围（Hook 强制执行） |
| 部署 | 本地 npm 包运行 Directus；线上 Docker Compose（Directus + nginx） |

更详细的目录约定与开发规范见 [AGENTS.md](./AGENTS.md)。

## 环境要求

- [Node.js](https://nodejs.org/) 18+ 与 npm（本地 Directus + 前端开发）
- [Docker](https://docs.docker.com/get-docker/) 与 Docker Compose（**仅线上部署**）
- `sqlite3` 命令行（可选，仅 `ensure-closure-tables.sh` 需要；日常开发无需手动执行 SQL）

## 快速开始

### 1. 克隆并配置环境变量

```bash
git clone <repository-url>
cd nodemp

cp .env.example .env
# 编辑 .env，设置 SECRET、ADMIN_EMAIL、ADMIN_PASSWORD

cp frontend/.env.example frontend/.env
# 开发环境默认即可：VITE_DIRECTUS_URL=http://localhost:8055，VITE_API_BASE=/api
```

| 变量 | 位置 | 说明 |
|------|------|------|
| `SECRET` | 根目录 `.env` | Directus 密钥，建议使用随机 64 位 hex |
| `ADMIN_EMAIL` | 根目录 `.env` | 管理员邮箱 |
| `ADMIN_PASSWORD` | 根目录 `.env` | 管理员密码 |
| `VITE_DIRECTUS_URL` | `frontend/.env` | Directus 地址（Vite 代理 target） |
| `VITE_API_BASE` | `frontend/.env` | SDK 请求前缀，开发默认 `/api` |

### 2. 安装依赖并初始化 Directus

```bash
npm install                      # 根目录：安装 directus npm 包
cd frontend && npm run setup     # 前端：安装 React/Vite/Ant Design 等依赖
npm run db:init                  # 首次：bootstrap + schema apply + migrate
```

流程：`directus bootstrap`（系统表）→ `schema apply`（业务 Schema，来源 `schema/snapshot.yaml`）→ `database migrate:latest`（custom migration）。

- Directus 管理界面：<http://localhost:8055>
- 使用 `.env` 中的 `ADMIN_EMAIL` / `ADMIN_PASSWORD` 登录

### 3. 启动服务

在项目根目录开两个终端：

```bash
# 终端 1：Directus
npm run directus

# 终端 2：前端
npm run dev:frontend
```

- 管理后台：<http://localhost:5173>
- 开发环境通过 Vite 将 `/api` 代理到 Directus（见 `frontend/vite.config.ts`）

默认登录账号与根目录 `.env` 中配置一致（示例：`admin@qq.com` / 你设置的密码）。

### Schema 变更（开发工作流）

1. 在 Data Studio 修改模型
2. `npm run schema:snapshot` 更新 `schema/snapshot.yaml` 并提交 Git
3. 本地验证：`npm run db:migrate`
4. 线上发版：`npm run deploy:migrate`

**已有本地库切换**：先 `npm run db:backup`，确保 snapshot 与现库一致，审查 dry-run 后再 `npm run db:migrate`。`init-db.sh` 在 `data.db` 已存在时不会补 schema，请显式走 `db:migrate`。

## 常用命令

```bash
# 本地 Directus（npm 包）
npm run directus              # 启动
npm run db:init               # 首次建库
npm run db:migrate            # Schema 升级
npm run db:backup             # 备份 data.db
npm run schema:snapshot       # 导出 snapshot.yaml

# 前端
npm run dev:frontend          # 开发（Vite :5173）
cd frontend && npm run build  # 构建，产物在 frontend/dist/
cd frontend && npm run lint   # ESLint 检查

# 线上（服务器 Docker）
docker compose up -d
docker compose restart directus
docker compose logs -f directus
npm run deploy:migrate        # Schema 变更发版
```

## 线上部署

线上使用 **Docker Compose**（Directus + nginx），通过 **SSH + rsync** 从本机发布。详见 **[deploy/README.md](./deploy/README.md)**。

### 首次部署（必须按顺序执行）

> **首次部署必须执行数据库初始化**，否则业务集合将返回 403 Forbidden。
>
> `docker compose up -d` 仅创建空的系统库；业务 Schema 通过 `schema apply` 写入。

```bash
# 1. 配置部署参数
cp deploy/deploy.env.example deploy/deploy.env
# 编辑 DEPLOY_HOST、DEPLOY_PATH=/root/web/nodemp、FRONTEND_PORT=8080 等

# 2. 同步代码并启动容器
npm run deploy:full

# 3. 【强制】初始化数据库（仅需一次）
bash scripts/deploy.sh init
# 远程执行 init-db.sh：bootstrap → schema apply → migrate
```

### 日常更新

```bash
npm run deploy         # 构建前端 + 同步 dist + 重启 nginx
npm run deploy:migrate # Schema 变更：同步 schema + 远程 migrate（含自动备份）
```

默认访问：`http://10.192.3.74:8080`（端口与路径均在 `deploy/deploy.env` 可配置）。

### 部署注意事项

**1. 端口占用检查**

部署前必须检查服务器目标端口是否被占用：

```bash
# 检查 8080 端口（前端）
ssh root@10.192.3.74 "netstat -tlnp | grep 8080"

# 检查 8055 端口（Directus）
ssh root@10.192.3.74 "netstat -tlnp | grep 8055"
```

如果端口被占用，有两种处理方式：

```bash
# 方式 1：停止占用端口的服务
ssh root@10.192.3.74 "docker stop <容器名>"
# 或
ssh root@10.192.3.74 "kill -9 <PID>"

# 方式 2：更换端口
# 编辑 deploy/deploy.env，修改 FRONTEND_PORT 为其他可用端口（如 8081）
```

**2. npm install 环境变量**

安装依赖时必须设置 `NODE_ENV=development`，否则 devDependencies（TypeScript、Vite 等）不会安装：

```bash
# 根目录
NODE_ENV=development npm install

# 前端（也可用封装好的脚本）
cd frontend && npm run setup
# 或手动：cd frontend && NODE_ENV=development npm install
```

**3. 管理员账号**

首次部署后，使用 `.env` 中配置的账号登录：

- 邮箱：`admin@qq.com`
- 密码：`ADMIN_PASSWORD` 的值

如需重置管理员密码，删除 `database/data.db` 后重启服务可重新初始化。

## 权限与数据范围

系统采用两层权限模型：

1. **Directus 策略权限**（collection × action：create / read / update / delete / share）—— 控制菜单、路由与按钮是否可见。
2. **数据范围**（self / subordinates / department / all）—— 在策略权限矩阵页配置，由 `extensions/data-scope-filter` Hook 在 API 层强制执行。

受数据范围控制的集合：`customers`、`opportunities`、`quotes`、`contacts`、`customer_follow_ups`、`quote_items`。

管理员（`admin_access === true`）绕过数据范围限制。

## 路由一览

| 路径 | 页面 | 权限 |
|------|------|------|
| `/login` | 登录 | 公开 |
| `/dashboard` | 仪表盘 | 已登录 |
| `/products` | 产品管理 | `products:read` |
| `/customers` | 客户列表 | `customers:read` |
| `/customers/:id` | 客户详情 | `customers:read` |
| `/contacts` | 联系人 | `contacts:read` |
| `/opportunities` | 商机 | `opportunities:read` |
| `/quotes` | 报价列表 | `quotes:read` |
| `/quotes/:id` | 报价详情 | `quotes:read` |
| `/departments` | 部门管理 | admin |
| `/accounts` | 账号管理 | admin |
| `/roles` | 角色管理 | admin |
| `/policies` | 策略管理 | admin |
| `/policies/:policyId/permissions` | 权限矩阵 | admin |

## 项目结构

```
nodemp/
├── package.json                # 本地 Directus npm 包
├── docker-compose.yml          # 线上 Directus + nginx
├── deploy/
│   ├── deploy.env.example      # SSH 部署配置模板
│   └── README.md               # 线上部署说明
├── schema/snapshot.yaml        # 业务 Schema SSOT
├── .env.example                # 后端环境变量模板
├── database/data.db            # SQLite（本地生成，勿提交）
├── uploads/                    # Directus 文件上传
├── scripts/                    # CLI wrapper、init/migrate/deploy
├── extensions/
│   ├── data-scope-filter/      # 数据范围 Hook
│   └── migrations/             # custom migration
└── frontend/                   # React 管理后台
    ├── src/
    │   ├── pages/              # 业务页面
    │   ├── services/           # Directus API 封装
    │   ├── stores/             # 认证与权限状态
    │   └── components/         # AuthGuard、PermissionGuard 等
    └── vite.config.ts          # 开发代理 /api → Directus
```

## 注意事项

- **勿提交** `.env`、`database/data.db`、`database/backups/` 等含敏感信息或本地状态的文件。
- Schema 变更后执行 `npm run db:migrate`（本地）或 `npm run deploy:migrate`（线上）；rsync **不同步** `database/*.db` 与 `uploads/*`。
- 数据范围仅在 Hook 中强制执行，仅改前端无法绕过。

## 许可证

见仓库 LICENSE 文件（如有）。
