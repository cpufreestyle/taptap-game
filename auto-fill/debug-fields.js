#!/usr/bin/env node
'use strict';
// 一次性调试：带 Cookie 打开编辑页，把每个输入控件“外层容器 HTML 片段”打印出来，
// 用于人工核对哪个控件对应哪个字段（英文名/标签/分类等）。
const { chromium } = require('playwright');
const path = require('path');
const fs = require('fs');

(async () => {
  const HEADLESS = true;
  const context = await chromium
    .launch({ headless: HEADLESS, channel: 'chrome', args: ['--disable-dev-shm-usage', '--disable-gpu', '--no-sandbox', '--single-process', '--no-zygote'] })
    .then((b) => b.newContext({ viewport: { width: 1280, height: 1600 } }));

  const cookiesFile = path.join(__dirname, 'cookies.json');
  const raw = JSON.parse(fs.readFileSync(cookiesFile, 'utf8'));
  const list = Array.isArray(raw) ? raw : raw.cookies || [];
  const clean = list.filter((c) => c && c.name && c.value).map((c) => {
    const o = { name: c.name, value: c.value, domain: c.domain || '.taptap.cn', path: c.path || '/' };
    if (typeof (c.expires ?? c.expirationDate) === 'number' && (c.expires ?? c.expirationDate) > 0) o.expires = c.expires ?? c.expirationDate;
    if (typeof c.secure === 'boolean') o.secure = c.secure;
    if (typeof c.httpOnly === 'boolean') o.httpOnly = c.httpOnly;
    const ss = c.sameSite;
    if (ss === 'lax' || ss === 'Lax') o.sameSite = 'Lax';
    else if (ss === 'strict' || ss === 'Strict') o.sameSite = 'Strict';
    else if (ss === 'none' || ss === 'None') o.sameSite = 'None';
    return o;
  });
  await context.addCookies(clean);

  const page = await context.newPage();
  await page.goto('https://developer.taptap.cn/', { waitUntil: 'domcontentloaded' });
  await page.waitForTimeout(4000);
  await page.goto('https://developer.taptap.cn/428430/app/889164/update-app-v2?panel=basic_info&version=V-20260718', { waitUntil: 'domcontentloaded' });
  await page.waitForTimeout(3000);

  const blocks = await page.evaluate(() => {
    const out = [];
    document.querySelectorAll('input, textarea, select').forEach((el, i) => {
      const tag = el.tagName.toLowerCase();
      const type = el.type || '';
      // 取最近的带 class 的祖先，截取其 innerHTML 前 300 字作为上下文
      let ctx = '';
      let p = el;
      for (let k = 0; k < 5 && p; k++) {
        p = p.parentElement;
        if (p && p.className && String(p.className).length) {
          ctx = p.innerHTML.replace(/\n/g, ' ').slice(0, 300);
          break;
        }
      }
      // 该容器内的纯文本（去掉换行）
      let text = '';
      if (p) text = (p.innerText || '').replace(/\n/g, ' ').slice(0, 120);
      out.push({ i, tag, type, ariaLabel: el.getAttribute('aria-label') || '', ph: el.placeholder || '', ctxText: text, ctxHtml: ctx });
    });
    return out;
  });

  blocks.forEach((b) =>
    console.log(
      `[${b.i}] <${b.tag} ${b.type}> aria="${b.ariaLabel}" ph="${b.ph}"\n     text: ${b.ctxText}\n     html: ${b.ctxHtml}\n`
    )
  );
  await context.close();
})().catch((e) => { console.error('ERR', e.message); process.exit(1); });
