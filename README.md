# 合成星核 · Star Core Merge

一款纯前端（HTML5 + Canvas + 原生 JS）的轻量休闲益智游戏，无需任何外部素材或依赖，打开即玩。已按 TapTap 上架要求准备好全套素材与配置。

## 玩法
- 点击一个能量核心，再点**相邻同色**核心即可合并升级（1→2→…→7）。
- 把两个 **7 级**核心合并，会合成顶级星核并**爆发**，清除自身并对四邻降级连锁，得分暴涨。
- 两种模式：
  - **无尽模式**：直到棋盘无可合并对为止。
  - **计时挑战**：60 秒内尽量拿高分，连击越多倍率越高。
- 最高分自动保存在本机（localStorage）。

## 目录结构
```
taptap-game/
├── index.html          # 游戏入口
├── css/style.css       # 样式（深空主题，竖屏手机适配）
├── js/audio.js         # Web Audio 实时合成音效（无音频文件）
├── js/game.js          # 游戏核心逻辑
├── manifest.json       # PWA / H5 清单
├── privacy.html        # 隐私政策页（上架必备）
└── store/              # 图标与展示图（已生成）
    ├── icon-72/96/144/192/512.png
    └── feature-1024x500.png   # 商店展示图
```

## 本地运行（预览 / 截图）
需用 HTTP 服务（不能直接双击打开，localStorage 与部分浏览器策略要求 http 环境）：
```bash
cd taptap-game
python3 -m http.server 8080
# 浏览器打开 http://localhost:8080
```
建议在手机或浏览器移动模拟器中打开，体验触屏操作。

## 上架 TapTap

### 方式 A：作为 H5 游戏上架（最快，无需打包）
1. 将整个 `taptap-game/` 目录部署到一个 **HTTPS** 静态托管（腾讯云静态网站 / CloudBase / Vercel / GitHub Pages 等）。
2. 在 TapTap 开发者后台选择「H5 游戏」类目，填写：
   - 游戏名称：合成星核
   - 一句话简介 + 详细描述
   - 官网/H5 链接：你部署后的 `index.html` 地址
   - 包名（建议）：`com.studio.starcoremerge`
   - 图标：`store/icon-512.png`
   - 展示图：`store/feature-1024x500.png`
   - 截图：在手机浏览器运行游戏，截 3–5 张不同界面（菜单 / 对局 / 爆发瞬间）
   - 隐私政策链接：`privacy.html` 的线上地址
3. 提交审核。

### 方式 B：打包成安卓 APK 上架
- **HBuilderX（推荐，零配置）**：新建「5+App」或「uni-app 空白项目」，把本目录文件放进，配置应用图标为 `store/icon-512.png`、启动图、包名 `com.studio.starcoremerge`，云端或本地打包生成 APK。
- **Cordova / Capacitor**：`npm create @capacitor/app`，将 `www/` 替换为 `taptap-game/` 内容，添加 `android` 平台并 `npx cap sync`，用 Android Studio 打包。
- 打包后同样在 TapTap 后台以「安卓游戏」提交 APK。

## 合规提示（中国大陆上架）
- **软件著作权**：国内应用商店上架通常需提交软著证书。本工程代码均为原创，可凭源码自行申请（或委托代理）。
- **版号**：网络游戏出版需国家新闻出版署版号。个人/独立作品可先以「测试 / 小游戏」通道或 H5 形态发布；正式商业运营前请办理相关资质。
- 本游戏不含内购、广告与社交功能，合规风险较低。

## 自定义
- 改主题色：编辑 `js/game.js` 顶部的 `COLORS` 与 `css/style.css` 的 `--accent` 等变量。
- 改棋盘大小：修改 `js/game.js` 的 `GRID`（如 4 或 6）。
- 改顶级等级：修改 `MAX_LEVEL`。
- 换游戏名：同步修改 `index.html`、`manifest.json`、`store/feature-1024x500.png`。
