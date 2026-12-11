#!/usr/bin/env node
// 瀏覽器實測（需要 Playwright 與 Chromium）。用法：node tests/e2e.cjs
// 需要可被 require 解析到的 playwright 模組，例如：
//   npm i --no-save playwright && npx playwright install chromium
// 腳本會自行以 web/ 為根目錄啟動本機伺服器，結束後關閉；不修改任何專案檔案。
// 涵蓋：IndexedDB 儲存與差異寫入、舊 localStorage 搬遷、備份匯出／匯入、回收桶、
// 多分頁同步、試算表同步（以攔截模擬 Apps Script）與衝突版本、預覽與滑動手勢、
// 待辦、7 天視窗、主題、敏感欄位、提醒、Service Worker 離線、根目錄導向。

const { spawn } = require('node:child_process');
const { mkdtempSync, rmSync } = require('node:fs');
const { tmpdir } = require('node:os');
const { join, resolve, dirname } = require('node:path');

let chromium;
// 可用 PLAYWRIGHT_MODULE 指定模組目錄（例如其他專案已安裝的版本）
try { ({ chromium } = require(process.env.PLAYWRIGHT_MODULE || 'playwright')); }
catch (e) {
  console.error('找不到可用的 playwright 模組。請先安裝：npm i --no-save playwright && npx playwright install chromium');
  process.exit(2);
}

const ROOT = resolve(dirname(__filename), '..');
const WEB = join(ROOT, 'web');
const PORT = 8791, ROOT_PORT = 8792;
const URL_ = `http://localhost:${PORT}/`;
const LEGACY_KEY = 'dailyWorkLog_v1';
const todayISO = () => {
  const d = new Date();
  return `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}`;
};

const results = [];
let browser;
function t(name, ok, detail) {
  results.push({ name, ok, detail });
  console.log(`  ${ok ? 'ok   ' : 'FAIL '} ${name}${!ok && detail !== undefined ? `\n        ${String(detail).slice(0, 400)}` : ''}`);
}
const sleep = ms => new Promise(r => setTimeout(r, ms));
async function until(fn, ms = 4000) {
  const end = Date.now() + ms;
  while (Date.now() < end) { if (await fn()) return true; await sleep(80); }
  return false;
}

// 讀取 IndexedDB 內容（獨立開啟，不經過 App）
const idbDump = page => page.evaluate(() => new Promise((res, rej) => {
  const rq = indexedDB.open('dailyWorkLogDB', 1);
  rq.onerror = () => rej(rq.error);
  rq.onsuccess = () => {
    const db = rq.result, names = [...db.objectStoreNames], out = {};
    const tx = db.transaction(names, 'readonly');
    let left = names.length;
    names.forEach(n => {
      const r = tx.objectStore(n).getAll();
      r.onsuccess = () => { out[n] = r.result; if (--left === 0) { db.close(); res(out); } };
    });
  };
}));

async function newPage(ctx, init) {
  const page = await ctx.newPage();
  page.errors = [];
  page.on('pageerror', e => page.errors.push(e.message));
  if (init) await page.addInitScript(init);
  return page;
}
const openApp = (page, url = URL_) => page.goto(url).then(() => page.waitForFunction(() => window.__dwlStorageReady === true));
// 桌面版的「設定」按鈕位於「更多」選單內
const openSettings = async page => { await page.click('#moreBtn'); await page.click('#settingsBtn'); };

// 記錄每一筆 IndexedDB put 的 store 名稱，用來驗證「差異寫入」
const putSpy = () => {
  window.__puts = [];
  const orig = IDBObjectStore.prototype.put;
  IDBObjectStore.prototype.put = function (...args) { window.__puts.push(this.name); return orig.apply(this, args); };
};

