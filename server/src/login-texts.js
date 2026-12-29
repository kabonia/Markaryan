// Письмо с кодом для входа на четырёх языках приложения.
import { APP } from './page-kit.js';

const TEXTS = {
  ru: { subject: '%s — код для входа', title: 'Ваш код для входа', note: 'Введите его в приложении. Код действует 10 минут.', other: 'Если вы не входили в приложение, ничего делать не нужно. Никому не говорите этот код.' },
  en: { subject: '%s is your sign-in code', title: 'Your sign-in code', note: 'Enter it in the app. The code works for 10 minutes.', other: "If you didn't try to sign in, you can ignore this email. Don't share the code with anyone." },
  es: { subject: '%s es su código de acceso', title: 'Su código de acceso', note: 'Escríbalo en la aplicación. El código vale 10 minutos.', other: 'Si no ha intentado entrar, no tiene que hacer nada. No comparta el código con nadie.' },
  zh: { subject: '%s 是您的登录验证码', title: '您的登录验证码', note: '请在应用中输入。验证码 10 分钟内有效。', other: '如果不是您本人操作，请忽略此邮件。请勿将验证码告诉任何人。' },
};

/** Тема, текст и вид письма. Код — в теме: его видно в уведомлении, не открывая письма. */
export function codeMail(code, lang) {
  const known = TEXTS[lang] ? lang : 'en', t = TEXTS[known];
  const html = `<!doctype html><html lang="${known}"><body style="margin:0;background:#f4f4f2;font-family:-apple-system,'Segoe UI',Roboto,Arial,sans-serif;color:#17181a">`
    + '<table role="presentation" width="100%" cellpadding="0" cellspacing="0"><tr><td align="center" style="padding:32px 16px">'
    + '<table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="max-width:440px;background:#ffffff;border-radius:20px"><tr><td style="padding:32px 28px">'
    + `<div style="font-size:16px;font-weight:700">${APP[known]}</div>`
    + `<div style="font-size:24px;font-weight:700;padding-top:24px">${t.title}</div>`
    + `<div style="margin:20px 0;padding:18px 0;background:#ffc400;border-radius:14px;text-align:center;font-size:36px;font-weight:700;letter-spacing:8px">${code}</div>`
    + `<div style="font-size:16px;line-height:1.5">${t.note}</div>`
    + `<div style="font-size:14px;line-height:1.5;color:#5c5e63;padding-top:16px">${t.other}</div>`
    + '</td></tr></table></td></tr></table></body></html>';
  return { subject: t.subject.replace('%s', code), text: `${t.title}: ${code}\n\n${t.note}\n\n${t.other}\n\n${APP[known]}`, html };
}
