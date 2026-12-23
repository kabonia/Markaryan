// Error reports from the app: what broke, on which screen, app version. Forwarded to the owner's Telegram chat
// (TELEGRAM_BOT_TOKEN + TELEGRAM_CHAT_ID) and kept in DATA_DIR/reports.log. No personal data is accepted.
import fs from 'node:fs';
import path from 'node:path';
import { config } from './config.js';
import { ApiError, request } from './util.js';
import { trimLog } from './files.js';
import { limiter } from './guard.js';

const env = process.env;
const recent = limiter({ max: 20, ms: 3_600_000 }); // с одного адреса
const file = () => path.join(config.dataDir, 'reports.log');
const clean = (value, max) => String(value ?? '').replace(/[\u0000-\u001f]/g, ' ').trim().slice(0, max);

export async function report(body, ip) {
  if (!recent.take(ip)) throw new ApiError(429, 'Слишком много отчётов.');

  const item = {
    at: new Date().toISOString(),
    screen: clean(body?.screen, 80),
    action: clean(body?.action, 120),
    error: clean(body?.error, 600),
    autoFixed: Boolean(body?.autoFixed),
    appVersion: clean(body?.appVersion, 30),
    device: clean(body?.device, 40),
  };
  if (!item.error) throw new ApiError(400, 'Нет описания ошибки.');
  fs.mkdirSync(config.dataDir, { recursive: true });
  fs.appendFileSync(file(), JSON.stringify(item) + '\n');

  const token = env.TELEGRAM_BOT_TOKEN, chat = env.TELEGRAM_CHAT_ID;
  let telegram = false;
  if (token && chat) {
    // В Telegram — только «ошибка на экране X» (SUPPORT_TELEGRAM=full — с текстом ошибки); целиком — в reports.log.
    const text = process.env.SUPPORT_TELEGRAM !== 'full'
      ? `⚠️ СтройПлан 3D: ошибка на экране «${item.screen || '—'}»${item.autoFixed ? ' (исправлена автоматически)' : ''} · версия ${item.appVersion || '—'}`
      : [
      `⚠️ СтройПлан 3D: ошибка${item.autoFixed ? ' (исправлена автоматически)' : ''}`,
      `Экран: ${item.screen || '—'}`,
      item.action ? `Действие: ${item.action}` : '',
      `Ошибка: ${item.error}`,
      `Версия: ${item.appVersion || '—'} · ${item.device || 'iPhone'}`,
    ].filter(Boolean).join('\n');
    try {
      const response = await request(`https://api.telegram.org/bot${token}/sendMessage`, {
        method: 'POST', headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ chat_id: chat, text, disable_web_page_preview: true }),
      }, 15_000);
      telegram = response.ok;
    } catch { telegram = false; }
  }
  return { ok: true, telegram };
}

/** Журнал ошибок — не больше 20 МБ: старые строки уже никому не нужны. */
export const cleanup = () => trimLog(file(), 20 * 1024 * 1024);
