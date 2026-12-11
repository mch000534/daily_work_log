#!/usr/bin/env node
// 靜態不變式檢查（零依賴，只需 Node.js 18 以上）。用法：node tests/check.mjs
// 涵蓋：內嵌腳本語法、DOM id 引用、SVG symbol／<use> 對應、外來屬性殘留、介面無 emoji、
// Web／iOS 的 Apps Script 範本與備份格式一致、PWA 檔案齊全、README 線上網址。
// 瀏覽器實際互動請另跑 tests/e2e.cjs（需要 Playwright）。

import { readFileSync, writeFileSync, existsSync, mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join, dirname, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';
import { spawnSync } from 'node:child_process';

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const read = p => readFileSync(join(ROOT, p), 'utf8');
const html = read('web/index.html');

let failed = 0;
let passed = 0;
function check(name, ok, detail = '') {
  if (ok) { passed++; console.log(`  ok    ${name}`); }
  else { failed++; console.log(`  FAIL  ${name}${detail ? `\n        ${detail}` : ''}`); }
}

// 1. 內嵌腳本語法（三段 JS + Apps Script 範本）
console.log('腳本語法');
const gas = html.match(/<script type="text\/plain" id="gasSource">([\s\S]*?)<\/script>/);
const scripts = [...html.matchAll(/<script([^>]*)>([\s\S]*?)<\/script>/g)]
  .map(m => ({ attrs: m[1], code: m[2] }))
  .filter(s => !/type="text\/plain"/.test(s.attrs));
const tmp = mkdtempSync(join(tmpdir(), 'dwl-check-'));
try {
  scripts.forEach((s, i) => {
    const f = join(tmp, `script-${i}.js`);
    writeFileSync(f, s.code);
    const r = spawnSync(process.execPath, ['--check', f], { encoding: 'utf8' });
    check(`內嵌腳本 ${i + 1}/${scripts.length} 可解析`, r.status === 0, (r.stderr || '').split('\n').slice(0, 4).join('\n'));
  });
  const gasBlock = html.match(/<script type="text\/plain" id="gasSource">([\s\S]*?)<\/script>/);
  if (gasBlock) {
    const f = join(tmp, 'gas.js');
    writeFileSync(f, gasBlock[1]);
    const r = spawnSync(process.execPath, ['--check', f], { encoding: 'utf8' });
    check('Apps Script 範本可解析', r.status === 0, (r.stderr || '').split('\n').slice(0, 4).join('\n'));
  } else check('Apps Script 範本存在', false);
  const sw = spawnSync(process.execPath, ['--check', join(ROOT, 'web/sw.js')], { encoding: 'utf8' });
  check('web/sw.js 可解析', sw.status === 0, sw.stderr);
} finally {
  rmSync(tmp, { recursive: true, force: true });
}

// 2. DOM id 引用：$('x')、getElementById('x')、querySelector('#x') 都要有對應元素（含 JS 動態建立者）
console.log('DOM id');
const staticIds = new Set([...html.matchAll(/\sid="([^"]+)"/g)].map(m => m[1]));
const js = scripts.map(s => s.code).join('\n');
const dynamicIds = new Set(
    [...js.matchAll(/\bid="([a-zA-Z][\w-]*)"/g)].map(m => m[1]).concat(
    [...js.matchAll(/\bid=\\?"([a-zA-Z][\w-]*)\\?"/g)].map(m => m[1]),
    // JS 以 createElement 建立後再指定 .id = '...' 的元素
    [...js.matchAll(/\.id = '([a-zA-Z][\w-]*)'/g)].map(m => m[1])));
const known = new Set([...staticIds, ...dynamicIds]);
const refs = new Map();
for (const m of js.matchAll(/\$\('([\w-]+)'\)/g)) refs.set(m[1], (refs.get(m[1]) || 0) + 1);
for (const m of js.matchAll(/getElementById\('([\w-]+)'\)/g)) refs.set(m[1], (refs.get(m[1]) || 0) + 1);
for (const m of js.matchAll(/querySelector(?:All)?\('#([\w-]+)'\)/g)) refs.set(m[1], (refs.get(m[1]) || 0) + 1);
const missingIds = [...refs.keys()].filter(id => !known.has(id));
check(`DOM id 引用皆有定義（共 ${refs.size} 個）`, missingIds.length === 0, `缺少：${missingIds.join('、')}`);
const dupIds = {};
for (const m of html.matchAll(/\sid="([^"]+)"/g)) dupIds[m[1]] = (dupIds[m[1]] || 0) + 1;
const dups = Object.entries(dupIds).filter(([, n]) => n > 1).map(([k]) => k);
check('靜態 HTML 無重複 id', dups.length === 0, `重複：${dups.join('、')}`);

// 3. SVG symbol／<use>
console.log('圖示');
const symbols = new Set([...html.matchAll(/<symbol id="([^"]+)"/g)].map(m => m[1]));
const used = new Set([...html.matchAll(/<use href="#(i-[\w-]+)"/g)].map(m => m[1]));
for (const m of js.matchAll(/#(i-[\w-]+)['"`]/g)) used.add(m[1]);
for (const m of js.matchAll(/'i-[\w-]+'/g)) used.add(m[0].slice(1, -1));
const missingSymbols = [...used].filter(id => !symbols.has(id));
check(`<use> 引用皆有 symbol（共 ${used.size} 個）`, missingSymbols.length === 0, `缺少：${missingSymbols.join('、')}`);

// 4. 原始碼衛生
console.log('原始碼衛生');
const stray = (html.match(/data-page-node-id=/g) || []).length;
check('index.html 無 data-page-node-id 殘留屬性', stray === 0, `共 ${stray} 個`);
const emoji = [...new Set([...html].filter(c => {
  const cp = c.codePointAt(0);
  return (cp >= 0x1F300 && cp <= 0x1FAFF) || (cp >= 0x2600 && cp <= 0x27BF);
}))];
check('index.html 介面無 emoji', emoji.length === 0, `出現：${emoji.join(' ')}`);
check('sw.js 與 index.html 均無 debugger / TODO / FIXME', !/\b(debugger|TODO|FIXME)\b/.test(html + read('web/sw.js')));

// 5. Web／iOS 一致性
console.log('Web／iOS 一致性');
const gasText = gas ? gas[1].trim() : '';
const swift = read('daily_work_log/daily_work_log/GASSource.swift');
const swiftGas = (swift.match(/#"""([\s\S]*?)"""#/) || [, ''])[1].trim();
check('Apps Script 範本與 iOS GASSource.swift 完全相同', gasText.length > 0 && gasText === swiftGas,
  `Web ${gasText.length} 字元／iOS ${swiftGas.length} 字元`);
const backupSwift = read('daily_work_log/daily_work_log/Backup.swift');
check('兩端備份格式皆為 dailyWorkLogBackup v3',
  /_format: 'dailyWorkLogBackup'/.test(html) && /_version: 3/.test(html) &&
  /_format = "dailyWorkLogBackup"/.test(backupSwift) && /_version = 3/.test(backupSwift));
const backupFn = html.slice(html.indexOf('function buildBackup()'), html.indexOf('function downloadBackup()'));
check('Web 備份排除 API Key、同步密碼與同步網址', backupFn.length > 0 && !/apiKey|sheetToken|sheetUrl/.test(backupFn));

// 6. PWA 檔案
console.log('PWA');
const swText = read('web/sw.js');
const shell = JSON.parse(swText.match(/const SHELL = (\[[^\]]*\])/)[1].replace(/'/g, '"'));
const missingFiles = shell.filter(p => p !== './' && !existsSync(join(ROOT, 'web', p)));
check('sw.js 預快取清單的檔案都存在', missingFiles.length === 0, `缺少：${missingFiles.join('、')}`);
const manifest = JSON.parse(read('web/manifest.webmanifest'));
const missingIcons = manifest.icons.filter(i => !existsSync(join(ROOT, 'web', i.src))).map(i => i.src);
check('manifest 圖示都存在', missingIcons.length === 0, `缺少：${missingIcons.join('、')}`);
for (const rel of ['manifest', 'icon', 'apple-touch-icon']) {
  const m = html.match(new RegExp(`<link rel="${rel}" href="([^"]+)"`));
  check(`<link rel="${rel}"> 指向的檔案存在`, !!m && existsSync(join(ROOT, 'web', m[1])));
}
check('index.html 有註冊 Service Worker', /serviceWorker\.register\(/.test(html));

// 7. 文件
console.log('文件');
const readme = read('README.md');
check('README 線上網址指向 /web/', /https:\/\/mch000534\.github\.io\/daily_work_log\/web\//.test(readme));
check('README 標明需 Xcode 27.2 以上', /Xcode 27\.2/.test(readme));
check('根目錄 index.html 導向 web/', existsSync(join(ROOT, 'index.html')) && /web\/?["']/.test(read('index.html')));

console.log(`\n${failed ? `FAILED  ${failed} 項未通過，` : ''}${passed} 項通過`);
process.exit(failed ? 1 : 0);
