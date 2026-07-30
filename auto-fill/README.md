# TapTap 自动填表脚本（不自动提交）

在你**本人已登录**的 TapTap 开发者后台，把 `taptap-submit-kit.md` 里的预填内容自动填进「创建/编辑游戏」表单。
当前 `CONFIG.createUrl` 指向你提供的**编辑应用基础信息**页面；如需用于创建新游戏，请改回创建页 URL。
**脚本绝不点「下一步」/「提交审核」**，填完会停下来等你人工核对、手动继续。`

## 为什么不能全自动
提交涉及你的开发者账号登录、实名认证、以及最终「提交」动作的授权——
这些只能由账号持有者本人完成。脚本的边界是：替你省去复制粘贴的重复劳动，但提交这一下必须你亲自点。

## 安装（首次）
```bash
npm install playwright
npx playwright install chromium
```

## 运行
```bash
# 正常填充（填完停下，不提交）
node taptap-auto-fill.js

# 仅扫描表单字段并打印，用于校对选择器/字段名（强烈建议先跑一次）
node taptap-auto-fill.js --dry-run
```

## 浏览器 & 闪退说明（macOS）
- **默认已用你系统里的 Google Chrome 启动**（更稳），无需任何开关，直接 `node taptap-auto-fill.js` 即可。
- 若本机没装 Google Chrome，脚本会**自动回落**到 Playwright 自带 Chromium。
- 如需强制用自带 Chromium：`USE_CHROME=0 node taptap-auto-fill.js`。
- 有头（默认）模式已**不带** `--no-sandbox` / `--disable-gpu` 等 Linux 专用参数——它们是 macOS Chromium 闪退的常见元凶，现只在 `HEADLESS=1` 时启用。
- 终端会打印页面 JS 错误 / 渲染进程 crash / 上下文关闭日志，闪退时能看到具体原因，发我即可定位。

## 复用登录态（可选，免重新登录）
把本机已登录 Chrome 的用户数据目录传给脚本，可跳过登录步骤：
```bash
# macOS 示例
TAP_USER_DATA_DIR="$HOME/Library/Application Support/Google/Chrome" node taptap-auto-fill.js
```

## 使用流程
1. 先跑一次 `--dry-run`，看打印出来的字段列表，核对 `taptap-auto-fill.js` 里 `CONFIG` 的文案与后台字段是否对得上。
2. 如果不一致，直接改 `CONFIG`（或按 dry-run 输出微调脚本里的选择器关键词）。
3. 正式运行 `node taptap-auto-fill.js`：
   - 若未登录，脚本会打开浏览器等你登录（不会代输密码），登录完成后自动继续；
   - 自动填完基础信息页能识别到的文本字段、上传图标/展示图；
   - 若弹出「隐私协议」签署弹窗，脚本会提示你先在浏览器里点击「同意并签署」；
   - 脚本停下，由你核对剩余字段，点击「下一步」继续后续流程。

## 已知局限
- 当前 `CONFIG.createUrl` 指向「基础信息」编辑页，脚本只能填充该页上的字段。
- 英文名、标签、应用分类等若位于「游戏资料」等其它 Tab，脚本会提示未找到，请切换 Tab 手动补全。
- TapTap 后台 DOM 可能变动，文本匹配是「尽力而为」的启发式（按 label / placeholder / 表单行定位）；
  匹配不到的字段会在结尾列出，需你手动补全。
- 截图（3~5 张）默认不上传，请在 `CONFIG.screenshots` 里填本地路径，或手动在后台传。
- 不同账号/不同后台版本路径可能不同：`CONFIG.createUrl` 可按需修改。
