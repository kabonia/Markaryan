// Вместо ЮKassa — для тестов маршрутов: подключается к серверу через NODE_OPTIONS=--import. Состояние платежа тест пишет
// в файл FAKE_YOOKASSA ({ status, paid, cancellation_details }), созданные платежи дописываются в него же.
import fs from 'node:fs';

const file = process.env.FAKE_YOOKASSA, real = globalThis.fetch;
const read = () => { try { return JSON.parse(fs.readFileSync(file, 'utf8')); } catch { return {}; } };
const json = (body) => new Response(JSON.stringify(body), { status: 200, headers: { 'Content-Type': 'application/json' } });
globalThis.fetch = async (url, options = {}) => {
  const address = String(url);
  if (!address.startsWith('https://api.yookassa.ru/v3/payments')) return real(url, options);
  const state = read();
  if (options.method === 'POST') {
    const id = `2f1e4c5d-000f-5000-9000-${String((state.made?.length || 0) + 1).padStart(12, '0')}`;
    const made = { id, ...JSON.parse(options.body) };
    fs.writeFileSync(file, JSON.stringify({ ...state, made: [...(state.made || []), made] }));
    return json({ id, status: 'pending', confirmation: { confirmation_url: `https://bank.invalid/pay/${id}` } });
  }
  const payment = state.made?.find((p) => address.endsWith(p.id));
  fs.writeFileSync(file, JSON.stringify({ ...state, asked: (state.asked || 0) + 1 }));
  return json({ id: payment?.id, metadata: payment?.metadata, amount: payment?.amount, status: state.status || 'pending', paid: state.paid === true, cancellation_details: state.cancellation_details, payment_method: state.payment_method });
};
