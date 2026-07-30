const { chromium } = require('playwright');

(async () => {
  const browser = await chromium.launch({ headless: true });
  const page = await browser.newPage();
  const url = 'https://95a85a44f745477cb1950e1fb29010ec.app.codebuddy.work/';
  await page.goto(url, { waitUntil: 'networkidle', timeout: 30000 });
  const title = await page.title();
  const canvasCount = await page.locator('canvas').count();
  const hasStart = await page.getByText('开始游戏').count();
  const hasBoard = await page.getByText('排行榜').count();
  console.log('TITLE:', title);
  console.log('CANVAS_COUNT:', canvasCount);
  console.log('HAS_START_BTN:', hasStart);
  console.log('HAS_BOARD_BTN:', hasBoard);
  await browser.close();
  console.log('SMOKE_OK');
})().catch((e) => {
  console.error('SMOKE_FAIL', e.message);
  process.exit(1);
});
