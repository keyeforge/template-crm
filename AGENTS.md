# AGENTS.md

供 AI/Agent 与后续开发参考的项目约定、技术栈与目录结构说明。

---

## 项目概述

**nodemp** 是一套基于 **Directus 11** 的 CRM 管理后台，前端为独立的 React SPA，通过 Directus REST API 读写数据。业务涵盖产品、客户、联系人、商机、报价，以及部门/角色/策略/账号等权限管理。

```
┌─────────────────┐     /api 代理      ┌──────────────────┐
│  React 前端      │ ─────────────────► │  Directus 11     │
│  localhost:5173 │   @directus/sdk    │  localhost:8055  │
└─────────────────┘                    └────────┬─────────┘
                                                │
                                       ┌────────▼─────────┐
                                       │  SQLite data.db  │
                                       │  + Hook 扩展      │
                                       └──────────────────┘
```

---

## 技术栈

### 后端 / 数据层

| 组件 | 版本/说明 |
|------|-----------|
| **Directus** | 11.17.0（本地 npm 包；线上 Docker 镜像 `directus/directus:11.17.0`） |
| **数据库** | SQLite3，文件 `database/data.db` |
| **扩展** | Directus Hook：`extensions/data-scope-filter`（API 层数据范围过滤） |
| **数据模型初始化** | `schema/snapshot.yaml`（schema apply）+ `extensions/migrations/`（数据补丁） |

### 前端

| 组件 | 版本/说明 |
|------|-----------|
| **React** | 19.x |
| **TypeScript** | 6.x |
| **Vite** | 8.x（开发端口 5173，路径别名 `@/` → `src/`） |
| **Ant Design** | 6.x |
| **Ant Design Pro Components** | 3.x（`ProLayout`、`ProTable`、`ModalForm` 等） |
| **React Router** | 7.x |
| **Zustand** | 5.x（认证与权限状态，含 persist） |
| **@directus/sdk** | 18.x（REST + JSON 认证，自动刷新 token） |
| **dayjs** | 日期处理，中文 locale |

### 开发与部署

| 工具 | 说明 |
|------|------|
| **Docker Compose** | 仅线上部署（Directus + nginx） |
| **ESLint** | 前端代码检查（`npm run lint`） |
| **npm** | 本地 Directus（根 `package.json`）+ 前端（`frontend/package.json`） |

---

## 目录结构

