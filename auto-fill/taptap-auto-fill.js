#!/usr/bin/env node
'use strict';

/**
 * taptap-auto-fill.js
 * ----------------------------------------------------------------------------
 * 用途：在你【本人已登录】的 TapTap 开发者后台，把预填配置自动填入「创建/编辑游戏」表单。
 *
 * 安全边界（重要）：
 *   - 本脚本【绝不】点击「提交审核」按钮。填完所有字段后会停下来，
 *     由你人工核对内容并手动点提交，确保你本人知情且授权。
 *   - 若检测到未登录，脚本会打开浏览器等待你登录（最长 180 秒），不会替你输入密码。
 *
 * 运行方式：
 *   node taptap-auto-fill.js            # 正常填充（不提交）
 *   node taptap-auto-fill.js --dry-run  # 只扫描并打印表单字段，用于校对/调选择器，不填写
 *
 * 登录态传入（二选一）：
 *   1) cookies.json：把从已登录 Chrome 导出的 developer.taptap.cn Cookie（JSON 数组）
 *      放到本目录下的 cookies.json，脚本会自动注入。（推荐，最稳）
 *   2) TAP_USER_DATA_DIR：指向本机已登录 Chrome 用户数据目录（需保持登录态不被清除）。
 *
 * 可选环境变量：
 *   （默认使用系统 Google Chrome 启动，更稳；若未安装会自动回落到自带 Chromium）
 *   USE_CHROME=0       强制使用 Playwright 自带 Chromium，而非系统 Chrome
 *   HEADLESS=1         无头模式运行（沙箱/服务器可用，无需显示器）
 *   TAP_USER_DATA_DIR  指向你本机已登录 Chrome 的用户数据目录，可复用登录态免重新登录。
 *                      （macOS 常见：~/Library/Application Support/Google/Chrome）
 * ----------------------------------------------------------------------------
 */

const { chromium } = require('playwright');
const path = require('path');
const fs = require('fs');

// ============================ 预填配置 ============================
// 来源：../taptap-submit-kit.md （如需改游戏名/文案，直接改这里）
const CONFIG = {
  // TapTap 开发者中心「编辑应用 - 基础信息」面板（用户提供的真实地址，含 app/版本号）。
  createUrl: 'https://developer.taptap.cn/428430/app/889164/update-app-v2?panel=basic_info&version=V-20260718',

  gameName: '合成星核',
  englishName: 'Star Core Merge',
  oneLiner: '点击相邻同色能量核心合成星核，凑出顶级星核引爆连锁，爽快上分。',
  homeRecommendation: '爽快合成，挑战星核极限！',
  category: '休闲',
  subCategory: '益智',
  tags: ['休闲', '益智', '单机', '合成', '放置'],

  h5Url: 'https://95a85a44f745477cb1950e1fb29010ec.app.codebuddy.work/',
  privacyUrl: 'https://95a85a44f745477cb1950e1fb29010ec.app.codebuddy.work/privacy.html',

  // 本地素材（相对本脚本所在目录）
  iconPath: path.join(__dirname, '..', 'store', 'icon-512.png'),
  featurePath: path.join(__dirname, '..', 'store', 'feature-1024x500.png'),

  description:
    '《合成星核》是一款轻量上头的休闲益智游戏。在 5×5 的能量棋盘上，点击一个核心再点相邻同色核心即可合并升级；把两个 7 级核心合成，会爆出顶级星核并对四周连锁清除，得分暴涨。\n\n' +
    '游戏提供两种模式：\n' +
    '· 无尽模式：直到棋盘再无可合并对，比拼你的最高分；\n' +
    '· 60 秒计时挑战：限时内尽可能拿高分，连击越多得分倍率越高。\n\n' +
    '内置本地排行榜（Top 10），自动记录你的最佳战绩；结算时可一键分享成绩到社交平台。\n\n' +
    '画面采用深空霓虹风格，音效实时合成，无需联网、无广告、无内购，打开即玩，适合碎片时间轻松一把。',

  // 截图：TapTap 通常要 3~5 张。请在这里填本地图片路径（可留空，手动上传）。
  screenshots: [],
};

const DRY_RUN = process.argv.includes('--dry-run');

// ============================ 工具函数 ============================

