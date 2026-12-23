// Названия разделов приложения в текстах ошибок. В новой расстановке экранов «Тарифы и баланс» стали «Кредитами», а «Поддержка» —
// «Написать нам»: новым сборкам — новые названия, прежним — как у них на экране. В коде сервера тексты пишутся с прежними.
const RENAMED = [['«Тарифы и баланс»', '«Кредиты»'], ['«Поддержка»', '«Написать нам»']];
/** С какой сборки расстановка новая: номер сборки в TestFlight — номер запуска выпуска + 200, последняя прежняя — 295.
 *  Приложение может сказать об этом и само — заголовком X-App-Places. */
const PLACES_BUILD = () => Number(process.env.PLACES_BUILD || 296);
const isNew = (req, build) => Boolean(req.headers['x-app-places']) || build >= PLACES_BUILD();

/** Тело ответа с ошибкой — словами этой версии приложения. */
export function sectionNames(body, req, build) {
  if (typeof body?.error !== 'string' || !isNew(req, build)) return body;
  return { ...body, error: RENAMED.reduce((text, [from, to]) => text.replaceAll(from, to), body.error) };
}