```
nodemp/
├── .env.example              # 根目录环境变量模板（SECRET、管理员账号）
├── .env                        # 根目录实际配置（勿提交）
├── docker-compose.yml          # Directus 容器定义
├── AGENTS.md                   # 本文档
│
├── schema/
│   └── snapshot.yaml           # 业务 Schema SSOT（Directus schema snapshot）
│
├── database/
│   ├── data.db                 # SQLite 数据库（Directus + 业务表）
│   └── backups/                # 数据库备份（勿提交）
│
├── uploads/                    # Directus 文件上传目录
│
├── scripts/                    # CLI wrapper 与部署脚本
│   ├── directus-cli.sh         # 统一本地/Docker Directus CLI
│   ├── init-db.sh              # 首次建库：bootstrap → schema apply → migrate
│   ├── migrate-db.sh           # stop → backup → apply → migrate → up
│   ├── generate-snapshot.sh    # 导出 schema/snapshot.yaml
│   └── backup-db.sh / ensure-closure-tables.sh
│
├── extensions/
│   ├── data-scope-filter/      # Directus Hook：按策略强制数据范围
│   │   ├── index.js
│   │   └── package.json
│   └── migrations/             # custom migration（数据补丁；闭包表物理 DDL）
│
└── frontend/                   # React 管理后台
    ├── .env.example            # VITE_DIRECTUS_URL、VITE_API_BASE
    ├── .env / .env.development / .env.production
    ├── package.json
    ├── vite.config.ts          # 开发代理 /api → Directus
    ├── tsconfig.app.json       # paths: @/* → src/*
    │
    └── src/
        ├── main.tsx            # 入口：StrictMode + AppProviders + App
        ├── App.tsx             # 路由定义
        ├── index.css
        │
        ├── assets/             # 静态资源
        ├── components/         # 通用组件
        │   ├── AuthGuard.tsx       # 登录态 + app_access 校验
        │   ├── PermissionGuard.tsx # 路由级集合权限 / AdminRoute
        │   └── CanAccess.tsx       # 按钮级权限（useCanAccess hook）
        │
        ├── constants/          # 枚举、菜单、表格配置
        │   ├── menuRoutes.tsx      # 侧边栏菜单与 access 规则
        │   ├── dataScope.ts        # 数据范围选项与受控集合
        │   ├── table.ts            # ProTable 通用 search 配置
        │   ├── customer.ts / contact.ts / opportunity.ts / quote.ts
        │
        ├── layouts/
        │   └── AdminLayout.tsx     # ProLayout 壳层、菜单过滤、退出登录
        │
        ├── pages/              # 页面（按业务模块分目录）
        │   ├── Login/
        │   ├── Dashboard/
        │   ├── Welcome/
        │   ├── Products/
        │   ├── Customers/          # index + Detail
        │   ├── Contacts/
        │   ├── Opportunities/
        │   ├── Quotes/             # index + Detail
        │   ├── Departments/
        │   ├── Accounts/
        │   ├── Roles/
        │   └── Policies/           # index + Permissions（权限矩阵）
        │
        ├── providers/
        │   └── AppProviders.tsx    # Ant Design 中文 + 主题
        │
        ├── services/           # Directus API 封装（每个集合一个文件）
        │   ├── directus.ts         # SDK 客户端单例
        │   ├── auth-storage.ts     # localStorage token 存储
        │   ├── customers.ts / contacts.ts / opportunities.ts / quotes.ts
        │   ├── products.ts / customer-follow-ups.ts
        │   ├── users.ts / departments.ts / roles.ts / policies.ts
        │   ├── permissions.ts / collections.ts / user-options.ts
        │
        ├── stores/
        │   └── auth.ts             # 登录、权限、canAccess、isAdmin
        │
        ├── theme/
        │   ├── antdTheme.ts
        │   └── proTheme.ts
        │
        ├── types/              # TypeScript 类型
        │   ├── directus.ts         # DirectusSchema 汇总
        │   ├── rbac.ts             # 权限、策略、数据范围类型
        │   ├── customer.ts / contact.ts / opportunity.ts / quote.ts
        │   ├── product.ts / user.ts / department.ts
        │
        └── utils/
            ├── directus-error.ts   # API 错误信息提取
            └── owner.ts            # owner_id / owner_name 辅助
```

---

## 业务数据模型

业务 Schema 由 `schema/snapshot.yaml` 统一管理，通过 `schema apply` 同步到各环境。集合定义见 snapshot；前端类型见 `frontend/src/types/directus.ts` 中的 `DirectusSchema`。

| 集合 | 说明 |
|------|------|
| `customers` | 客户 |
| `customer_follow_ups` | 客户跟进记录 |
| `contacts` | 联系人（关联 customer） |
| `opportunities` | 商机（关联 customer） |
| `quotes` / `quote_items` | 报价及明细 |
| `products` | 产品目录 |
| `departments` | 部门树 |
| `policy_data_scopes` | 策略 → 集合 → 数据范围 |

**组织与负责人字段**（snapshot 中定义）：

- `directus_users.department_id` → 部门
- `directus_users.manager_id` → 上级（汇报线）
- `customers` / `opportunities` / `quotes` 的 `owner_id` → 负责人

**闭包表**（复合主键，不在 snapshot 中；由 migration + `ensure-closure-tables.sh` 维护物理表，Hook 运行时 rebuild 数据）：

- `department_closure`：部门祖先-后代
- `user_reporting_closure`：上下级汇报关系

---

## 权限与数据范围

### 两层权限模型