// 鲁棒填表：对一组候选关键字（标签文字 / 占位符 / 输入框 id / name 都试），命中即填。
// 返回命中的关键字字符串，未命中返回 false。这样不依赖某一个固定中文标签，命中率更高。
async function fillField(page, keywords, value) {
  const kws = [].concat(keywords).map(String);
  const safeCount = async (loc) => { try { return await loc.count(); } catch (_) { return 0; } };

  // 1) 无障碍 label / placeholder（子串匹配）
  for (const kw of kws) {
    let el = page.getByLabel(kw, { exact: false });
    if (await safeCount(el)) { await el.first().fill(value); return kw; }
    el = page.getByPlaceholder(kw, { exact: false });
    if (await safeCount(el)) { await el.first().fill(value); return kw; }
  }

  // 2) 输入框的 id / name 属性包含关键字（大小写不敏感）
  for (const kw of kws) {
    const loc = page
      .locator('input:not([type="file"]), textarea')
      .filter({ has: page.locator(`[id*="${kw}" i], [name*="${kw}" i]`) });
    if (await safeCount(loc)) { await loc.first().fill(value); return kw; }
  }

  // 3) label 文字 + for 属性指向的控件
  for (const kw of kws) {
    const labels = page.locator('label, [class*="label"]', { hasText: kw });
    const n = await labels.count();
    for (let i = 0; i < n; i++) {
      const lab = labels.nth(i);
      const forId = await lab.getAttribute('for');
      if (forId) {
        const ctrl = page.locator('#' + CSS.escape(forId));
        if (await safeCount(ctrl) && (await ctrl.first().isEditable().catch(() => false))) {
          await ctrl.first().fill(value);
          return kw;
        }
      }
    }
  }

  // 4) label 所在表单行内的控件
  for (const kw of kws) {
    const labels = page.locator('label, [class*="label"]', { hasText: kw });
    const n = await labels.count();
    for (let i = 0; i < n; i++) {
      const lab = labels.nth(i);
      const row = lab.locator(
        'xpath=ancestor::*[self::div or self::li or self::tr][contains(@class,"row") or contains(@class,"item") or contains(@class,"form") or contains(@class,"field")][1]'
      );
      const ctrl = row.locator('input:not([type="file"]), textarea').first();
      if (await safeCount(ctrl) && (await ctrl.first().isEditable().catch(() => false))) {
        await ctrl.first().fill(value);
        return kw;
      }
    }
  }
  return false;
}

// 按 label 找到下拉框并选择指定选项
async function selectByLabel(page, keywords, optionText) {
  const kws = [].concat(keywords).map(String);
  const safeCount = async (loc) => { try { return await loc.count(); } catch (_) { return 0; } };

  // 1) label 所在表单行内的 select
  for (const kw of kws) {
    const labels = page.locator('label, [class*="label"]', { hasText: kw });
    const n = await labels.count();
    for (let i = 0; i < n; i++) {
      const lab = labels.nth(i);
      const row = lab.locator(
        'xpath=ancestor::*[self::div or self::li or self::tr][contains(@class,"row") or contains(@class,"item") or contains(@class,"form") or contains(@class,"field")][1]'
      );
      const sel = row.locator('select').first();
      if (await safeCount(sel)) {
        await sel.selectOption({ label: optionText });
        return kw;
      }
    }
  }

  // 2) 通过 select 的 id / name / aria-label 匹配
  for (const kw of kws) {
    const sel = page
      .locator('select')
      .filter({ has: page.locator(`[id*="${kw}" i], [name*="${kw}" i], [aria-label*="${kw}" i]`) });
    if (await safeCount(sel)) {
      await sel.first().selectOption({ label: optionText });
      return kw;
    }
  }
  return false;
}

// 找到 label 附近的文件输入并上传
async function uploadNearestToFile(page, text, filePath) {
  const labels = page.locator('label, [class*="label"]', { hasText: text });
  const n = await labels.count();
  for (let i = 0; i < n; i++) {
    const lab = labels.nth(i);
    const row = lab.locator(
      'xpath=ancestor::*[self::div or self::li or self::tr][contains(@class,"row") or contains(@class,"item") or contains(@class,"form") or contains(@class,"field")][1]'
    );
    const fileInput = row.locator('input[type="file"]').first();
    if (await fileInput.count()) {
      await fileInput.setInputFiles(filePath);
      return true;
    }
  }
  // 退化：页面里任意文件输入（通常创建表单只有一个）
  const anyFile = page.locator('input[type="file"]').first();
  if (await anyFile.count()) {
    await anyFile.setInputFiles(filePath);
    return true;
  }
  return false;
}

