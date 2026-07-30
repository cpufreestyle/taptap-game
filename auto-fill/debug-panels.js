#!/usr/bin/env node
'use strict';
// 一次性调试：遍历可能的「游戏资料」类 panel，找出英文名/标签/分类所在面板，
// 并打印该面板上的文本输入控件的上下文，便于扩充脚本。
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
    if (ss === 'lax' || ss === 'Lax') o.sameSite = 'Lax'; else if (ss === 'strict' || ss === 'Strict') o.sameSite = 'Strict'; else if (ss === 'none' || ss === 'None') o.sameSite = 'None';
    return o;
  });
  await context.addCookies(clean);

  const page = await context.newPage();
  await page.goto('https://developer.taptap.cn/', { waitUntil: 'domcontentloaded' });
  await page.waitForTimeout(3000);

  const panels = ['basic_info', 'game_info', 'game_detail', 'game_data', 'app_detail', 'detail', 'more_info', 'game_intro'];
  for (const p of panels) {
    const url = `https://developer.taptap.cn/428430/app/889164/update-app-v2?panel=${p}&version=V-20260718`;
    await page.goto(url, { waitUntil: 'domcontentloaded' });
    await page.waitForTimeout(2500);
    const info = await page.evaluate(() => {
      const body = document.body ? document.body.innerText : '';
      const is404 = /404|找不到页面|页面不存在|Not Found/i.test(body);
      // 取页面上所有文本输入框的相邻文本
      const hints = [];
      document.querySelectorAll('input[type="text"], textarea, input:not([type])').forEach((el) => {
        const p = el.closest('[class*="item"], [class*="row"], [class*="field"], [class*="form"]');
        const t = p ? (p.innerText || '').replace(/\s+/g, ' ').slice(0, 60) : '';
        if (t && !t.includes('点击或拖拽')) hints.push(t);
      });
      return { is404, len: body.length, sample: body.slice(0, 40).replace(/\n/g, ' '), hints: hints.slice(0, 8) };
    });
    console.log(`\n=== panel=${p} === 404=${info.is404} bodyLen=${info.len} sample="${info.sample}"`);
    info.hints.forEach((h) => console.log('   · ' + h));
  }
  await context.close();
})().catch((e) => { console.error('ERR', e.message); process.exit(1); });