1. **Directus 策略权限**（collection × action：create/read/update/delete/share）  
   - 前端：`useAuthStore.canAccess(collection, action)`  
   - 路由：`PermissionGuard`、`AdminRoute`  
   - 按钮：`CanAccess` / `useCanAccess`  
   - 菜单：`constants/menuRoutes.tsx` 的 `access` 字段

2. **数据范围**（self / subordinates / department / all）  
   - 配置：`policy_data_scopes` 表，在策略权限矩阵页维护  
   - 强制执行：`extensions/data-scope-filter` Hook（API 层 filter/create/update/delete）  
   - 受控集合：`customers`、`opportunities`、`quotes`、`contacts`、`customer_follow_ups`、`quote_items`

### 管理员判定

`policyGlobals.admin_access === true` 时绕过数据范围、拥有全部菜单与操作权限。

---

## 前端开发约定

### API 调用

- 统一通过 `frontend/src/services/directus.ts` 创建的 SDK 客户端
- 开发环境 `VITE_API_BASE=/api`，由 Vite 代理到 `VITE_DIRECTUS_URL`（默认 `http://localhost:8055`）
- 每个业务集合在 `services/` 下独立文件，使用 `readItems` / `createItem` / `updateItem` / `deleteItem` 等 SDK 方法

### 页面模式

典型 CRUD 页（如 `pages/Customers/index.tsx`）：

- `PageContainer` + `ProTable` 列表
- `ModalForm` 新建/编辑
- `CanAccess` 包裹操作按钮（create/update/delete）
- 常量枚举放在 `constants/<module>.ts`
- 类型放在 `types/<module>.ts`

### 新增业务模块 checklist

1. 在 Data Studio 改模型，运行 `npm run schema:snapshot` 更新 `schema/snapshot.yaml` 并提交
2. 若需种子/回填数据，新增 `extensions/migrations/NNN-xxx.js`（只做数据补丁，不做 schema DDL）
3. 添加 `types/<module>.ts`，更新 `types/directus.ts` 的 `DirectusSchema`
4. 添加 `services/<module>.ts`
5. 添加 `constants/<module>.ts`（如有枚举）
6. 添加 `pages/<Module>/index.tsx`（及 Detail 如需要）
7. 在 `App.tsx` 注册路由 + `PermissionGuard`
8. 在 `constants/menuRoutes.tsx` 添加菜单项
9. 若需数据范围，在 Hook 的 `SCOPED_COLLECTIONS` 中注册（`extensions/data-scope-filter/index.js`）
10. 本地 `npm run db:migrate` 验证；发版 `npm run deploy:migrate`

### 新增/修改字段 checklist

**常见疏漏**：只在 Directus / `schema/snapshot.yaml` 加了字段，前端未同步，导致列表不展示、表单无法录入、类型报错或提交丢字段。**字段变更必须前后端一起完成**，后端 migrate 与前端改动应在同一 PR / 同一任务内交付。

#### 后端（Schema）

1. 在 Data Studio 改字段，或编辑 `schema/snapshot.yaml`
2. 本地 `npm run db:migrate`；线上 `npm run deploy:migrate`
3. 若需回填历史数据，新增 `extensions/migrations/NNN-xxx.js`（仅数据补丁）
4. 若字段影响数据范围（如新的 `owner_id` 类负责人字段），检查 `extensions/data-scope-filter/index.js` 的 `SCOPED_COLLECTIONS` / `OWNER_COLLECTIONS`

#### 前端（按层逐项核对）

