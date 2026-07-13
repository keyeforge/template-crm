1. clone(https://github.com/keyeforge/template-crm)  代码到指定目录 需要删除 git remote
2. 确保电脑有开发环境 git + Node 工具链（版本见 package.json 的 volta 字段）：
   - macOS: bash scripts/ensure-dev-env.sh（brew 或 install script 装 Volta，再 volta install）
   - Linux/WSL: bash scripts/ensure-dev-env.sh
   - Windows PowerShell: powershell -ExecutionPolicy Bypass -File scripts/ensure-dev-env.ps1
   - Windows Git Bash: bash scripts/ensure-dev-env.sh（自动转调 .ps1）
