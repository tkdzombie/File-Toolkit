// Install Playwright locally or supply NODE_PATH and a CHROME_PATH executable.
// Run against the local build by default, or pass the published site URL.
const { chromium } = require('playwright');
const assert = require('node:assert/strict');
const { pathToFileURL } = require('node:url');
const path = require('node:path');

const home = process.argv[2] || pathToFileURL(path.resolve(__dirname, '../Site/index.html')).href;
const tools = ['转 Word', '压缩', '裁剪', '拼接', '拆分', '转图片', '提取文字', '编辑图文'];
const tabs = '.tabs button';

async function checkLayout(page) {
  const clipped = await page.evaluate(() => {
    const result = Array.from(document.querySelectorAll('.tabs button, .action, .dial button'))
      .filter(el => el.clientWidth > 0 && el.scrollWidth > el.clientWidth + 3)
      .map(el => el.textContent.trim());
    if (document.documentElement.scrollWidth > innerWidth) result.push('horizontal scroll');
    return result;
  });
  assert.deepEqual(clipped, []);
}

async function preview(page, dark) {
  await page.goto(home);
  await page.locator('.try-wheel').click();
  await checkLayout(page);
  const dial = page.locator('.dial');
  const active = dial.locator('[aria-pressed=true]');
  const box = await dial.boundingBox();
  const cx = box.x + box.width / 2;
  const cy = box.y + box.height / 2;
  for (const [index, title] of tools.entries()) {
    const angle = index * Math.PI / 4;
    await page.mouse.move(cx, cy);
    await page.mouse.down();
    await page.mouse.move(cx + box.width * .35 * Math.sin(angle),
                          cy - box.height * .35 * Math.cos(angle), { steps: 3 });
    assert.equal(await dial.locator('.hub span').textContent(), '松开预览');
    if (index === 2) {
      const observed = await dial.evaluateHandle(element => {
        let count = 0;
        const observer = new MutationObserver(changes => { count += changes.length; });
        observer.observe(element, { subtree: true, attributes: true, childList: true, characterData: true });
        return () => { observer.disconnect(); return count; };
      });
      await page.mouse.move(cx + .31 * box.width, cy, { steps: 8 });
      const updates = await observed.evaluate(finish => finish());
      await observed.dispose();
      assert.equal(updates, 0, 'same sector drag should leave labels and styles unchanged');
    }
    await page.mouse.up();
    assert.equal(await active.getAttribute('data-tool'), title);
    const url = await page.locator('.sample img').evaluate(async image => {
      await image.decode();
      return image.currentSrc;
    });
    assert(url.endsWith('sample-' + index + (dark ? '-dark' : '') + '.png'));
  }
  await page.mouse.move(cx, cy);
  await page.mouse.down();
  await page.mouse.move(cx + .3 * box.width, cy);
  await page.mouse.move(cx, cy);
  await page.mouse.up();
  assert.equal(await active.getAttribute('data-tool'), tools[7]);
  await page.mouse.move(cx, cy);
  await page.mouse.down();
  await page.mouse.move(cx + .3 * box.width, cy);
  await page.keyboard.press('Escape');
  assert.equal(await dial.locator('.hub span').textContent(), '向外拖动');
  await page.mouse.up();
  assert.equal(await active.getAttribute('data-tool'), tools[7]);
  await active.press('ArrowRight');
  assert.equal(await active.getAttribute('data-tool'), tools[0]);
  const split = dial.getByRole('button', { name: '拆分' });
  if (page.viewportSize().width < 800) await split.tap();
  else await split.click();
  assert.equal(await active.getAttribute('data-tool'), '拆分');
  await page.locator('.sample').click();
  assert(await page.locator('dialog').isVisible());
  await page.keyboard.press('Escape');
  for (const button of await page.locator(tabs).all()) {
    await button.click();
    await checkLayout(page);
    if (await page.locator('.window').isVisible()) {
      await page.locator('#screen').evaluate(image => image.decode());
    }
  }
  await page.locator('.window').click();
  await page.locator('dialog button').click();
  assert.equal(await page.locator('dialog').isVisible(), false);
}

async function run() {
  const browser = await chromium.launch({ executablePath: process.env.CHROME_PATH });
  const errors = [];
  try {
    for (const [width, height, dark] of [
      [1280, 840, false], [390, 844, false], [760, 1024, true], [820, 980, true],
      [320, 610, true], [1024, 820, false], [1440, 910, true]
    ]) {
      const page = await browser.newPage({
        viewport: { width, height }, colorScheme: dark ? 'dark' : 'light',
        reducedMotion: 'reduce', hasTouch: width < 800
      });
      page.on('pageerror', e => errors.push(e.message));
      page.on('response', r => { if (r.status() >= 400) errors.push(r.url()); });
      await preview(page, dark);
      await page.close();
      console.log('PASS', width, dark ? 'dark' : 'light');
    }
    assert.deepEqual(errors, []);
  } finally {
    await browser.close();
  }
}
run().catch(error => { console.error(error); process.exitCode = 1; });
