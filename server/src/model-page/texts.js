// Слова страниц «3D‑модель» и «Прогулка» — на языке приложения, которое сделало ссылку: ru, en, es, zh.

/** Имя приложения на каждом языке (InfoPlist.xcstrings). */
export const APP = { ru: 'СтройПлан 3D', en: 'BuildPlan 3D', es: 'PlanObra 3D', zh: '建筑规划 3D' };
export const LOCALE = { ru: 'ru-RU', en: 'en-US', es: 'es-ES', zh: 'zh-CN' };

/** Язык приложения («zh-Hans» → zh): не сказан — русский, незнакомый — английский. */
export function languageOf(value) {
  const code = String(value ?? '').trim().toLowerCase().split(/[-_;,]/)[0];
  return !code ? 'ru' : Object.hasOwn(APP, code) ? code : 'en';
}

export const number = (lang, v, digits = 2) => Number(v).toLocaleString(LOCALE[lang], { minimumFractionDigits: digits, maximumFractionDigits: digits });
/** «22 января 2027» без «г.»: дата стоит и в конце предложения. */
export const day = (lang, iso) => new Date(iso).toLocaleDateString(LOCALE[lang], { day: 'numeric', month: 'long', year: 'numeric', timeZone: 'Europe/Moscow' }).replace(/\s*г\.$/, '');

export const MODEL = {
  ru: {
    over: '3D‑модель', untitled: '3D‑модель', about: 'Покрутите модель пальцем или мышью — приложение не нужно.',
    length: 'длина, м', width: 'ширина, м', height: 'высота, м', ceiling: 'потолок, м', metres: 'м',
    inside: 'Длина и ширина — от стены до стены.', cut: 'Стены срезаны, чтобы было видно внутри.',
    place: 'Поставить в комнате', placeHouse: 'Поставить перед собой', placeNote: 'Модель встанет рядом через камеру телефона.',
    noAR: 'Этот телефон не умеет ставить модель в комнату — крутите её здесь.',
    download: 'Скачать', size: (v) => `${v} МБ`, usdz: 'USDZ для iPhone, iPad и Mac', glb: 'GLB для Android, Windows и Blender',
    top: 'Сверху', sizes: 'Размеры', roof: 'Без крыши', ceiling3D: 'С потолком',
    full: 'Во весь экран', back: 'Свернуть', view: '3D‑модель: вращайте стрелками, приближайте плюсом и минусом',
    hintTouch: 'Крутите пальцем, приближайте двумя', hintMouse: 'Крутите мышью, приближайте колесом',
    loading: 'Загружаем модель', show: 'Показать в 3D',
    failed: 'Модель не загрузилась. Проверьте интернет.', again: 'Повторить',
    weak: 'Этот браузер не показывает 3D. Откройте ссылку в Chrome или Safari либо скачайте файл.', weakPicture: 'Это снимок: 3D в этом браузере не открылось. Попробуйте Chrome или Safari либо скачайте файл.',
    old: 'Повернуть эту модель можно на iPhone и iPad. Здесь — файл для скачивания.', oldPicture: 'Это снимок. Повернуть модель можно на iPhone и iPad, здесь её можно скачать.',
    oldPhone: 'Нажмите «Поставить в комнате» — модель откроется, её можно крутить.',
    noScript: 'Чтобы крутить модель, включите JavaScript. Файл можно скачать и так.',
    until: (d) => `Ссылка открывается до ${d}.`, made: 'Сделано в приложении',
  },
  en: {
    over: '3D model', untitled: '3D model', about: 'Turn the model with your finger or mouse — no app needed.',
    length: 'length, m', width: 'width, m', height: 'height, m', ceiling: 'ceiling, m', metres: 'm',
    inside: 'Length and width are measured wall to wall.', cut: 'The walls are cut down so you can see inside.',
    place: 'Place it in your room', placeHouse: 'Place it in front of you', placeNote: 'The model appears next to you through the phone camera.',
    noAR: 'This phone cannot place the model in a room — turn it here.',
    download: 'Download', size: (v) => `${v} MB`, usdz: 'USDZ for iPhone, iPad and Mac', glb: 'GLB for Android, Windows and Blender',
    top: 'Top view', sizes: 'Dimensions', roof: 'No roof', ceiling3D: 'With ceiling',
    full: 'Full screen', back: 'Exit full screen', view: '3D model: turn with the arrow keys, zoom with plus and minus',
    hintTouch: 'Drag to turn, pinch to zoom', hintMouse: 'Drag to turn, scroll to zoom',
    loading: 'Loading the model', show: 'Show in 3D',
    failed: 'The model did not load. Check your connection.', again: 'Try again',
    weak: 'This browser cannot show 3D. Open the link in Chrome or Safari, or download the file.', weakPicture: 'This is a picture: 3D did not open in this browser. Try Chrome or Safari, or download the file.',
    old: 'You can turn this model on an iPhone or iPad. Here you can download the file.', oldPicture: 'This is a picture. You can turn the model on an iPhone or iPad, and download it here.',
    oldPhone: 'Tap “Place it in your room” — the model opens and you can turn it.',
    noScript: 'Turn on JavaScript to rotate the model. You can download the file without it.',
    until: (d) => `The link works until ${d}.`, made: 'Made with',
  },
  es: {
    over: 'Modelo 3D', untitled: 'Modelo 3D', about: 'Gire el modelo con el dedo o el ratón: no hace falta la aplicación.',
    length: 'largo, m', width: 'ancho, m', height: 'alto, m', ceiling: 'techo, m', metres: 'm',
    inside: 'El largo y el ancho se miden de pared a pared.', cut: 'Las paredes están recortadas para ver el interior.',
    place: 'Colocar en la habitación', placeHouse: 'Colocar delante de usted', placeNote: 'El modelo aparece a su lado a través de la cámara del teléfono.',
    noAR: 'Este teléfono no puede colocar el modelo en la habitación: gírelo aquí.',
    download: 'Descargar', size: (v) => `${v} MB`, usdz: 'USDZ para iPhone, iPad y Mac', glb: 'GLB para Android, Windows y Blender',
    top: 'Desde arriba', sizes: 'Medidas', roof: 'Sin tejado', ceiling3D: 'Con techo',
    full: 'Pantalla completa', back: 'Salir de pantalla completa', view: 'Modelo 3D: gire con las flechas, acerque con más y menos',
    hintTouch: 'Arrastre para girar, pellizque para acercar', hintMouse: 'Arrastre para girar, use la rueda para acercar',
    loading: 'Cargando el modelo', show: 'Ver en 3D',
    failed: 'El modelo no se ha cargado. Compruebe la conexión.', again: 'Reintentar',
    weak: 'Este navegador no muestra 3D. Abra el enlace en Chrome o Safari, o descargue el archivo.', weakPicture: 'Esto es una imagen: el 3D no se ha abierto en este navegador. Pruebe con Chrome o Safari, o descargue el archivo.',
    old: 'Este modelo se puede girar en un iPhone o iPad. Aquí puede descargar el archivo.', oldPicture: 'Esto es una imagen. El modelo se puede girar en un iPhone o iPad; aquí puede descargarlo.',
    oldPhone: 'Pulse «Colocar en la habitación»: el modelo se abrirá y podrá girarlo.',
    noScript: 'Active JavaScript para girar el modelo. El archivo se puede descargar igualmente.',
    until: (d) => `El enlace funciona hasta el ${d}.`, made: 'Hecho con',
  },
  zh: {
    over: '3D 模型', untitled: '3D 模型', about: '用手指或鼠标旋转模型，无需安装应用。',
    length: '长，米', width: '宽，米', height: '高，米', ceiling: '层高，米', metres: '米',
    inside: '长和宽为墙到墙的净尺寸。', cut: '墙体已截短，方便看到室内。',
    place: '放到房间里看看', placeHouse: '放到眼前看看', placeNote: '通过手机相机，模型会出现在您身边。',
    noAR: '这部手机无法把模型放到房间里，请在这里旋转查看。',
    download: '下载', size: (v) => `${v} MB`, usdz: 'USDZ，适用于 iPhone、iPad 和 Mac', glb: 'GLB，适用于安卓、Windows 和 Blender',
    top: '俯视', sizes: '尺寸', roof: '去掉屋顶', ceiling3D: '显示天花板',
    full: '全屏', back: '退出全屏', view: '3D 模型：方向键旋转，加减键缩放',
    hintTouch: '单指旋转，双指缩放', hintMouse: '拖动旋转，滚轮缩放',
    loading: '正在加载模型', show: '查看 3D',
    failed: '模型未能加载，请检查网络。', again: '重试',
    weak: '此浏览器无法显示 3D。请用 Chrome 或 Safari 打开链接，或下载文件。', weakPicture: '这是一张图片：此浏览器无法打开 3D。请试试 Chrome 或 Safari，或下载文件。',
    old: '此模型可在 iPhone 和 iPad 上旋转查看，在这里可下载文件。', oldPicture: '这是一张图片。模型可在 iPhone 和 iPad 上旋转查看，在这里可下载。',
    oldPhone: '点按“放到房间里看看”，即可打开并旋转模型。',
    noScript: '启用 JavaScript 后即可旋转模型，不启用也能下载文件。',
    until: (d) => `链接有效期至${d}。`, made: '制作工具：',
  },
};