async function fillNthTextarea(page, n, value) {
  const tareas = page.locator('textarea');
  if ((await tareas.count()) > n) {
    await tareas.nth(n).fill(value);
    return true;
  }
  return false;
}

const line = (s) => console.log(s);

// ============================ 主流程 ============================

async function main() {
  const userDataDir = process.env.TAP_USER_DATA_DIR || '';
  line(`\n[TapTap 自动填表] 模式：${DRY_RUN ? 'DRY-RUN（仅扫描，不填写）' : '填充（不提交）'}`);

  const HEADLESS = process.env.HEADLESS === '1' || process.env.HEADLESS === 'true';
  // 默认使用系统 Google Chrome（更稳，避免自带 Chromium 在 macOS 闪退）；
  // 如需强制用 Playwright 自带 Chromium，设 USE_CHROME=0。
  const USE_CHROME = !(process.env.USE_CHROME === '0' || process.env.USE_CHROME === 'false');
  line(`浏览器模式：${HEADLESS ? '无头（自动运行）' : '有头（可肉眼核对/登录）'}${USE_CHROME ? ' · 系统 Chrome（默认）' : ' · 自带 Chromium'}`);

  // 启动参数：Linux 沙箱专用 flag（--no-sandbox / --disable-gpu / --single-process 等）
  // 只在无头/沙箱环境使用；在 macOS 有头模式下带这些反而会让 Chromium 闪退，故这里留空。
  const LAUNCH_ARGS = [];
  if (HEADLESS) {
    LAUNCH_ARGS.push(
      '--disable-dev-shm-usage', '--disable-gpu', '--no-sandbox',
      '--single-process', '--no-zygote', '--disable-software-rasterizer'
    );
  }
  const VIEWPORT = { width: 1280, height: 1600 };
  // 默认 channel:'chrome' 用系统 Chrome；USE_CHROME=0 时回落到自带 Chromium。
  const launchOpts = { headless: HEADLESS, args: LAUNCH_ARGS };
  if (USE_CHROME) launchOpts.channel = 'chrome';

  let context;
  try {
    context = userDataDir
      ? await chromium.launchPersistentContext(userDataDir, { ...launchOpts, viewport: VIEWPORT })
      : await chromium.launch(launchOpts).then((b) => b.newContext({ viewport: VIEWPORT }));
  } catch (e) {
    line(`[x] 浏览器启动失败：${e.message}`);
    if (USE_CHROME) {
      // 默认用系统 Chrome 失败（可能未安装 Google Chrome），自动回落到自带 Chromium 再试一次。
      line('    未能启动系统 Chrome，自动回落到 Playwright 自带 Chromium 重试……');
      delete launchOpts.channel;
      context = userDataDir
        ? await chromium.launchPersistentContext(userDataDir, { ...launchOpts, viewport: VIEWPORT })
        : await chromium.launch(launchOpts).then((b) => b.newContext({ viewport: VIEWPORT }));
    } else {
      throw e;
    }
  }

  // 崩溃/断连日志：浏览器“闪退”时能在终端看到原因，而不是无声退出
  context.on('close', () => line('[i] 浏览器上下文已关闭。'));

  const page = await context.newPage();
  page.setDefaultTimeout(20000);
  page.on('crash', () => line('[x] 页面崩溃（渲染进程 crash）。'));
  page.on('pageerror', (err) => line('[页面JS错误] ' + err.message));

  // 仅在无头/沙箱环境拦截图片/媒体/字体以省内存；有头模式保留完整资源，避免页面异常。
  if (HEADLESS) {
    await context
      .route('**/*', (route) => {
        const rt = route.request().resourceType();
        if (rt === 'image' || rt === 'media' || rt === 'font') return route.abort();
        return route.continue();
      })
      .catch(() => {});
  }

  // 注入本地 cookies.json 中的登录态（若提供）：免去复用用户目录 / 关浏览器
  const cookiesFile = path.join(__dirname, 'cookies.json');
  if (fs.existsSync(cookiesFile)) {
    try {
      const raw = JSON.parse(fs.readFileSync(cookiesFile, 'utf8'));
      const list = Array.isArray(raw) ? raw : raw.cookies || [];
      const clean = list
        .filter((c) => c && c.name && c.value)
        .map((c) => {
          const o = {
            name: c.name,
            value: c.value,
            domain: c.domain || '.taptap.cn',
            path: c.path || '/',
          };
          if (typeof (c.expires ?? c.expirationDate) === 'number' && (c.expires ?? c.expirationDate) > 0) {
            o.expires = c.expires ?? c.expirationDate;
          }
          if (typeof c.secure === 'boolean') o.secure = c.secure;
          if (typeof c.httpOnly === 'boolean') o.httpOnly = c.httpOnly;
          // Cookie-Editor 可能导出 sameSite: null 或 'lax'（小写），Playwright 只认 Strict/Lax/None。
          const ss = c.sameSite;
          if (ss === 'lax' || ss === 'Lax') o.sameSite = 'Lax';
          else if (ss === 'strict' || ss === 'Strict') o.sameSite = 'Strict';
          else if (ss === 'none' || ss === 'None') o.sameSite = 'None';
          // null / undefined / 其它值：直接省略，让 Playwright 走默认。
          return o;
        });
      await context.addCookies(clean);
      line(`[✓] 已从 cookies.json 注入 ${clean.length} 条 Cookie 登录态`);
    } catch (e) {
      line(`[!] 读取 / 注入 cookies.json 失败：${e.message}`);
    }
  }

  // 检测当前页面是否为登录页（TapTap 登录页是"手机号登录/注册"流程，一开始没有 password 输入框）。
  async function isLoginPage() {
    const url = page.url();
    if (/[\/?]login([?/]|$)/i.test(url)) return true;
    const bodyText = await page
      .evaluate(() => (document.body ? document.body.innerText : ''))
      .catch(() => '');
    const loginHints = ['手机号登录', '请输入手机号码', '老用户邮箱登录', 'TapTap Logo', '登录/注册', '短信验证码'];
    return loginHints.some((h) => bodyText.includes(h));
  }

  // 等待用户完成登录（有头模式）
  async function waitForUserLogin() {
    line('[!] 检测到未登录。请在打开的浏览器里登录你的 TapTap 开发者账号（我不会代输密码）。');
    line('    登录后页面会自动跳转，脚本最长等待 180 秒……');
    try {
      await page.waitForFunction(
        () => {
          const url = location.href;
          return !/[\/?]login([?/]|$)/i.test(url) && !document.body.innerText.includes('手机号登录');
        },
        { timeout: 180000 }
      );
    } catch (_) {
      line('[x] 等待登录超时。请重新运行脚本。');
      await context.close();
      process.exit(1);
    }
    line('[✓] 已登录，继续。');
  }

  // 先访问开发者中心首页：让 SPA 初始化并确认登录态。
  line(`\n[1/4] 打开开发者中心首页以初始化会话……`);
  await page.goto('https://developer.taptap.cn/', { waitUntil: 'domcontentloaded' });
  await page.waitForTimeout(4000);
  if (await isLoginPage()) {
    if (HEADLESS) {
      line('[x] 无头模式下检测到未登录，无法交互登录。');
      line('    可能原因：cookies.json 登录态失效，或系统 Chrome 与导出 Cookie 的浏览器指纹不一致。');
      line('    请重新用 Cookie-Editor 导出 developer.taptap.cn 的 Cookie，或改有头模式运行。');
      await context.close();
      process.exit(2);
    }
    await waitForUserLogin();
  }

  line(`\n[1/4] 进入编辑页面：${CONFIG.createUrl}`);
  await page.goto(CONFIG.createUrl, { waitUntil: 'domcontentloaded' });
  await page.waitForTimeout(2000);

  if (await isLoginPage()) {
    if (HEADLESS) {
      line('[x] 无头模式下编辑页被重定向到登录页，无法继续。');
      line('    建议：在本机有头模式运行，或重新导出 Cookie。');
      await context.close();
      process.exit(2);
    }
    await waitForUserLogin();
  }

  // 确认进入了创建表单
  await page.waitForTimeout(1500);

  // 自检：页面是否被前端渲染成了 404（直接深链常被路由守卫拦截）
  const bodyText = await page
    .evaluate(() => (document.body ? document.body.innerText : ''))
    .catch(() => '');
  if (/404|找不到页面|页面不存在|Not Found/i.test(bodyText)) {
    line('[x] 页面被渲染为 404。可能原因：');
    line('    1) 直接深链被 SPA 路由守卫拦截——请先在浏览器手动进入开发者中心、点「创建游戏」后再运行；');
    line('    2) cookies.json 登录态已失效——请用 Cookie-Editor 重新导出后重试。');
    await context.close();
    process.exit(3);
  }

  if (DRY_RUN) {
    line('\n[DRY-RUN] 扫描表单字段：');
    const fields = await page.evaluate(() => {
      const isControl = (n) => n instanceof HTMLInputElement || n instanceof HTMLTextAreaElement || n instanceof HTMLSelectElement;

      const getLabel = (el) => {
        // 1) aria-label / aria-labelledby
        if (el.getAttribute('aria-label')) return el.getAttribute('aria-label').trim();
        const lb = el.getAttribute('aria-labelledby');
        if (lb) {
          const le = document.getElementById(lb);
          if (le) return le.innerText.trim();
        }
        // 2) placeholder / title
        if (el.placeholder) return el.placeholder.trim();
        if (el.title) return el.title.trim();
        // 3) 找 label[for]
        if (el.id) {
          const l = document.querySelector(`label[for="${el.id}"]`);
          if (l) return l.innerText.trim();
        }
        // 4) 向上找表单容器，取容器内第一个"看起来是标题"的元素
        const container = el.closest('[class*="field"], [class*="form"], [class*="row"], [class*="item"], [class*="cell"]');
        if (container) {
          // 先尝试 label / div.label / span.title / h3 / h4
          const selectors =
            'label, [class*="label"], [class*="title"], [class*="name"], [class*="field-label"], h3, h4, h5, h6, p, span';
          const candidates = container.querySelectorAll(selectors);
          for (const c of candidates) {
            const text = c.innerText.trim();
            // 排除包含输入控件或嵌套文本过长的
            if (text && !c.querySelector('input, textarea, select, button') && text.length < 120) return text;
          }
          // 退化：取容器自己的文本前 120 字
          const own = container.innerText.trim().slice(0, 120);
          if (own) return own;
        }
        // 5) 上一个兄弟元素的文本
        let prev = el.previousElementSibling;
        while (prev) {
          const t = prev.innerText.trim();
          if (t && t.length < 120) return t;
          prev = prev.previousElementSibling;
        }
        return '';
      };

      const out = [];
      document.querySelectorAll('input, textarea, select').forEach((el) => {
        const id = el.id || '';
        const ph = el.placeholder || '';
        const nm = el.name || '';
        const label = getLabel(el);
        out.push({ tag: el.tagName, type: el.type || '', id, name: nm, placeholder: ph, label });
      });
      return out;
    });
    fields.forEach((f, i) =>
      line(
        `  [${i}] <${f.tag.toLowerCase()} type=${f.type || '-'}> label="${f.label}" id="${f.id}" name="${f.name}" placeholder="${f.placeholder}"`
      )
    );
    line(`\n共发现 ${fields.length} 个字段。请据此核对 CONFIG 里的文案与字段名是否匹配。`);
    await context.close();
    return;
  }

  // ===== 正式填充 =====
  line('\n[2/4] 开始填充文本字段……');
  const report = [];
  const tryFill = async (label, keywords, value) => {
    const hit = await fillField(page, keywords, value).catch(() => false);
    report.push({ label, value: String(value).slice(0, 24), ok: !!hit });
    line(
      `  ${hit ? '✓' : '✗ 未找到'}  ${label}: ${String(value).slice(0, 24)}${hit ? '  (匹配:' + hit + ')' : ''}`
    );
    return hit;
  };
  const trySelect = async (label, keywords, optionText) => {
    const hit = await selectByLabel(page, keywords, optionText).catch(() => false);
    report.push({ label, value: String(optionText).slice(0, 24), ok: !!hit });
    line(`  ${hit ? '✓' : '✗ 未找到'}  ${label}: ${String(optionText).slice(0, 24)}${hit ? '  (匹配:' + hit + ')' : ''}`);
    return hit;
  };

  await tryFill('游戏名称', ['游戏名称', '应用名称', '名称', '游戏名', 'name', 'title'], CONFIG.gameName);
  await tryFill('英文名', ['英文名', '英文名称', '英文', 'english', 'en'], CONFIG.englishName);
  await tryFill('首页推荐语', ['首页推荐语', '推荐语', '首页'], CONFIG.homeRecommendation);
  await tryFill('一句话简介', ['一句话', '一句话简介', '简介', '应用简介', '标语', 'slogan', '副标题', 'subtitle'], CONFIG.oneLiner);
  await tryFill('H5/官网链接', ['H5', '官网', '官方网站', '链接', 'url', 'link', 'website', '游戏地址'], CONFIG.h5Url);

  // 游戏描述：基础信息页通常第一个 textarea 是「开发者的话」，第二个 textarea 是「应用描述/游戏描述」
  const descOk = await fillNthTextarea(page, 1, CONFIG.description).catch(() => false);
  report.push({ label: '游戏描述', value: String(CONFIG.description).slice(0, 24), ok: descOk });
  line(`  ${descOk ? '✓' : '✗ 未找到'}  游戏描述: ${String(CONFIG.description).slice(0, 24)}`);

  // 标签：整串逗号拼接一次性填入（TapTap 多为逗号/回车分隔的单个输入框）
  await tryFill('标签', ['标签', 'tag', '关键字', '关键词', 'tags'], CONFIG.tags.join('，'));

  // 分类：下拉框，命中即选
  await trySelect('应用分类', ['应用分类', '分类', 'category', 'genre'], CONFIG.category);
  await trySelect('二级分类', ['二级分类', '子分类', 'subcategory', 'sub'], CONFIG.subCategory);

  line('\n[3/4] 上传素材……');
  const iconOk = await uploadNearestToFile(page, '图标', CONFIG.iconPath).catch(() => false);
  line(`  ${iconOk ? '✓' : '✗ 未找到'}  应用图标: ${path.basename(CONFIG.iconPath)}`);
  const featOk = await uploadNearestToFile(page, '展示', CONFIG.featurePath).catch(() => false);
  line(`  ${featOk ? '✓' : '✗ 未找到'}  商店展示图: ${path.basename(CONFIG.featurePath)}`);

  for (const sp of CONFIG.screenshots) {
    const ok = await uploadNearestToFile(page, '截图', sp).catch(() => false);
    line(`  ${ok ? '✓' : '✗ 未找到'}  截图: ${path.basename(sp)}`);
  }

  // ===== 完成，不点击下一步/提交 =====
  const failed = report.filter((r) => !r.ok);
  line('\n[4/4] 填充结束。');
  if (failed.length) {
    line(`  ⚠️ 有 ${failed.length} 个字段未能自动匹配，请手动补全：`);
    failed.forEach((r) => line(`     · ${r.label}`));
  } else {
    line('  ✓ 全部文本字段已尝试填充。');
  }

  // 检测隐私协议弹窗（TapTap 开发者中心首次编辑时常要求签署协议）
  const hasPrivacyModal = await page
    .locator(':has-text("同意并签署")')
    .first()
    .count()
    .catch(() => 0);
  if (hasPrivacyModal) {
    line('\n  ⚠️ 页面检测到「隐私协议」签署弹窗，请先在浏览器里阅读并点击「同意并签署」后，');
    line('     弹窗关闭，再核对/补全剩余字段，最后点击「下一步」继续。');
  }

  line('\n============================================================');
  line('  ⛔ 脚本已停止，未点击「下一步」或「提交审核」。');
  line('  请人工核对以上所有内容，确认无误后【由你本人点击下一步/提交】。');
  line('============================================================\n');

  // 保持浏览器打开，方便你直接核对与提交
  if (HEADLESS) {
    const shot = path.join(__dirname, 'fill-result.png');
    await page.screenshot({ path: shot, fullPage: false }).catch(() => {});
    line(`\n[截图已保存] ${shot}`);
    line('    你在自己的 Chrome 打开同一页面核对后，点「提交审核」即可（脚本不代提交）。');
    await context.close();
    return;
  }
  line('（浏览器保持打开。核对完成后，请手动关闭本窗口或按 Ctrl+C 结束脚本。）');
  await new Promise(() => {}); // 挂起，不自动关闭
}

main().catch((e) => {
  console.error('\n[脚本错误]', e.message);
  if (/already in use|user data directory/i.test(e.message)) {
    console.error('提示：你的 Chrome 似乎还在运行，用户数据目录被占用。请完全退出 Chrome 后重试。');
  } else {
    console.error('提示：若提示找不到模块，请先运行 `npm install playwright` 与 `npx playwright install chromium`。');
  }
  process.exit(1);
});