| 层级 | 文件 | 何时需要改 |
|------|------|------------|
| 类型 | `types/<module>.ts` | **必改**：`Customer` 等实体接口 + `XxxInput`；枚举字段同步改 union 类型 |
| Schema 汇总 | `types/directus.ts` | 新集合或改 `DirectusSchema` 映射时 |
| 枚举文案 | `constants/<module>.ts` | select / 状态类字段：`*Map`、`*Options` |
| API | `services/<module>.ts` | 列表筛选项：`XxxListParams` + `buildXxxFilter`；关联展示：确认 `readItem` / `readItems` 能拿到字段（必要时加 `fields`） |
| 列表页 | `pages/<Module>/index.tsx` | `ProTable` 列、`valueEnum` / 搜索项、`ModalForm` 表单项、`handleSubmit` payload 转换（日期 ISO、关联 id 等）、编辑 `initialValues` |
| 详情页 | `pages/<Module>/Detail.tsx` | `ProDescriptions` 列、内嵌编辑表单（如有） |
| 负责人 | `utils/owner.ts` | 新增 `owner_id` 或负责人展示逻辑时 |

#### 字段类型 → 前端组件对照

| Directus 字段类型 | 类型定义 | 列表展示 | 表单组件 | 其他 |
|-------------------|----------|----------|----------|------|
| 字符串 / 文本 | `string` / `string \| null` | `ProColumns.dataIndex` | `ProFormText` / `ProFormTextArea` | 必填加 `rules` |
| 整数 / 浮点 | `number` | 直接展示或格式化 | `ProFormDigit` | |
| 布尔 | `boolean` | `Tag` 或「是/否」 | `ProFormSwitch` | |
| 日期 / 时间 | `string`（ISO） | `dayjs(...).format(...)` | `ProFormDatePicker` / `ProFormDateTimePicker` | 提交前 `.toISOString()`；编辑回填 `dayjs(...)` |
| 单选枚举 | union 类型 | `Tag` + `*Map` | `ProFormSelect` + `*Options` | 同步改 `constants/<module>.ts` |
| 多选枚举 | `T[]` | 多个 `Tag` | `ProFormSelect mode="multiple"` | |
| M2O 关联 | `number` 或 `string`（id） | 展示关联对象名称字段 | `ProFormSelect` + options 接口 | 筛选用 `_eq`；必要时 `fields: ['*', 'relation.*']` |
| 负责人 `owner_id` | `string \| null` | `owner_name` | 管理员可见 `ProFormSelect` | 提交走 `withOwnerFields(...)` |

#### 自测清单（字段改完必做）

- [ ] TypeScript：`cd frontend && npm run lint` 无类型错误
- [ ] 列表：新列可见；若可搜索，筛选项生效
- [ ] 新建：提交后 API 返回含新字段
- [ ] 编辑：回填正确，保存后列表/详情一致
- [ ] 详情页（若有）：展示新字段
- [ ] 枚举类：文案与 Directus choices 一致

> **Agent**：用户说「加字段」「改字段」时，默认包含上述前端改动；不要只改 `schema/snapshot.yaml` 或 migration 就结束。若用户明确「仅后端 / 暂不做 UI」，再跳过前端项并说明原因。

### 路径别名

```typescript
import { directus } from '@/services/directus'
import type { Customer } from '@/types/customer'
```

---

## 环境变量

### 根目录 `.env`

| 变量 | 说明 |
|------|------|
| `SECRET` | Directus 密钥 |
| `ADMIN_EMAIL` | 管理员邮箱 |
| `ADMIN_PASSWORD` | 管理员密码 |
| `DB_CLIENT` / `DB_FILENAME` | 本地 npm：SQLite 路径 |
| `PORT` | 本地 Directus 端口，默认 `8055` |
| `EXTENSIONS_PATH` | 扩展目录 `./extensions` |
| `MIGRATIONS_PATH` | custom migration 目录 `./extensions/migrations` |
| `PUBLIC_URL` | 本地 `http://localhost:8055`；线上为 CRM 对外地址 |
| `FRONTEND_PORT` / `DIRECTUS_PORT` | 线上 Docker 端口映射 |

### 部署配置 `deploy/deploy.env`

| 变量 | 说明 |
|------|------|
| `DEPLOY_HOST` | SSH 目标，如 `10.192.3.74` |
| `DEPLOY_USER` | SSH 用户，默认 `root` |
| `DEPLOY_PATH` | 远程目录，如 `/root/web/nodemp` |
| `FRONTEND_PORT` | CRM 对外端口，默认 `8080` |
| `PUBLIC_URL` | 与端口对应的完整 URL |