async function main() {
  const server = spawn('python3', ['-m', 'http.server', String(PORT), '--directory', WEB], { stdio: 'ignore' });
  const rootServer = spawn('python3', ['-m', 'http.server', String(ROOT_PORT), '--directory', ROOT], { stdio: 'ignore' });
  const up = await until(async () => { try { const r = await fetch(URL_); return r.ok; } catch (e) { return false; } }, 8000);
  if (!up) throw new Error('本機伺服器未能啟動');
  browser = await chromium.launch();

  // ---------- 1. 全新安裝、自動儲存、重新載入 ----------
  console.log('儲存');
  {
    const ctx = await browser.newContext();
    const page = await newPage(ctx, putSpy);
    await openApp(page);
    t('全新安裝使用 IndexedDB 模式', await page.evaluate(() => window.__dwlStorageMode) === 'idb');
    t('載入時無頁面錯誤', page.errors.length === 0, page.errors.join('\n'));
    t('空白日期預設為編輯模式', await page.evaluate(() => document.getElementById('preview').hidden && !document.getElementById('content').hidden));
    await page.fill('#content', '# 今日重點\n- [ ] 寫周報\n- [x] 開會\n完成部署');
    await page.waitForFunction(() => document.getElementById('saveStatus').textContent.includes('已自動儲存'), null, { timeout: 4000 });
    await sleep(500);
    let dump = await idbDump(page);
    const today = todayISO();
    t('輸入後寫入 IndexedDB entries', !!dump.entries.find(e => e.date === today && e.content.includes('寫周報')));
    t('設定存於 meta store，localStorage 不再存主資料', dump.meta.some(m => m.key === 'settings') &&
      await page.evaluate(k => localStorage.getItem(k) === null, LEGACY_KEY));

    // 差異寫入：再多寫四天後只改其中一天，entries store 只應 put 一筆
    for (const off of [-1, -2, -3, -4]) {
      await page.evaluate(o => loadEditor(shiftDate(getLocalDateString(), o)), off);      await page.fill('#content', `第 ${off} 天的內容`);
      await page.waitForFunction(() => document.getElementById('saveStatus').textContent.includes('已自動儲存'), null, { timeout: 4000 });
    }
    await sleep(500);
    // 該日已有內容，載入後會是預覽模式（正確行為），先切回編輯再修改
    await page.evaluate(() => { window.__puts = []; loadEditor(shiftDate(getLocalDateString(), -2)); setPreview(false); });
    await page.fill('#content', '第 -2 天的內容（修改）');
    await page.waitForFunction(() => document.getElementById('saveStatus').textContent.includes('已自動儲存'), null, { timeout: 4000 });
    await sleep(500);
    const puts = await page.evaluate(() => window.__puts);
    t('差異寫入：只改一天時 entries store 只寫入 1 筆', puts.filter(n => n === 'entries').length === 1, JSON.stringify(puts));

    await page.reload(); await page.waitForFunction(() => window.__dwlStorageReady === true);
    t('重新載入後內容保留', await page.evaluate(() => (appData.entries[getLocalDateString()] || {}).content.includes('寫周報')));
    await page.evaluate(() => loadEditor(getLocalDateString()));
    await page.waitForTimeout(100);
    t('有內容的日期重新載入後預設為 Markdown 預覽', await page.evaluate(() => !document.getElementById('preview').hidden));

    // 待辦勾選回寫
    const cb = page.locator('#preview input[type="checkbox"]').first();
    await cb.check();
    await sleep(700);
    const src = await page.evaluate(() => appData.entries[getLocalDateString()].content);
    t('預覽勾選待辦會回寫原文並儲存', /- \[x\] 寫周報/.test(src), src);

    // 待辦聚合
    t('已勾選完成的待辦不會出現在未完成清單', await page.evaluate(() => {
      renderTodoPanel();
      return /- \[x\] 寫周報/.test(appData.entries[getLocalDateString()].content) && !document.getElementById('todoItems').textContent.includes('寫周報');
    }));

    // 回收桶
    await page.click('#deleteDayBtn');
    await page.click('#confirmOk');
    await sleep(700);
    dump = await idbDump(page);
    t('刪除當天記錄會進入回收桶', dump.trash.length === 1 && !dump.entries.some(e => e.date === today), `trash=${dump.trash.length}`);
    t('刪除後留下墓碑供同步傳遞', (dump.deleted || []).some(d => d.date === today));
    await page.evaluate(() => { renderTrash(); document.getElementById('trashModal').classList.add('active'); });
    await page.click('#trashList button:not(.danger)');
    await sleep(700);
    dump = await idbDump(page);
    t('回收桶可還原原內容', dump.entries.some(e => e.date === today && e.content.includes('寫周報')), JSON.stringify(dump.trash));
    await ctx.close();
  }

  // ---------- 2. 舊 localStorage 搬遷 ----------
  {
    const ctx = await browser.newContext();
    const legacy = {
      entries: { '2026-01-05': { content: '舊版資料 A', tags: ['舊'], updatedAt: 1704422400000 }, '2026-01-06': { content: '', tags: [], updatedAt: 1704508800000 } },
      deleted: { '2026-01-07': 1704595200000 },
      trash: [{ id: 't1', date: '2026-01-01', content: '舊回收桶', deletedAt: 1704067200000 }],
      settings: { apiKey: 'legacy-key', theme: 'dark', sheetUrl: '' },
      templates: [], snippets: []
    };
    const page = await newPage(ctx, () => {});
    await page.goto(URL_ + 'favicon.ico').catch(() => {});
    await page.evaluate(([k, v]) => localStorage.setItem(k, v), [LEGACY_KEY, JSON.stringify(legacy)]);
    const page2 = await newPage(ctx);
    const msgs = [];
    page2.on('console', m => msgs.push(m.text()));
    await openApp(page2);
    const dump = await idbDump(page2);
    t('首次升級把舊 localStorage 資料搬進 IndexedDB', dump.entries.some(e => e.date === '2026-01-05' && e.content === '舊版資料 A') &&
      dump.deleted.some(d => d.date === '2026-01-07') && dump.trash.length === 1 && dump.meta.some(m => m.key === 'schemaVersion'));
    t('搬遷後保留舊資料作為降級備份', await page2.evaluate(k => !!localStorage.getItem(k), LEGACY_KEY) && msgs.some(m => m.includes('遷移')));
    t('搬遷只執行一次（重新載入不覆蓋新內容）', await (async () => {
      await page2.evaluate(() => { appData.entries['2026-01-05'].content = '新內容'; saveData(appData); });
      await sleep(700);
      await page2.reload(); await page2.waitForFunction(() => window.__dwlStorageReady === true);
      return (await idbDump(page2)).entries.find(e => e.date === '2026-01-05').content === '新內容';
    })());
    t('搬遷流程無頁面錯誤', page2.errors.length === 0, page2.errors.join('\n'));
    await ctx.close();
  }

  // ---------- 3. 多分頁同步 ----------
  {
    const ctx = await browser.newContext();
    const a = await newPage(ctx), b = await newPage(ctx);
    await openApp(a); await openApp(b);
    await a.evaluate(() => { appData.entries['2026-02-01'] = { content: '來自分頁 A', tags: [], updatedAt: Date.now() }; saveData(appData); });
    t('多分頁：A 儲存後 B 在預設狀態（空白日期、編輯器聚焦）也會自動更新', await until(async () => b.evaluate(() => (appData.entries['2026-02-01'] || {}).content === '來自分頁 A'), 5000));
    t('多分頁：更新後 B 的編輯器仍保持聚焦', await b.evaluate(() => document.activeElement === contentEl));
    await b.evaluate(() => document.getElementById('content').focus());
    await b.keyboard.type('正在輸入中');
    await a.evaluate(() => { appData.entries['2026-02-02'] = { content: 'B 正在輸入時的更新', tags: [], updatedAt: Date.now() }; saveData(appData); });
    await sleep(250);
    t('多分頁：B 有尚未儲存的輸入時不會被重新載入打斷', await b.inputValue('#content') === '正在輸入中');
    await sleep(2500);
    await a.evaluate(() => { appData.entries['2026-02-03'] = { content: '之後的更新', tags: [], updatedAt: Date.now() }; saveData(appData); });
    t('多分頁：B 儲存完畢後仍會收到後續更新', await until(async () => b.evaluate(() => (appData.entries['2026-02-03'] || {}).content === '之後的更新'), 5000) &&
      (await b.inputValue('#content')) === '正在輸入中');
    await ctx.close();
  }

  // ---------- 4. 備份匯出／匯入 ----------
  console.log('備份');
  let backupText = '';
  {
    const ctx = await browser.newContext({ acceptDownloads: true });
    const page = await newPage(ctx);
    await openApp(page);
    await openSettings(page);
    await page.fill('#apiKey', 'secret-api-key');
    await page.fill('#sheetUrl', 'https://script.google.com/exec');
    await page.fill('#sheetToken', 'secret-token');
    await page.selectOption('#themeSelect', 'dark');
    await page.click('#saveSettingsBtn');
    await sleep(700);
    t('設定寫入 IndexedDB meta', (await idbDump(page)).meta.find(m => m.key === 'settings').value.apiKey === 'secret-api-key');
    t('主題存於 localStorage 的 dwl_ui_prefs', await page.evaluate(() => JSON.parse(localStorage.getItem('dwl_ui_prefs')).theme) === 'dark');
    const [dl] = await Promise.all([page.waitForEvent('download'), page.evaluate(() => downloadBackup())]);
    const path = await dl.path();
    backupText = require('node:fs').readFileSync(path, 'utf8');
    const bk = JSON.parse(backupText);
    t('備份格式為 dailyWorkLogBackup v3', bk._format === 'dailyWorkLogBackup' && bk._version === 3);
    t('備份不含 API Key、同步密碼與同步網址', !/secret-api-key|secret-token|script\.google\.com/.test(backupText));
    t('備份不含主題偏好', bk.settings && bk.settings.theme === undefined);
    t('備份保留模型設定', bk.settings && typeof bk.settings.model === 'string');

    // 以空白瀏覽器匯入（合併）
    const ctx2 = await browser.newContext();
    const page2 = await newPage(ctx2);
    await openApp(page2);
    const tmp = mkdtempSync(join(tmpdir(), 'dwl-e2e-'));
    const f = join(tmp, 'backup.json');
    require('node:fs').writeFileSync(f, JSON.stringify({ ...bk, entries: { ...bk.entries, '2030-05-06': { content: '來自備份', tags: ['備份'], updatedAt: 1900000000000 } } }));
    await page2.setInputFiles('#importFileInput', f);
    await sleep(400);
    t('匯入前顯示摘要', await page2.isVisible('#importModal'));
    await page2.click('#importMergeBtn');
    await sleep(700);
    const dump = await idbDump(page2);
    t('合併匯入會補進備份中較新的日期', dump.entries.some(e => e.date === '2030-05-06' && e.content === '來自備份'));
    t('匯入不會帶入 API Key 等設定', (dump.meta.find(m => m.key === 'settings') || {}).value.apiKey !== 'secret-api-key');
    t('匯入後主題維持預設（不隨備份改變）', await page2.evaluate(() => localStorage.getItem('dwl_ui_prefs') === null || JSON.parse(localStorage.getItem('dwl_ui_prefs')).theme !== 'dark'));
    rmSync(tmp, { recursive: true, force: true });
    await ctx.close(); await ctx2.close();
  }

  // ---------- 5. 試算表同步（模擬 Apps Script）與衝突版本 ----------
  console.log('同步');
  {
    const ctx = await browser.newContext();
    const page = await newPage(ctx);
    const APP = 'https://script.mock/exec';
    let remote = {};
    const sent = [];
    await page.route(APP, async route => {
      const body = JSON.parse(route.request().postData() || '{}');
      sent.push(body);
      if (body.action === 'load') return route.fulfill({ json: { status: 'ok', entries: remote, serverTime: Date.now() } });
      if (body.action === 'saveBatch') {
        const results = body.entries.map(it => { remote[it.date] = { content: it.content, tags: it.tags, updatedAt: it.updatedAt, deleted: !!it.deleted }; return { date: it.date, result: it.deleted ? 'deleted' : 'updated' }; });
        return route.fulfill({ json: { status: 'ok', results } });
      }
      return route.fulfill({ json: { status: 'error', message: 'unknown' } });
    });
    await openApp(page);
    await openSettings(page);
    await page.fill('#sheetUrl', APP);
    await page.click('#saveSettingsBtn');
    await sleep(600);
    t('填了同步網址但沒設密碼時，主畫面出現警示', await until(() => page.evaluate(() => !!document.getElementById('syncTokenWarning'))));
    await page.evaluate(() => document.getElementById('syncTokenSettingsBtn').click());
    await page.waitForTimeout(100);
    await page.click('#generateTokenBtn');
    const tok = await page.inputValue('#sheetToken');
    t('隨機密碼產生器會填入同步密碼', tok.length >= 16);
    await page.click('#saveSettingsBtn');
    await sleep(600);
    t('設定密碼後警示消失', await until(async () => (await page.evaluate(() => !document.getElementById('syncTokenWarning'))), 3000));
    const sentAfterToken = sent.filter(b => b.token === tok);
    t('設定密碼後的請求都會帶入同步密碼', sentAfterToken.length > 0 && sent.filter(b => b.action && b.token !== tok).every(b => b.token === ''), JSON.stringify(sent.map(b => b.token)));

    // 下載遠端
    const base = Date.now() - 100000;
    remote = { '2031-03-04': { content: '遠端內容', tags: ['雲端'], updatedAt: base } };
    await page.click('#syncBtn');
    await sleep(800);
    let e = await page.evaluate(() => appData.entries['2031-03-04']);
    t('同步會下載遠端較新的記錄', e && e.content === '遠端內容' && e.base === base, JSON.stringify(e));

    // 衝突：兩邊都自上次同步後修改，遠端較新
    await page.evaluate(() => { const b = Date.now() - 5000; appData.entries['2031-03-04'] = { content: '本機修改版本', tags: ['雲端'], updatedAt: Date.now(), base: b }; saveData(appData); });
    remote = { '2031-03-04': { content: '遠端修改版本', tags: ['雲端'], updatedAt: Date.now() + 60000 } };
    await page.evaluate(() => syncNow({ silent: true }));
    await sleep(800);
    const after = await page.evaluate(() => ({ main: appData.entries['2031-03-04'].content, conflicts: appData.conflicts.map(c => c.content) }));
    t('雙邊修改時較新者為主文、較舊版本另存衝突版本', after.main === '遠端修改版本' && after.conflicts.includes('本機修改版本'), JSON.stringify(after));
    const dump = await idbDump(page);
    t('衝突版本寫入 IndexedDB conflicts store', dump.conflicts.length === 1);

    // 本機較新 → 上傳
    remote = {};
    await page.evaluate(() => { appData.entries['2031-03-05'] = { content: '要上傳的內容', tags: ['t'], updatedAt: Date.now(), base: 0 }; saveData(appData); });
    await page.evaluate(() => syncNow({ silent: true }));
    await sleep(800);
    const batch = sent.filter(b => b.action === 'saveBatch').pop();
    t('本機待上傳的修改會以 saveBatch 送出', !!batch && batch.entries.some(x => x.date === '2031-03-05' && x.content === '要上傳的內容'));
    t('同步流程無頁面錯誤', page.errors.length === 0, page.errors.join('\n'));
    await ctx.close();
  }

  // ---------- 6. 搜尋、篩選、7 天視窗、範本片段 ----------
  console.log('回顧');
  {
    const ctx = await browser.newContext();
    const page = await newPage(ctx);
    await openApp(page);
    await page.evaluate(() => {
      const mk = (d, c, tags) => { appData.entries[d] = { content: c, tags, updatedAt: Date.now() }; };
      mk(getLocalDateString(), '今天 的工作', ['週報']);
      mk(shiftDate(getLocalDateString(), -2), '前兩天 keyword alpha', []);
      mk(shiftDate(getLocalDateString(), -30), '三十天前 keyword beta', ['舊']);
      mk(shiftDate(getLocalDateString(), 30), '三十天後', []);
      saveData(appData); renderEntryList();
    });
    await sleep(500);
    const dates = () => page.$$eval('#entryList .entry-item', els => els.map(e => e.getAttribute('data-date') || e.textContent));
    const n7 = (await dates()).length;
    await page.click('#toggleWindowBtn');
    const all = (await dates()).length;
    t('清單預設只列近 7 天，可展開全部', n7 === 2 && all === 4, `近7天=${n7} 全部=${all}`);
    await page.fill('#searchInput', 'keyword');
    await sleep(300);
    t('搜尋會自動不受 7 天限制並列出所有命中', (await dates()).length === 2);
    t('搜尋結果會高亮命中字', await page.evaluate(() => !!document.querySelector('#entryList mark.hit')));
    await page.fill('#searchInput', '');
    await sleep(300);
    await page.click('#templateBtn');
    t('範本選單列出內建範本與管理入口', (await page.locator('#templateMenu .item').count()) >= 3);
    await page.locator('#templateMenu .item').first().click();
    const len = (await page.inputValue('#content')).length;
    t('插入範本會寫入編輯器', len > 0);
    await ctx.close();
  }

  // ---------- 7. 預覽滑動手勢 ----------
  {
    const ctx = await browser.newContext({ hasTouch: true, viewport: { width: 1280, height: 800 } });
    const page = await newPage(ctx);
    await openApp(page);
    await page.evaluate(() => { appData.entries[getLocalDateString()] = { content: '今天', tags: [], updatedAt: Date.now() }; appData.entries[shiftDate(getLocalDateString(), 1)] = { content: '明天', tags: [], updatedAt: Date.now() }; saveData(appData); loadEditor(getLocalDateString()); });
    await page.waitForTimeout(200);
    t('手機版按鈕為 SVG 圖示', await page.evaluate(() => !!document.querySelector('#previewBtn svg.i use')));
    const box = await page.locator('#preview').boundingBox();
    const y = Math.min(box.y + box.height - 10, 700);
    const cdp = await ctx.newCDPSession(page);
    const swipe = async (x1, x2) => {
      await cdp.send('Input.dispatchTouchEvent', { type: 'touchStart', touchPoints: [{ x: x1, y }] });
      for (let i = 1; i <= 5; i++) await cdp.send('Input.dispatchTouchEvent', { type: 'touchMove', touchPoints: [{ x: x1 + (x2 - x1) * i / 5, y }] });
      await cdp.send('Input.dispatchTouchEvent', { type: 'touchEnd', touchPoints: [] });
      await page.waitForTimeout(200);
    };
    // 起點與終點都要落在預覽區內，觸控事件才會進到 #preview
    const x0 = box.x + box.width / 2, x1 = x0 + 160, x2 = x0 - 160;
    await swipe(x0, x1);
    t('預覽向右滑切到前一天', await page.evaluate(() => currentDate === shiftDate(getLocalDateString(), -1)));
    await swipe(x1, x0);
    t('預覽向左滑切回後一天', await page.evaluate(() => currentDate === getLocalDateString()));
    await page.evaluate(() => setPreview(false));
    await swipe(x0, x1);
    t('編輯模式不啟用滑動切換', await page.evaluate(() => currentDate === getLocalDateString()));
    await page.evaluate(() => loadEditor(getLocalDateString()));
    await swipe(x0, x0 + 40);
    t('位移太短（小於 60px）不切換', await page.evaluate(() => currentDate === getLocalDateString()));
    await ctx.close();
  }

  // ---------- 8. 深色主題、敏感欄位、提醒 ----------
  console.log('外觀與提醒');
  {
    const ctx = await browser.newContext({ permissions: ['notifications'] });
    const page = await newPage(ctx);
    await openApp(page);
    await openSettings(page);
    await page.fill('#apiKey', 'k-123');
    t('設定開啟時敏感欄位預設遮蔽', await page.evaluate(() => document.getElementById('apiKey').type === 'password'));
    await page.click('#toggleApiKey');
    t('眼睛圖示可切換為明文', await page.evaluate(() => document.getElementById('apiKey').type === 'text'));
    await page.click('#closeSettingsBtn');
    await openSettings(page);
    t('重新開啟設定一律回到隱藏', await page.evaluate(() => document.getElementById('apiKey').type === 'password'));
    await page.selectOption('#themeSelect', 'dark');
    await page.check('#reminderEnabled');
    await page.fill('#reminderTime', '21:30');
    await page.click('#saveSettingsBtn');
    await sleep(600);
    t('深色主題立即套用', await page.evaluate(() => document.documentElement.getAttribute('data-theme') === 'dark'));
    const s = (await idbDump(page)).meta.find(m => m.key === 'settings').value;
    t('提醒設定持久化於 IndexedDB', s.reminderEnabled === true && s.reminderTime === '21:30');
    t('備份匯出時不含主題偏好', await page.evaluate(() => { const b = buildBackup(); return b.settings.theme === undefined && !JSON.stringify(b).includes('"theme"'); }));
    await page.reload(); await page.waitForFunction(() => window.__dwlStorageReady === true);
    t('重新載入後主題保留', await page.evaluate(() => document.documentElement.getAttribute('data-theme') === 'dark'));
    t('主題流程無頁面錯誤', page.errors.length === 0, page.errors.join('\n'));
    await ctx.close();
  }

  // ---------- 9. Service Worker 與離線 ----------
  console.log('PWA');
  {
    const ctx = await browser.newContext();
    const page = await newPage(ctx);
    await openApp(page);
    t('頁面受 Service Worker 控制', await until(() => page.evaluate(() => !!navigator.serviceWorker.controller), 8000));
    const reg = await page.evaluate(async () => { const r = await navigator.serviceWorker.getRegistration(); return r ? r.active?.state || 'no-active' : 'none'; });
    t('Service Worker 已啟用', reg === 'activated', reg);
    const keys = await page.evaluate(() => caches.keys());
    t('快取名稱與 sw.js 版本一致', keys.includes('daily-work-log-v4'), JSON.stringify(keys));
    await page.evaluate(() => navigator.serviceWorker.ready);
    await sleep(1500);
    await ctx.setOffline(true);
    const reloadOk = (await page.reload()) !== null;
    t('離線時仍可開啟 App', reloadOk && await page.waitForFunction(() => window.__dwlStorageReady === true, null, { timeout: 8000 }).then(() => true).catch(() => false));
    await page.fill('#content', '離線輸入');
    await sleep(1500);
    t('離線時仍可編輯並儲存到 IndexedDB', await page.evaluate(() => document.getElementById('saveStatus').textContent === '已自動儲存' && appData.entries[getLocalDateString()].content === '離線輸入'));
    await ctx.setOffline(false);
    await ctx.close();
  }

  // ---------- 10. 根目錄導向 ----------
  {
    const ctx = await browser.newContext();
    const page = await newPage(ctx);
    await page.goto(`http://localhost:${ROOT_PORT}/`);
    await page.waitForFunction(() => location.pathname.endsWith('/web/'), null, { timeout: 5000 }).catch(() => {});
    t('根路徑會導向 web/', page.url().endsWith('/web/'), page.url());
    await ctx.close();
  }

  const failed = results.filter(r => !r.ok);
  console.log(`\n${failed.length ? `FAILED  ${failed.length} 項未通過\n` : ''}${results.length - failed.length}/${results.length} 項通過`);
  return failed.length ? 1 : 0;
}

main().then(code => process.exit(code)).catch(e => { console.error(e); process.exit(1); }).finally(async () => {
  if (browser) await browser.close();
  server.kill(); rootServer.kill();
});