export const WALK = {
  ru: { over: 'Прогулка по дизайну', views: 'Виды из 3D', untitled: 'Прогулка', hint: 'Листайте пальцем — или кадры сменятся сами', pause: 'Пауза', play: 'Смотреть', next: 'Дальше', previous: 'Назад', frame: (n, all) => `Кадр ${n} из ${all}`, until: (d) => `Ссылка открывается до ${d}.`, made: 'Сделано в приложении' },
  en: { over: 'Design walkthrough', views: 'Views from the 3D model', untitled: 'Walkthrough', hint: 'Swipe — or the pictures change by themselves', pause: 'Pause', play: 'Play', next: 'Next', previous: 'Back', frame: (n, all) => `Picture ${n} of ${all}`, until: (d) => `The link works until ${d}.`, made: 'Made with' },
  es: { over: 'Paseo por el diseño', views: 'Vistas del modelo 3D', untitled: 'Paseo', hint: 'Deslice el dedo, o las imágenes cambiarán solas', pause: 'Pausa', play: 'Ver', next: 'Siguiente', previous: 'Atrás', frame: (n, all) => `Imagen ${n} de ${all}`, until: (d) => `El enlace funciona hasta el ${d}.`, made: 'Hecho con' },
  zh: { over: '设计漫游', views: '3D 模型视图', untitled: '漫游', hint: '滑动翻看，图片也会自动切换', pause: '暂停', play: '播放', next: '下一张', previous: '上一张', frame: (n, all) => `第 ${n} 张，共 ${all} 张`, until: (d) => `链接有效期至${d}。`, made: '制作工具：' },
};