### 前端 `frontend/.env*`

| 变量 | 说明 |
|------|------|
| `VITE_DIRECTUS_URL` | Directus 地址（Vite 代理 target） |
| `VITE_API_BASE` | SDK 请求前缀，开发默认 `/api` |

---

## 启动方式

### 本地开发（npm 包， 别用 docker方式）

```bash
npm install                      # 根目录：directus npm 包
cd frontend && npm run setup     # 前端：React/Vite/Ant Design 等
bash scripts/init-db.sh --local  # 首次
npm run directus                 # 终端 1：:8055
npm run dev:frontend             # 终端 2：:5173
```

### 线上部署（Docker + SSH）

配置 `deploy/deploy.env` 后：

```bash
npm run deploy:full               # 首次全量
bash scripts/deploy.sh init       # 首次初始化 DB
npm run deploy                    # 日常发版（仅前端）
npm run deploy:migrate            # Schema 变更发版
```

详见 [deploy/README.md](./deploy/README.md)。

### 数据库与 Schema 管理

| 场景 | 命令 |
|------|------|
| 本地首次建库 | `npm run db:init` |
| 本地 Schema 升级 | `npm run db:migrate` |
| 导出最新 snapshot | `npm run schema:snapshot` |
| 手动备份 | `npm run db:backup` |

**已有库切换到 snapshot 管理**（不丢业务数据）：先 `npm run db:backup`，再 `npm run schema:snapshot` 导出与现库一致的 snapshot，审查 `schema apply --dry-run` 无破坏性 diff 后 `npm run db:migrate`。

**注意**：`init-db.sh` 在 `data.db` 已存在时**不会**重跑 bootstrap，仅执行 schema apply + migrate。已有库补 schema 请显式走 `db:migrate`，不能依赖 `init-db.sh`。

---

## 路由一览

| 路径 | 页面 | 权限 |
|------|------|------|
| `/login` | 登录 | 公开 |
| `/dashboard` | 仪表盘 | 已登录 |
| `/products` | 产品管理 | products:read |
| `/customers` | 客户列表 | customers:read |
| `/customers/:id` | 客户详情 | customers:read |
| `/contacts` | 联系人 | contacts:read |
| `/opportunities` | 商机 | opportunities:read |
| `/quotes` | 报价列表 | quotes:read |
| `/quotes/:id` | 报价详情 | quotes:read |
| `/departments` | 部门管理 | admin |
| `/accounts` | 账号管理 | admin |
| `/roles` | 角色管理 | admin |
| `/policies` | 策略管理 | admin |
| `/policies/:policyId/permissions` | 权限矩阵 | admin |
| `/welcome` | 欢迎页 | 已登录 |

---

## 默认登录

账号与 Directus 管理员一致，见根目录 `.env` 中的 `ADMIN_EMAIL` / `ADMIN_PASSWORD`（示例：`admin@qq.com` / `d1r3ctu5`）。

---

## Agent 注意事项

- **不要提交** `.env`、`database/data.db`、`database/backups/` 等含敏感信息或本地状态的文件
- **字段变更必须前后端同步**：见上文「新增/修改字段 checklist」；仅改 snapshot / migration 不算完成
- Schema 变更：更新 `schema/snapshot.yaml` 后执行 `npm run db:migrate`（本地）或 `npm run deploy:migrate`（线上）
- custom migration **只做数据补丁**，不做 snapshot 已定义的 schema DDL；永远先 `schema apply` 再 `migrate:latest`
- 数据范围逻辑在 **后端 Hook** 强制执行，仅改前端无法绕过
- rsync 部署**不同步** `database/*.db` 与 `uploads/*`，避免覆盖生产数据
- 前端构建：`cd frontend && npm run build`，产物在 `frontend/dist/`
- Directus 扩展路径为 `extensions/`，挂载到容器 `/directus/extensions`
