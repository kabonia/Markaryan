// Чьи задания и когда закончились — в памяти, чтобы «Что нового» (news.js) не читало папки с диска. С диска собирается один
// раз, дальше меняется вместе с записями заданий.

import * as aliases from './aliases.js';

/** `dir()` — папка данных, `all()` — сохранённые задания, `end(job)` — { kind, title, status, at }; null — задание ещё идёт. */
export function endings(dir, all, end) {
  let known = null, at = null;
  const put = (job) => { const e = end(job); if (e) known.set(job.id, { installId: job.installId, id: job.id, ...e }); else known.delete(job.id); };
  const build = (jobs) => { known = new Map(); at = dir(); for (const job of jobs) put(job); };
  const ready = () => known && at === dir();
  return {
    build,
    note(job) { if (ready()) put(job); },
    drop(id) { known?.delete(id); },
    since(installId, time) {
      if (!ready()) build(all());
      return [...known.values()].filter((e) => aliases.resolve(e.installId) === installId && Date.parse(e.at) > time).map(({ installId: _, ...e }) => e);
    },
  };
}
