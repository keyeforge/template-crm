# Frontend - CRM 管理后台

基于 React 19 + TypeScript + Vite 8 + Ant Design 6 的 SPA 前端。

## 安装依赖

```bash
npm run setup
# 或手动：NODE_ENV=development npm install
```

## 开发

```bash
npm run dev         # 启动 Vite 开发服务器（:5173）
```

确保根目录 Directus 已在 `:8055` 运行，Vite 会将 `/api` 代理到 Directus。

## 构建

```bash
npm run build       # 生产构建，产物在 dist/
```

## 代码检查

```bash
npm run lint        # ESLint
```
