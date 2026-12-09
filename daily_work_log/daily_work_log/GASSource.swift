//
//  GASSource.swift
//  daily_work_log
//
//  Google Apps Script 同步程式碼，與 Web 版 index.html 內的範本完全相同。
//  修改時請同步更新 web/index.html 的 gasSource 範本，並提醒使用者重新部署。
//

enum GASSource {
    static let code = #"""
// 同步密碼：請改成自己的密碼，並填入 App「設定 → 同步密碼」。留空＝不驗證（不建議）
const TOKEN = '';

function out(obj) {
  return ContentService.createTextOutput(JSON.stringify(obj)).setMimeType(ContentService.MimeType.JSON);
}

function getSheet() {
  return SpreadsheetApp.getActiveSpreadsheet().getSheets()[0];
}

// 統一轉成 YYYY-MM-DD
function toISODate(val) {
  if (!val) return '';
  if (val instanceof Date && !isNaN(val.getTime())) {
    return Utilities.formatDate(val, Session.getScriptTimeZone(), 'yyyy-MM-dd');
  }
  const str = String(val).trim();
  let m = str.match(/(\d{4})年(\d{1,2})月(\d{1,2})日/);
  if (m) return m[1] + '-' + ('0' + m[2]).slice(-2) + '-' + ('0' + m[3]).slice(-2);
  m = str.match(/(\d{4})-(\d{1,2})-(\d{1,2})/);
  if (m) return m[1] + '-' + ('0' + m[2]).slice(-2) + '-' + ('0' + m[3]).slice(-2);
  const d = new Date(str);
  if (!isNaN(d.getTime())) return Utilities.formatDate(d, Session.getScriptTimeZone(), 'yyyy-MM-dd');
  return '';
}

function toMillis(v) {
  if (v instanceof Date) return v.getTime();
  const n = new Date(v).getTime();
  return isNaN(n) ? 0 : n;
}

// 直接在試算表手動編輯「日期／內容／標籤」時，自動更新第 4 欄的更新時間（簡易觸發器，不需另外設定）
function onEdit(e) {
  const r = e.range;
  if (r.getSheet().getIndexInSpreadsheet() !== 1 || r.getRow() < 2 || r.getColumn() > 3) return;
  const now = new Date();
  const stamps = [];
  for (let i = 0; i < r.getNumRows(); i++) stamps.push([now]);
  r.getSheet().getRange(r.getRow(), 4, r.getNumRows(), 1).setValues(stamps);
}

function doPost(e) {
  const lock = LockService.getScriptLock();
  try { lock.waitLock(20000); }
  catch (err) { return out({ status: 'error', message: '伺服器忙碌，請稍後再試' }); }
  try {
    const data = JSON.parse(e.postData.contents);
    if (TOKEN && data.token !== TOKEN) return out({ status: 'error', message: '同步密碼錯誤' });
    const sheet = getSheet();
    const lastRow = sheet.getLastRow();
    const rows = lastRow >= 2 ? sheet.getRange(2, 1, lastRow - 1, 4).getValues() : [];
    const action = data.action || 'save';

    if (action === 'load') {
      const entries = {};
      rows.forEach(row => {
        const date = toISODate(row[0]);
        if (!date) return;
        const content = (row[1] || '').toString().trim();
        const tagsStr = (row[2] || '').toString().trim();
        const ts = toMillis(row[3]);
        const prev = entries[date];
        if (prev && prev.updatedAt > ts) return;        // 重複日期取較新者
        entries[date] = {
          content: content,
          tags: tagsStr ? tagsStr.split(/[、,，]/).map(s => s.trim()).filter(Boolean) : [],
          updatedAt: ts,
          deleted: !content && !tagsStr                    // 已刪除的記錄也回傳，才能同步刪除
        };
      });
      return out({ status: 'ok', entries: entries, serverTime: Date.now() });
    }

    // 日期 → 列號、目前的更新時間
    const rowOf = {}, tsOf = {};
    rows.forEach((row, i) => {
      const d = toISODate(row[0]);
      if (d && !rowOf[d]) { rowOf[d] = i + 2; tsOf[d] = toMillis(row[3]); }
    });

    // 寫入單筆：以「更新時間較新者為準」，較舊的請求不會覆蓋表單內較新的資料
    function upsert(item) {
      const date = toISODate(item.date);
      if (!date) return { date: '', result: 'invalid' };
      const isDel = item.deleted === true;
      const content = isDel ? '' : (item.content || '').toString().trim();
      const tagsArr = Array.isArray(item.tags) ? item.tags : (item.tags ? String(item.tags).split(/[、,，]/) : []);
      const tagsTrim = isDel ? '' : tagsArr.map(s => String(s).trim()).filter(Boolean).join('、');
      if (!isDel && !content && !tagsTrim) return { date: date, result: 'skipped' };
      const t = Number(item.updatedAt) > 0 ? Number(item.updatedAt) : Date.now();
      if (rowOf[date]) {
        if (item.updatedAt && tsOf[date] > t) return { date: date, result: 'stale' };
        sheet.getRange(rowOf[date], 1, 1, 4).setValues([[date, content, tagsTrim, new Date(t)]]);
        tsOf[date] = t;
        return { date: date, result: isDel ? 'deleted' : 'updated' };
      }
      if (isDel) return { date: date, result: 'skipped' };
      sheet.appendRow([date, content, tagsTrim, new Date(t)]);
      rowOf[date] = sheet.getLastRow(); tsOf[date] = t;
      return { date: date, result: 'added' };
    }

    if (action === 'saveBatch') {
      const items = Array.isArray(data.entries) ? data.entries : [];
      return out({ status: 'ok', results: items.map(upsert) });
    }

    // save（單筆，相容舊版）
    const r = upsert(data);
    if (r.result === 'invalid') return out({ status: 'error', message: '無效日期' });
    return out({ status: 'ok', date: r.date, result: r.result, skipped: r.result === 'skipped', stale: r.result === 'stale' });
  } catch (err) {
    return out({ status: 'error', message: err.toString() });
  } finally {
    lock.releaseLock();
  }
}
"""#
}
