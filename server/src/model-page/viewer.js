/*
 * Просмотр 3D‑модели в браузере: файл GLB (glTF 2.0) → WebGL 2, без чужих библиотек и без обращений к другим сайтам.
 * Умеет то, что выгружает приложение (GLBExport.swift), и простые GLB из других программ: цвет, картинка, металл и
 * шероховатость числом, прозрачность, цвета вершин, свечение, «без света».
 *
 * Свет: солнце с мягкой тенью и небо. Пока модель крутят — быстрый кадр; остановились — в фоне набираются десятки
 * кадров со светом неба с разных сторон, и в углах и под мебелью появляются настоящие мягкие тени. Потом страница
 * ничего не рисует и батарею не тратит.
 */
(() => {
  'use strict';

  // ---------- числа ----------

  const clamp = (v, lo, hi) => Math.min(hi, Math.max(lo, v));
  const smooth = (t) => t * t * (3 - 2 * t);
  const sub = (a, b) => [a[0] - b[0], a[1] - b[1], a[2] - b[2]];
  const dot = (a, b) => a[0] * b[0] + a[1] * b[1] + a[2] * b[2];
  const cross = (a, b) => [a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0]];
  const unit = (a) => { const l = Math.hypot(a[0], a[1], a[2]) || 1; return [a[0] / l, a[1] / l, a[2] / l]; };
  const IDENTITY = [1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1];
  function multiply(a, b) {
    const out = new Array(16);
    for (let c = 0; c < 4; c++) for (let r = 0; r < 4; r++) out[c * 4 + r] = a[r] * b[c * 4] + a[4 + r] * b[c * 4 + 1] + a[8 + r] * b[c * 4 + 2] + a[12 + r] * b[c * 4 + 3];
    return out;
  }
  /** `lift` — на сколько поднять картинку: внизу кнопки. */
  function perspective(fov, aspect, near, far, lift) {
    const f = 1 / Math.tan(fov / 2);
    return [f / aspect, 0, 0, 0, 0, f, 0, 0, 0, -lift, (far + near) / (near - far), -1, 0, 0, 2 * far * near / (near - far), 0];
  }
  function ortho(r, near, far) {
    return [1 / r, 0, 0, 0, 0, 1 / r, 0, 0, 0, 0, 2 / (near - far), 0, 0, 0, (far + near) / (near - far), 1];
  }
  function lookAt(eye, at, up) {
    const z = unit(sub(eye, at)), x = unit(cross(up, z)), y = cross(z, x);
    return [x[0], y[0], z[0], 0, x[1], y[1], z[1], 0, x[2], y[2], z[2], 0, -dot(x, eye), -dot(y, eye), -dot(z, eye), 1];
  }
  /** Яркость, из которой после сжатия светов на экране получится ровно этот цвет фона. */
  const lightOf = (color) => color.map((v) => {
    const y = Math.min(0.995, v <= 0.04045 ? v / 12.92 : ((v + 0.055) / 1.055) ** 2.4);
    return y <= 0.72 ? y : 0.72 - 0.28 * Math.log(1 - (y - 0.72) / 0.28);
  });
  const project = (m, p) => {
    const w = m[3] * p[0] + m[7] * p[1] + m[11] * p[2] + m[15];
    return [(m[0] * p[0] + m[4] * p[1] + m[8] * p[2] + m[12]) / w, (m[1] * p[0] + m[5] * p[1] + m[9] * p[2] + m[13]) / w, w];
  };

  // ---------- чтение GLB ----------

  const COMPONENTS = { SCALAR: 1, VEC2: 2, VEC3: 3, VEC4: 4 };
  const ARRAYS = { 5120: Int8Array, 5121: Uint8Array, 5122: Int16Array, 5123: Uint16Array, 5125: Uint32Array, 5126: Float32Array };
  const LIMITS = { 5120: 127, 5121: 255, 5122: 32767, 5123: 65535 };

  function parse(buffer) {
    const view = new DataView(buffer);
    if (view.getUint32(0, true) !== 0x46546c67) throw new Error('glb');
    const length = view.getUint32(12, true);
    const gltf = JSON.parse(new TextDecoder().decode(new Uint8Array(buffer, 20, length)));
    return { gltf, buffer, bin: 28 + length };
  }

  /** Числа accessor подряд, без пропусков; `floats` — целые с пометкой normalized переводятся в доли. */
  function read({ gltf, buffer, bin }, index, floats) {
    const accessor = gltf.accessors[index];
    const size = COMPONENTS[accessor.type], Type = ARRAYS[accessor.componentType];
    if (!size || !Type) throw new Error('accessor');
    const count = accessor.count * size;
    if (accessor.bufferView === undefined) return new (floats ? Float32Array : Type)(count);
    const view = gltf.bufferViews[accessor.bufferView];
    const start = bin + (view.byteOffset || 0) + (accessor.byteOffset || 0);
    const step = view.byteStride || size * Type.BYTES_PER_ELEMENT;
    let out;
    if (step === size * Type.BYTES_PER_ELEMENT) {
      out = start % Type.BYTES_PER_ELEMENT === 0 ? new Type(buffer, start, count) : new Type(buffer.slice(start, start + count * Type.BYTES_PER_ELEMENT));
    } else {
      out = new Type(count);
      const bytes = new Uint8Array(out.buffer), all = new Uint8Array(buffer), width = size * Type.BYTES_PER_ELEMENT;
      for (let i = 0; i < accessor.count; i++) bytes.set(all.subarray(start + i * step, start + i * step + width), i * width);
    }
    if (!floats || Type === Float32Array) return out;
    const limit = accessor.normalized ? LIMITS[accessor.componentType] || 1 : 1;
    return Float32Array.from(out, (v) => v / limit);
  }

  function local(node) {
    if (node.matrix) return node.matrix;
    const [x, y, z, w] = node.rotation || [0, 0, 0, 1], [a, b, c] = node.scale || [1, 1, 1], [tx, ty, tz] = node.translation || [0, 0, 0];
    return [(1 - 2 * (y * y + z * z)) * a, 2 * (x * y + z * w) * a, 2 * (x * z - y * w) * a, 0,
      2 * (x * y - z * w) * b, (1 - 2 * (x * x + z * z)) * b, 2 * (y * z + x * w) * b, 0,
      2 * (x * z + y * w) * c, 2 * (y * z - x * w) * c, (1 - 2 * (x * x + y * y)) * c, 0, tx, ty, tz, 1];
  }

  /** Крыша и потолок снимаются кнопкой; земля участка в кадр не считается. */
  const PARTS = [['roof', /^(?:roof|крыша|кровля)(?:[\s_.\-:]|\d*$)/i], ['ceiling', /^ceiling(?:[\s_.\-:]|\d*$)/i], ['ground', /^(?:lawn|terrain|meadow|hsite)(?:[\s_.\-:]|\d*$)/i]];
  const partOf = (name) => (PARTS.find(([, test]) => test.test(name || '')) || [null])[0];

  /** Все поверхности на своих местах: { positions, normals, uvs, colors, indices, material, part }. */
  function surfaces(file) {
    const { gltf } = file;
    const out = [];
    const visit = (index, parent, inherited, depth) => {
      const node = gltf.nodes[index];
      if (!node || depth > 64) return;
      const world = multiply(parent, local(node));
      const part = partOf(node.name) || inherited;
      if (node.mesh !== undefined) {
        const mesh = gltf.meshes[node.mesh];
        for (const primitive of mesh.primitives) {
          if ((primitive.mode ?? 4) === 4 && primitive.attributes.POSITION !== undefined) out.push(surface(file, primitive, world, part || partOf(mesh.name)));
        }
      }
      for (const child of node.children || []) visit(child, world, part, depth + 1);
    };
    const inner = new Set(gltf.nodes.flatMap((node) => node.children || []));
    const roots = gltf.scenes?.[gltf.scene ?? 0]?.nodes ?? gltf.nodes.map((_, i) => i).filter((i) => !inner.has(i));
    for (const root of roots) visit(root, IDENTITY, null, 0);
    return out.filter((s) => s && s.indices.length);
  }

  function surface(file, primitive, m, part) {
    const { gltf } = file;
    const source = read(file, primitive.attributes.POSITION, true);
    const count = source.length / 3;
    const positions = new Float32Array(source.length);
    for (let i = 0; i < source.length; i += 3) {
      const x = source[i], y = source[i + 1], z = source[i + 2];
      positions[i] = m[0] * x + m[4] * y + m[8] * z + m[12];
      positions[i + 1] = m[1] * x + m[5] * y + m[9] * z + m[13];
      positions[i + 2] = m[2] * x + m[6] * y + m[10] * z + m[14];
    }
    let indices = primitive.indices === undefined ? Uint32Array.from({ length: count }, (_, i) => i) : Uint32Array.from(read(file, primitive.indices, false));
    if (indices.some((i) => i >= count)) return null;
    // Зеркальное положение узла выворачивает треугольники — возвращаем обход.
    const flipped = dot(cross([m[0], m[1], m[2]], [m[4], m[5], m[6]]), [m[8], m[9], m[10]]) < 0;
    if (flipped) indices = indices.map((_, i) => indices[i % 3 === 0 ? i : i % 3 === 1 ? i + 1 : i - 1]);
    const normals = primitive.attributes.NORMAL === undefined ? ownNormals(positions, indices) : turned(read(file, primitive.attributes.NORMAL, true), m);
    const material = gltf.materials?.[primitive.material] || {};
    const texture = material.pbrMetallicRoughness?.baseColorTexture;
    let uvs = null;
    if (texture) {
      const attribute = primitive.attributes[`TEXCOORD_${texture.extensions?.KHR_texture_transform?.texCoord ?? texture.texCoord ?? 0}`];
      if (attribute !== undefined) uvs = placed(read(file, attribute, true), texture.extensions?.KHR_texture_transform);
    }
    let colors = null;
    if (primitive.attributes.COLOR_0 !== undefined) {
      const raw = read(file, primitive.attributes.COLOR_0, true), size = raw.length / count;
      colors = new Float32Array(count * 3);
      for (let i = 0; i < count; i++) for (let k = 0; k < 3; k++) colors[i * 3 + k] = raw[i * size + k];
    }
    return { positions, normals, uvs, colors, indices, material: primitive.material ?? -1, part };
  }

  /** Нормали под положение узла: обратная транспонированная матрица (растянутые предметы светятся верно). */
  function turned(source, m) {
    const x = [m[0], m[1], m[2]], y = [m[4], m[5], m[6]], z = [m[8], m[9], m[10]];
    const side = dot(cross(x, y), z) < 0 ? -1 : 1;
    const a = cross(y, z), b = cross(z, x), c = cross(x, y);
    const out = new Float32Array(source.length);
    for (let i = 0; i < source.length; i += 3) {
      const n = unit([0, 1, 2].map((k) => side * (a[k] * source[i] + b[k] * source[i + 1] + c[k] * source[i + 2])));
      out[i] = n[0]; out[i + 1] = n[1]; out[i + 2] = n[2];
    }
    return out;
  }
  function ownNormals(p, indices) {
    const out = new Float32Array(p.length);
    for (let i = 0; i < indices.length; i += 3) {
      const [a, b, c] = [indices[i] * 3, indices[i + 1] * 3, indices[i + 2] * 3];
      const n = cross([p[b] - p[a], p[b + 1] - p[a + 1], p[b + 2] - p[a + 2]], [p[c] - p[a], p[c + 1] - p[a + 1], p[c + 2] - p[a + 2]]);
      for (const at of [a, b, c]) for (let k = 0; k < 3; k++) out[at + k] += n[k];
    }
    for (let i = 0; i < out.length; i += 3) {
      const n = unit([out[i], out[i + 1], out[i + 2]]);
      out[i] = n[0]; out[i + 1] = n[1]; out[i + 2] = n[2];
    }
    return out;
  }
  function placed(uvs, transform) {
    if (!transform) return uvs;
    const [ox, oy] = transform.offset || [0, 0], [sx, sy] = transform.scale || [1, 1], c = Math.cos(transform.rotation || 0), s = Math.sin(transform.rotation || 0);
    const out = new Float32Array(uvs.length);
    for (let i = 0; i < uvs.length; i += 2) {
      const u = uvs[i] * sx, v = uvs[i + 1] * sy;
      out[i] = c * u + s * v + ox; out[i + 1] = -s * u + c * v + oy;
    }
    return out;
  }

  // ---------- шейдеры ----------

  const VERTEX = `#version 300 es
  layout(location=0) in vec3 aPosition; layout(location=1) in vec4 aNormal; layout(location=2) in vec2 aUV; layout(location=3) in vec4 aColor;
  uniform mat4 uView, uSun, uSky; uniform vec2 uShift; uniform float uTexel, uSkyTexel;
  out vec3 vPosition, vNormal, vColor; out vec2 vUV; out vec4 vSun, vSky;
  void main(){ vPosition=aPosition; vNormal=aNormal.xyz; vUV=aUV; vColor=aColor.rgb;
    vec3 n=normalize(aNormal.xyz+vec3(1e-6));
    vSun=uSun*vec4(aPosition+n*uTexel*1.6,1.); vSky=uSky*vec4(aPosition+n*uSkyTexel*1.6,1.);
    gl_Position=uView*vec4(aPosition,1.); gl_Position.xy+=uShift*gl_Position.w; }`;

  const FRAGMENT = `#version 300 es
  precision highp float; precision highp sampler2DShadow;
  in vec3 vPosition, vNormal, vColor; in vec2 vUV; in vec4 vSun, vSky; out vec4 oColor;
  uniform sampler2D uTexture; uniform sampler2DShadow uSunMap, uSkyMap;
  uniform vec4 uBase; uniform vec3 uGlow, uEye, uSunDirection, uSkyDirection, uStage; uniform vec2 uSurface; uniform vec3 uGround;
  uniform float uCut, uTexel2, uTexel3; uniform bool uTextured, uUnlit, uIsGround, uFine, uLinear;
  const vec3 SUN=vec3(1.0,.965,.90)*.86, SKY=vec3(.90,.95,1.0)*.62, FLOOR=vec3(1.0,.96,.90)*.32;
  float sun(){ vec3 p=vSun.xyz*.5+.5; if(any(greaterThan(abs(vSun.xyz),vec3(1.)))) return 1.; float s=0.;
    for(int x=-2;x<=2;x++) for(int y=-2;y<=2;y++) s+=texture(uSunMap,vec3(p.xy+vec2(x,y)*uTexel2*1.3,p.z)); return s/25.; }
  float sky(){ vec3 p=vSky.xyz*.5+.5; if(any(greaterThan(abs(vSky.xyz),vec3(1.)))) return 1.; float s=0.;
    for(int i=0;i<4;i++) s+=texture(uSkyMap,vec3(p.xy+(vec2(i&1,i>>1)-.5)*uTexel3*3.,p.z)); return s/4.; }
  vec3 tone(vec3 c){ vec3 x=max(c,0.); vec3 knee=vec3(.72); vec3 over=max(x-knee,0.); x=min(x,knee)+.28*(1.-exp(-over/.28));
    return mix(12.92*x,1.055*pow(max(x,vec3(.0031308)),vec3(1./2.4))-.055,step(.0031308,x)); }
  float ggx(float nh,float a){ float d=nh*nh*(a*a-1.)+1.; return a*a/(3.14159*d*d); }
  void main(){
    if(uIsGround){ float far=clamp(distance(vPosition.xz,uGround.xy)/uGround.z,0.,1.); float hold=pow(1.-far,1.5);
      float light=uFine? (SUN.g*.72*sun()+SKY.g*2.*uSkyDirection.y*sky()+.12) : (SUN.g*.72*sun()+SKY.g+.12);
      vec3 c=uStage*mix(1.,light/(SUN.g*.72+SKY.g+.12),hold); oColor=vec4(uLinear?c:tone(c),1.); return; }
    vec4 base=uBase; if(uTextured) base*=texture(uTexture,vUV); base.rgb*=vColor; if(base.a<uCut) discard;
    vec3 c; if(uUnlit){ c=base.rgb; } else {
      vec3 n=normalize(vNormal); if(!gl_FrontFacing) n=-n; vec3 v=normalize(uEye-vPosition);
      float metal=uSurface.x, rough=clamp(uSurface.y,.08,1.); vec3 f0=mix(vec3(.04),base.rgb,metal), albedo=base.rgb*(1.-metal);
      float nl=max(dot(n,uSunDirection),0.), nv=max(dot(n,v),.02), lit=nl>0.?sun():0.;
      vec3 h=normalize(uSunDirection+v); float nh=max(dot(n,h),0.), a=rough*rough;
      float vis=.5/(mix(2.*nl*nv,nl+nv,a)+.001); vec3 fres=f0+(1.-f0)*pow(1.-max(dot(h,v),0.),5.);
      vec3 open; if(uFine) open=SKY*2.*max(dot(n,uSkyDirection),0.)*sky(); else open=SKY*(.5+.5*n.y);
      vec3 bounce=FLOOR*(.62-.38*n.y);
      vec3 r=reflect(-v,n); float up=smoothstep(-.35-rough,.5+rough,r.y); vec3 env=mix(vec3(.30,.29,.27),vec3(.86,.90,.95),up);
      vec3 shine=(f0+(max(vec3(1.-rough),f0)-f0)*pow(1.-nv,5.))*env*mix(1.,.55,rough);
      c=albedo*(SUN*nl*lit+open+bounce)+SUN*lit*nl*fres*ggx(nh,a)*vis+shine*(uFine?mix(.55,1.,sky()):.85)+uGlow; }
    oColor=vec4(uLinear?c:tone(c),base.a); }`;

  const DEPTH_VERTEX = `#version 300 es
  layout(location=0) in vec3 aPosition; layout(location=2) in vec2 aUV; uniform mat4 uView; out vec2 vUV; void main(){ vUV=aUV; gl_Position=uView*vec4(aPosition,1.); }`;
  const DEPTH_FRAGMENT = `#version 300 es
  precision mediump float; in vec2 vUV; uniform sampler2D uTexture; uniform float uCut; out vec4 oColor; void main(){ if(uCut>0. && texture(uTexture,vUV).a<uCut) discard; oColor=vec4(1.); }`;
  const QUAD_VERTEX = `#version 300 es
  out vec2 vUV; void main(){ vec2 p=vec2(gl_VertexID==1?3.:-1.,gl_VertexID==2?3.:-1.); vUV=p*.5+.5; gl_Position=vec4(p,0.,1.); }`;
  const QUAD_FRAGMENT = `#version 300 es
  precision highp float; in vec2 vUV; uniform sampler2D uTexture; uniform float uScale, uAlpha; uniform bool uRaw; out vec4 oColor;
  vec3 tone(vec3 c){ vec3 x=max(c,0.); vec3 knee=vec3(.72); vec3 over=max(x-knee,0.); x=min(x,knee)+.28*(1.-exp(-over/.28));
    return mix(12.92*x,1.055*pow(max(x,vec3(.0031308)),vec3(1./2.4))-.055,step(.0031308,x)); }
  float noise(vec2 p){ return fract(sin(dot(p,vec2(12.9898,78.233)))*43758.5453); }
  void main(){ vec4 c=texture(uTexture,vUV); if(uRaw){ oColor=vec4(c.rgb,1.); return; } oColor=vec4(tone(c.rgb*uScale)+(noise(gl_FragCoord.xy)-.5)/255.,uAlpha); }`;

  function program(gl, vertex, fragment) {
    const made = gl.createProgram();
    for (const [type, text] of [[gl.VERTEX_SHADER, vertex], [gl.FRAGMENT_SHADER, fragment]]) {
      const shader = gl.createShader(type);
      gl.shaderSource(shader, text); gl.compileShader(shader); gl.attachShader(made, shader);
      if (!gl.getShaderParameter(shader, gl.COMPILE_STATUS) && !gl.isContextLost()) throw new Error(gl.getShaderInfoLog(shader));
    }
    gl.linkProgram(made);
    if (!gl.getProgramParameter(made, gl.LINK_STATUS) && !gl.isContextLost()) throw new Error(gl.getProgramInfoLog(made));
    const at = {};
    for (let i = 0, n = gl.getProgramParameter(made, gl.ACTIVE_UNIFORMS); i < n; i++) { const { name } = gl.getActiveUniform(made, i); at[name] = gl.getUniformLocation(made, name); }
    return { made, at };
  }

  // ---------- модель на видеокарте ----------

  /** Поверхности с одной отделкой складываются в один кусок: сотни предметов — десятки команд видеокарте. */
  function group(list, gltf) {
    const groups = new Map();
    list.forEach((item, index) => {
      const material = gltf.materials?.[item.material] || {};
      const blended = material.alphaMode === 'BLEND';
      const key = blended ? `glass-${index}` : `${item.material}/${item.part || ''}/${item.uvs ? 1 : 0}`;
      if (!groups.has(key)) groups.set(key, { material, blended, part: item.part, items: [] });
      groups.get(key).items.push(item);
    });
    return [...groups.values()];
  }

  const STRIDE = 28;
  function pack(items) {
    const count = items.reduce((n, s) => n + s.positions.length / 3, 0), length = items.reduce((n, s) => n + s.indices.length, 0);
    const bytes = new ArrayBuffer(count * STRIDE), floats = new Float32Array(bytes), signed = new Int8Array(bytes), plain = new Uint8Array(bytes);
    const indices = count > 65535 ? new Uint32Array(length) : new Uint16Array(length);
    let base = 0, at = 0;
    const middle = [0, 0, 0];
    for (const s of items) {
      const n = s.positions.length / 3;
      for (let i = 0; i < n; i++) {
        const f = (base + i) * 7, b = (base + i) * STRIDE;
        for (let k = 0; k < 3; k++) {
          floats[f + k] = s.positions[i * 3 + k]; middle[k] += s.positions[i * 3 + k];
          signed[b + 12 + k] = Math.round(s.normals[i * 3 + k] * 127);
          // Цвета вершин — корнем: восьми бит хватает и на тёмное.
          plain[b + 24 + k] = s.colors ? Math.round(Math.sqrt(clamp(s.colors[i * 3 + k], 0, 1)) * 255) : 255;
        }
        if (s.uvs) { floats[f + 4] = s.uvs[i * 2]; floats[f + 5] = s.uvs[i * 2 + 1]; }
      }
      for (let i = 0; i < s.indices.length; i++) indices[at + i] = s.indices[i] + base;
      base += n; at += s.indices.length;
    }
    return { bytes, indices, middle: middle.map((v) => v / Math.max(1, count)) };
  }

  /** Коробка модели: земля участка в неё не входит. */
  function boxOf(list) {
    const min = [Infinity, Infinity, Infinity], max = [-Infinity, -Infinity, -Infinity];
    const own = list.filter((s) => s.part !== 'ground');
    for (const s of own.length ? own : list) for (let i = 0; i < s.positions.length; i++) {
      const v = s.positions[i], k = i % 3;
      if (v < min[k]) min[k] = v;
      if (v > max[k]) max[k] = v;
    }
    return { min, max };
  }

  async function picture(file, image, limit) {
    const view = file.gltf.bufferViews[image.bufferView];
    const blob = new Blob([new Uint8Array(file.buffer, file.bin + (view.byteOffset || 0), view.byteLength)], { type: image.mimeType || 'image/jpeg' });
    let source;
    try {
      source = await createImageBitmap(blob, { premultiplyAlpha: 'none', colorSpaceConversion: 'none' });
    } catch {
      const url = URL.createObjectURL(blob);
      source = new Image();
      source.src = url;
      try { await source.decode(); } finally { URL.revokeObjectURL(url); }
    }
    const k = Math.min(1, limit / Math.max(source.width, source.height));
    if (k === 1) return source;
    const canvas = document.createElement('canvas');
    canvas.width = Math.max(1, Math.round(source.width * k)); canvas.height = Math.max(1, Math.round(source.height * k));
    canvas.getContext('2d').drawImage(source, 0, 0, canvas.width, canvas.height);
    source.close?.();
    return canvas;
  }

  // ---------- сцена ----------

  const SUN = unit([-0.46, 0.80, 0.42]);
  const FOV = 34 * Math.PI / 180;

  /** Направления неба: поровну по полусфере, в перемешанном порядке — набор ровный с первых кадров. */
  function skyDirections(count) {
    return Array.from({ length: count }, (_, i) => {
      const y = ((i * 0.7548776662 + 0.5) % 1) * 0.96 + 0.03, turn = 2 * Math.PI * ((i * 0.5698402910 + 0.5) % 1), r = Math.sqrt(1 - y * y);
      return [r * Math.cos(turn), y, r * Math.sin(turn)];
    });
  }

  /**
   * Открыть модель на холсте. `buffer` — байты GLB, `phone` — беречь память и батарею, `stage` — цвет фона, `still` — без
   * лишнего движения. `onFrame(project, camera)` зовётся на каждый кадр: по нему страница ставит подписи размеров.
   */
  async function open(canvas, buffer, { phone = false, stage = [0.92, 0.92, 0.91], still = false, box: about = null, hidden = [], onFrame = () => {}, onLost = () => {}, onTouch = () => {} } = {}) {
    const gl = canvas.getContext('webgl2', { antialias: true, alpha: false, powerPreference: phone ? 'default' : 'high-performance' });
    if (!gl) throw new Error('webgl');
    const file = parse(buffer);
    const list = surfaces(file);
    if (!list.length) throw new Error('empty');
    const box = boxOf(list);
    const { gltf } = file;
    const max = gl.getParameter(gl.MAX_TEXTURE_SIZE);
    const anisotropy = gl.getExtension('EXT_texture_filter_anisotropic');
    // Кадры со светом неба складываются в половинной точности — это умеют и телефоны; не умеют — остаётся быстрый кадр.
    const fine = Boolean(gl.getExtension('EXT_color_buffer_float') || gl.getExtension('EXT_color_buffer_half_float'));

    const main = program(gl, VERTEX, FRAGMENT), depth = program(gl, DEPTH_VERTEX, DEPTH_FRAGMENT), quad = program(gl, QUAD_VERTEX, QUAD_FRAGMENT);
    const flat = gl.createVertexArray();

    // Картинки: сначала все раскладываются, потом рисуем — без «проявляющихся» кусков.
    const limit = Math.min(max, phone ? 2048 : 4096);
    const images = [];
    for (const image of gltf.images || []) images.push(await picture(file, image, limit).catch(() => null));
    const white = gl.createTexture();
    gl.bindTexture(gl.TEXTURE_2D, white);
    gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA, 1, 1, 0, gl.RGBA, gl.UNSIGNED_BYTE, new Uint8Array([255, 255, 255, 255]));
    const textures = (gltf.textures || []).map((texture) => {
      const source = images[texture.source];
      if (!source) return null;
      const sampler = gltf.samplers?.[texture.sampler] || {};
      const made = gl.createTexture();
      gl.bindTexture(gl.TEXTURE_2D, made);
      gl.texImage2D(gl.TEXTURE_2D, 0, gl.SRGB8_ALPHA8, gl.RGBA, gl.UNSIGNED_BYTE, source);
      gl.generateMipmap(gl.TEXTURE_2D);
      gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MIN_FILTER, gl.LINEAR_MIPMAP_LINEAR);
      gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_S, sampler.wrapS || gl.REPEAT);
      gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_T, sampler.wrapT || gl.REPEAT);
      if (anisotropy) gl.texParameterf(gl.TEXTURE_2D, anisotropy.TEXTURE_MAX_ANISOTROPY_EXT, Math.min(8, gl.getParameter(anisotropy.MAX_TEXTURE_MAX_ANISOTROPY_EXT)));
      return made;
    });
    for (const image of images) image?.close?.();

    function array(bytes, indices) {
      const vao = gl.createVertexArray();
      gl.bindVertexArray(vao);
      gl.bindBuffer(gl.ARRAY_BUFFER, gl.createBuffer());
      gl.bufferData(gl.ARRAY_BUFFER, bytes, gl.STATIC_DRAW);
      [[0, 3, gl.FLOAT, false, 0], [1, 4, gl.BYTE, true, 12], [2, 2, gl.FLOAT, false, 16], [3, 4, gl.UNSIGNED_BYTE, true, 24]].forEach(([at, size, type, norm, offset]) => {
        gl.enableVertexAttribArray(at); gl.vertexAttribPointer(at, size, type, norm, STRIDE, offset);
      });
      gl.bindBuffer(gl.ELEMENT_ARRAY_BUFFER, gl.createBuffer());
      gl.bufferData(gl.ELEMENT_ARRAY_BUFFER, indices, gl.STATIC_DRAW);
      gl.bindVertexArray(null);
      return { vao, count: indices.length, type: indices instanceof Uint32Array ? gl.UNSIGNED_INT : gl.UNSIGNED_SHORT };
    }
    const pieces = group(list, gltf).map(({ material, blended, part, items }) => {
      const packed = pack(items), pbr = material.pbrMetallicRoughness || {};
      const texture = items[0].uvs ? textures[pbr.baseColorTexture?.index] : null;
      const strength = material.extensions?.KHR_materials_emissive_strength?.emissiveStrength ?? 1;
      return {
        ...array(packed.bytes, packed.indices), middle: packed.middle, part, blended, texture,
        base: pbr.baseColorFactor || [1, 1, 1, 1], surface: [pbr.metallicFactor ?? 1, pbr.roughnessFactor ?? 1],
        glow: (material.emissiveFactor || [0, 0, 0]).map((v) => Math.min(1.2, v * strength)),
        cut: material.alphaMode === 'MASK' ? material.alphaCutoff ?? 0.5 : 0,
        both: Boolean(material.doubleSided), unlit: Boolean(material.extensions?.KHR_materials_unlit),
      };
    });
    list.length = 0;

    const hide = new Set(hidden);
    const shown = () => pieces.filter((piece) => !hide.has(piece.part));
    const center = [0, 1, 2].map((k) => (box.min[k] + box.max[k]) / 2);
    const radius = Math.max(1e-3, Math.hypot(...sub(box.max, box.min)) / 2);
    const floorY = box.min[1] - radius * 0.002;
    const reach = radius * 4.2;
    const ground = array(new Uint8Array(pack([{ positions: new Float32Array([-1, 0, -1, 1, 0, -1, 1, 0, 1, -1, 0, 1].map((v, i) => (i % 3 === 1 ? floorY : center[i % 3] + v * reach))),
      normals: new Float32Array([0, 1, 0, 0, 1, 0, 0, 1, 0, 0, 1, 0]), uvs: null, colors: null, indices: [0, 2, 1, 0, 3, 2] }]).bytes), new Uint16Array([0, 2, 1, 0, 3, 2]));

    // ----- тени -----

    function shadowMap(size) {
      const texture = gl.createTexture();
      gl.bindTexture(gl.TEXTURE_2D, texture);
      gl.texImage2D(gl.TEXTURE_2D, 0, gl.DEPTH_COMPONENT24, size, size, 0, gl.DEPTH_COMPONENT, gl.UNSIGNED_INT, null);
      for (const [name, value] of [[gl.TEXTURE_MIN_FILTER, gl.LINEAR], [gl.TEXTURE_MAG_FILTER, gl.LINEAR], [gl.TEXTURE_WRAP_S, gl.CLAMP_TO_EDGE], [gl.TEXTURE_WRAP_T, gl.CLAMP_TO_EDGE],
        [gl.TEXTURE_COMPARE_MODE, gl.COMPARE_REF_TO_TEXTURE], [gl.TEXTURE_COMPARE_FUNC, gl.LEQUAL]]) gl.texParameteri(gl.TEXTURE_2D, name, value);
      const target = gl.createFramebuffer();
      gl.bindFramebuffer(gl.FRAMEBUFFER, target);
      gl.framebufferTexture2D(gl.FRAMEBUFFER, gl.DEPTH_ATTACHMENT, gl.TEXTURE_2D, texture, 0);
      gl.drawBuffers([gl.NONE]); gl.readBuffer(gl.NONE);
      gl.bindFramebuffer(gl.FRAMEBUFFER, null);
      return { texture, target, size, matrix: IDENTITY, texel: 2 * radius * 1.05 / size };
    }
    const sunMap = shadowMap(Math.min(max, phone ? 2048 : 4096)), skyMap = shadowMap(phone ? 1024 : 2048);
    function castShadow(map, direction) {
      const eye = [0, 1, 2].map((k) => center[k] + direction[k] * radius * 2);
      map.matrix = multiply(ortho(radius * 1.05, radius * 0.5, radius * 3.5), lookAt(eye, center, Math.abs(direction[1]) > 0.98 ? [0, 0, 1] : [0, 1, 0]));
      gl.bindFramebuffer(gl.FRAMEBUFFER, map.target);
      gl.viewport(0, 0, map.size, map.size);
      gl.enable(gl.DEPTH_TEST); gl.depthMask(true); gl.disable(gl.BLEND);
      gl.clear(gl.DEPTH_BUFFER_BIT);
      gl.enable(gl.POLYGON_OFFSET_FILL); gl.polygonOffset(1.5, 3); gl.disable(gl.CULL_FACE);
      gl.useProgram(depth.made);
      gl.uniformMatrix4fv(depth.at.uView, false, map.matrix);
      gl.activeTexture(gl.TEXTURE0); gl.uniform1i(depth.at.uTexture, 0);
      for (const piece of shown()) {
        if (piece.blended || piece.part === 'ground') continue;
        gl.uniform1f(depth.at.uCut, piece.cut); gl.bindTexture(gl.TEXTURE_2D, piece.texture || white);
        gl.bindVertexArray(piece.vao); gl.drawElements(gl.TRIANGLES, piece.count, piece.type, 0);
      }
      gl.disable(gl.POLYGON_OFFSET_FILL);
      gl.bindFramebuffer(gl.FRAMEBUFFER, null);
    }
    castShadow(sunMap, SUN);

    // ----- камера -----

    /** Размер, по которому ставится кадр: у комнаты — её пол, а не толщина стен. */
    const halves = [0, 1, 2].map((k) => (box.max[k] - box.min[k]) / 2);
    const fit = (yaw, pitch) => {
      // Расстояние, при котором вся коробка в кадре: примеряем восемь углов.
      const aspect = canvas.width / Math.max(1, canvas.height), tall = Math.tan(FOV / 2) * 0.80, wide = Math.tan(FOV / 2) * 0.93 * aspect;
      const back = [Math.sin(yaw) * Math.cos(pitch), Math.sin(pitch), Math.cos(yaw) * Math.cos(pitch)], right = [Math.cos(yaw), 0, -Math.sin(yaw)], up = cross(back, right);
      let far = 0;
      for (let i = 0; i < 8; i++) {
        const p = [i & 1 ? halves[0] : -halves[0], i & 2 ? halves[1] : -halves[1], i & 4 ? halves[2] : -halves[2]];
        far = Math.max(far, dot(p, back) + Math.max(Math.abs(dot(p, right)) / wide, Math.abs(dot(p, up)) / tall));
      }
      return far;
    };
    const HOME = { yaw: halves[0] > halves[2] * 1.15 ? 0.55 : 0.82, pitch: halves[1] > Math.max(halves[0], halves[2]) ? 0.34 : 0.68 };
    const view = { yaw: HOME.yaw, pitch: HOME.pitch, distance: 1, target: [...center], zoom: 1 };
    let mode = 'around', travel = null;
    const speed = { yaw: 0, pitch: 0 };
    const place = (yaw, pitch) => ({ yaw, pitch, zoom: 1, target: [...center] });
    const top = () => {
      // Сверху длинная сторона ложится вдоль экрана.
      const tallScreen = canvas.height > canvas.width, longZ = halves[2] > halves[0];
      const turn = tallScreen === longZ ? 0 : Math.PI / 2;
      return place(turn, Math.PI / 2 - 0.0008);
    };
    function go(to, seconds = 0.7) {
      const from = { yaw: view.yaw, pitch: view.pitch, zoom: view.zoom, target: [...view.target] };
      to.yaw = from.yaw + Math.atan2(Math.sin(to.yaw - from.yaw), Math.cos(to.yaw - from.yaw));
      speed.yaw = speed.pitch = 0;
      travel = { from, to, start: performance.now(), time: still ? 1 : seconds * 1000 };
      wake();
    }
    function eye() {
      const d = fit(view.yaw, view.pitch) * view.zoom;
      view.distance = d;
      return [view.target[0] + Math.sin(view.yaw) * Math.cos(view.pitch) * d, view.target[1] + Math.sin(view.pitch) * d, view.target[2] + Math.cos(view.yaw) * Math.cos(view.pitch) * d];
    }
    let matrix = IDENTITY, camera = [0, 0, 0];
    function aim() {
      camera = eye();
      const reachBack = Math.hypot(...sub(camera, center));
      const near = Math.max(radius * 0.004, reachBack - radius * 1.6), far = reachBack + radius * 5.5;
      const up = view.pitch > 1.5 ? [-Math.sin(view.yaw), 0, -Math.cos(view.yaw)] : [0, 1, 0];
      matrix = multiply(perspective(FOV, canvas.width / Math.max(1, canvas.height), near, far, 0.13), lookAt(camera, view.target, up));
    }

    // ----- кадр -----

    function draw({ shift = [0, 0], direction = null, linear = false }) {
      gl.viewport(0, 0, canvas.width, canvas.height);
      const tint = linear ? stageLinear : stage;
      gl.clearColor(tint[0], tint[1], tint[2], 1);
      gl.enable(gl.DEPTH_TEST); gl.depthMask(true); gl.disable(gl.BLEND);
      gl.clear(gl.COLOR_BUFFER_BIT | gl.DEPTH_BUFFER_BIT);
      gl.useProgram(main.made);
      const { at } = main;
      gl.uniformMatrix4fv(at.uView, false, matrix); gl.uniformMatrix4fv(at.uSun, false, sunMap.matrix); gl.uniformMatrix4fv(at.uSky, false, skyMap.matrix);
      gl.uniform2fv(at.uShift, shift); gl.uniform1f(at.uTexel, sunMap.texel); gl.uniform1f(at.uSkyTexel, skyMap.texel); gl.uniform1f(at.uTexel2, 1 / sunMap.size); gl.uniform1f(at.uTexel3, 1 / skyMap.size);
      gl.uniform3fv(at.uEye, camera); gl.uniform3fv(at.uSunDirection, SUN); gl.uniform3fv(at.uSkyDirection, direction || [0, 1, 0]);
      gl.uniform3fv(at.uStage, stageLinear); gl.uniform3f(at.uGround, center[0], center[2], reach);
      gl.uniform1i(at.uFine, direction ? 1 : 0); gl.uniform1i(at.uLinear, linear ? 1 : 0);
      gl.uniform1i(at.uTexture, 0); gl.uniform1i(at.uSunMap, 1); gl.uniform1i(at.uSkyMap, 2);
      gl.activeTexture(gl.TEXTURE1); gl.bindTexture(gl.TEXTURE_2D, sunMap.texture);
      gl.activeTexture(gl.TEXTURE2); gl.bindTexture(gl.TEXTURE_2D, skyMap.texture);
      gl.activeTexture(gl.TEXTURE0);
      gl.uniform1i(at.uIsGround, 1); gl.disable(gl.CULL_FACE); gl.bindTexture(gl.TEXTURE_2D, white);
      gl.bindVertexArray(ground.vao); gl.drawElements(gl.TRIANGLES, ground.count, ground.type, 0);
      gl.uniform1i(at.uIsGround, 0);
      const visible = shown();
      for (const piece of visible) if (!piece.blended) paint(piece);
      const glass = visible.filter((piece) => piece.blended).sort((a, b) => Math.hypot(...sub(b.middle, camera)) - Math.hypot(...sub(a.middle, camera)));
      if (glass.length) {
        gl.enable(gl.BLEND); gl.blendFuncSeparate(gl.SRC_ALPHA, gl.ONE_MINUS_SRC_ALPHA, gl.ZERO, gl.ONE); gl.depthMask(false);
        for (const piece of glass) paint(piece);
        gl.depthMask(true); gl.disable(gl.BLEND);
      }
      gl.bindVertexArray(null);
    }
    function paint(piece) {
      const { at } = main;
      if (piece.both) gl.disable(gl.CULL_FACE); else gl.enable(gl.CULL_FACE);
      gl.uniform4fv(at.uBase, piece.base); gl.uniform3fv(at.uGlow, piece.glow); gl.uniform2fv(at.uSurface, piece.surface);
      gl.uniform1f(at.uCut, piece.cut); gl.uniform1i(at.uUnlit, piece.unlit ? 1 : 0); gl.uniform1i(at.uTextured, piece.texture ? 1 : 0);
      gl.bindTexture(gl.TEXTURE_2D, piece.texture || white);
      gl.bindVertexArray(piece.vao); gl.drawElements(gl.TRIANGLES, piece.count, piece.type, 0);
    }

    // ----- чистовой кадр: сумма кадров со светом с разных сторон -----

    const SAMPLES = phone ? 64 : 96;
    const directions = skyDirections(SAMPLES);
    let sum = null, samples = 0, reveal = 0;
    // Видеокарта считает отдельно от страницы: новое задание — только когда готово прежнее, иначе на слабом компьютере
    // кнопки перестали бы отвечать. `goal` — сколько кадров сложить: слабой видеокарте меньше, совсем слабой — ни одного.
    let goal = SAMPLES, burst = 1, fence = null, asked = 0, heavy = 0;
    function free(now) {
      if (!fence) return true;
      if (gl.clientWaitSync(fence, 0, 0) === gl.TIMEOUT_EXPIRED && now - asked < 4000) { burst = 1; return false; }
      gl.deleteSync(fence); fence = null;
      const each = (now - asked) / burst;
      // Первый кадр долгий у всех: видеокарта готовит память — судим со второго.
      if (each > 70 && ++heavy > 1) goal = each > 250 ? 0 : Math.min(goal, 32);
      burst = now - asked < 24 ? Math.min(phone ? 2 : 8, burst + 1) : 1;
      return true;
    }
    function targets() {
      const { width, height } = canvas;
      if (sum && sum.width === width && sum.height === height) return sum;
      if (sum) { for (const t of [sum.color, sum.total]) gl.deleteTexture(t); gl.deleteRenderbuffer(sum.depth); gl.deleteFramebuffer(sum.one); gl.deleteFramebuffer(sum.all); }
      const layer = () => {
        const texture = gl.createTexture();
        gl.bindTexture(gl.TEXTURE_2D, texture);
        gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA16F, width, height, 0, gl.RGBA, gl.HALF_FLOAT, null);
        for (const [name, value] of [[gl.TEXTURE_MIN_FILTER, gl.NEAREST], [gl.TEXTURE_MAG_FILTER, gl.NEAREST], [gl.TEXTURE_WRAP_S, gl.CLAMP_TO_EDGE], [gl.TEXTURE_WRAP_T, gl.CLAMP_TO_EDGE]]) gl.texParameteri(gl.TEXTURE_2D, name, value);
        const target = gl.createFramebuffer();
        gl.bindFramebuffer(gl.FRAMEBUFFER, target);
        gl.framebufferTexture2D(gl.FRAMEBUFFER, gl.COLOR_ATTACHMENT0, gl.TEXTURE_2D, texture, 0);
        return [texture, target];
      };
      gl.activeTexture(gl.TEXTURE0);
      const [color, one] = layer();
      const buffer = gl.createRenderbuffer();
      gl.bindRenderbuffer(gl.RENDERBUFFER, buffer);
      gl.renderbufferStorage(gl.RENDERBUFFER, gl.DEPTH_COMPONENT24, width, height);
      gl.framebufferRenderbuffer(gl.FRAMEBUFFER, gl.DEPTH_ATTACHMENT, gl.RENDERBUFFER, buffer);
      const whole = gl.checkFramebufferStatus(gl.FRAMEBUFFER) === gl.FRAMEBUFFER_COMPLETE;
      const [total, all] = layer();
      gl.bindFramebuffer(gl.FRAMEBUFFER, null);
      sum = { width, height, color, one, depth: buffer, total, all, whole };
      return sum;
    }
    function cover(texture, { scale = 1, alpha = 1, raw = false }) {
      gl.disable(gl.DEPTH_TEST); gl.disable(gl.CULL_FACE);
      gl.useProgram(quad.made); gl.activeTexture(gl.TEXTURE0); gl.bindTexture(gl.TEXTURE_2D, texture);
      gl.uniform1i(quad.at.uTexture, 0); gl.uniform1f(quad.at.uScale, scale); gl.uniform1f(quad.at.uAlpha, alpha); gl.uniform1i(quad.at.uRaw, raw ? 1 : 0);
      gl.bindVertexArray(flat); gl.drawArrays(gl.TRIANGLES, 0, 3); gl.bindVertexArray(null);
    }
    function gather() {
      const into = targets();
      const direction = directions[samples];
      castShadow(skyMap, direction);
      gl.bindFramebuffer(gl.FRAMEBUFFER, into.one);
      draw({ shift: [(((samples * 0.7548776662) % 1) - 0.5) * 2 / canvas.width, (((samples * 0.5698402910) % 1) - 0.5) * 2 / canvas.height], direction, linear: true });
      gl.bindFramebuffer(gl.FRAMEBUFFER, into.all);
      gl.viewport(0, 0, canvas.width, canvas.height);
      if (!samples) { gl.clearColor(0, 0, 0, 0); gl.clear(gl.COLOR_BUFFER_BIT); }
      gl.enable(gl.BLEND); gl.blendFunc(gl.ONE, gl.ONE);
      cover(into.color, { raw: true });
      gl.disable(gl.BLEND);
      gl.bindFramebuffer(gl.FRAMEBUFFER, null);
      samples += 1;
    }
    function present(alpha) {
      if (alpha < 1) draw({});
      gl.viewport(0, 0, canvas.width, canvas.height);
      gl.enable(gl.BLEND); gl.blendFunc(gl.SRC_ALPHA, gl.ONE_MINUS_SRC_ALPHA);
      cover(sum.total, { scale: 1 / samples, alpha });
      gl.disable(gl.BLEND);
    }

    // ----- ход времени -----

    let stageLinear = lightOf(stage);
    let loop = 0, last = 0, rest = 0, closed = false, slow = 0;
    const wake = () => { samples = 0; reveal = 0; rest = 0; if (!loop && !closed) { last = performance.now(); loop = requestAnimationFrame(tick); } };
    function tick(now) {
      loop = 0;
      if (closed || gl.isContextLost()) return;
      const dt = clamp((now - last) / 1000, 0.001, 0.05); last = now;
      let moving = false;
      if (travel) {
        const t = clamp((now - travel.start) / travel.time, 0, 1), k = smooth(t), { from, to } = travel;
        for (const key of ['yaw', 'pitch', 'zoom']) view[key] = from[key] + (to[key] - from[key]) * k;
        view.target = from.target.map((v, i) => v + (to.target[i] - v) * k);
        if (t === 1) travel = null;
        moving = true;
      } else if (Math.abs(speed.yaw) + Math.abs(speed.pitch) > 0.004) {
        view.yaw += speed.yaw * dt; tilt(speed.pitch * dt);
        const drag = Math.exp(-6 * dt); speed.yaw *= drag; speed.pitch *= drag;
        moving = true;
      }
      if (fingers.size) moving = true;
      if (moving || rest === 0) {
        const start = performance.now();
        aim(); draw({}); onFrame((p) => { const q = project(matrix, p); return q[2] > 0 ? [(q[0] + 1) / 2, (1 - q[1]) / 2] : null; }, camera);
        gl.flush();
        samples = 0; reveal = 0; rest = 1;
        // Видеокарта не успевает — картинка чуть мельче, зато движется ровно.
        slow = now && dt > 0.045 && moving ? slow + 1 : Math.max(0, slow - 0.25);
        if (slow > 8 && sharp > 1 && performance.now() - start >= 0) { sharp = Math.max(1, sharp - 0.5); slow = 0; resize(); }
      } else if (fine && !fingers.size && targets().whole && !(document.hidden)) {
        if (samples < goal && free(now)) {
          burst = Math.min(burst, goal - samples); asked = now;
          for (let i = 0; i < burst; i++) gather();
          fence = gl.fenceSync(gl.SYNC_GPU_COMMANDS_COMPLETE, 0); gl.flush();
        }
        if (samples >= Math.min(goal, 32) && samples && (reveal < 1 || samples >= goal)) { reveal = Math.min(1, reveal + 0.1); present(smooth(reveal)); }
        if (samples >= goal && (reveal === 1 || !goal)) return;
      } else return;
      loop = requestAnimationFrame(tick);
    }

    let sharp = Math.min(window.devicePixelRatio || 1, phone ? 2 : 2);
    function resize() {
      const w = Math.max(1, Math.round(canvas.clientWidth * sharp)), h = Math.max(1, Math.round(canvas.clientHeight * sharp));
      if (w === canvas.width && h === canvas.height) return;
      canvas.width = w; canvas.height = h;
      wake();
    }
    const watcher = new ResizeObserver(resize);
    watcher.observe(canvas);

    // ----- пальцы, мышь, клавиши -----

    const fingers = new Map();
    let spread = 0, middle = null, stamp = 0;
    function tilt(by) { view.pitch = clamp(view.pitch + by, 0.05, Math.PI / 2 - 0.0008); }
    /** Сдвиг вида: точка, на которую смотрим, остаётся рядом с моделью. */
    function slide(dx, dy) {
      const k = 2 * Math.tan(FOV / 2) * view.distance / Math.max(1, canvas.clientHeight);
      const right = [Math.cos(view.yaw), 0, -Math.sin(view.yaw)], back = [Math.sin(view.yaw) * Math.cos(view.pitch), Math.sin(view.pitch), Math.cos(view.yaw) * Math.cos(view.pitch)], up = cross(back, right);
      view.target = view.target.map((v, i) => clamp(v - right[i] * dx * k + up[i] * dy * k, box.min[i] - radius * 0.1, box.max[i] + radius * 0.1));
    }
    function zoom(factor) { view.zoom = clamp(view.zoom * factor, 0.12, 2.2); }
    const both = () => {
      const [a, b] = [...fingers.values()];
      return { spread: Math.hypot(a.x - b.x, a.y - b.y), middle: [(a.x + b.x) / 2, (a.y + b.y) / 2] };
    };
    const taken = () => { travel = null; speed.yaw = speed.pitch = 0; if (mode !== 'around') { mode = 'around'; } onTouch(); wake(); };
    const on = (name, handler, options) => canvas.addEventListener(name, handler, options);
    on('pointerdown', (event) => {
      canvas.setPointerCapture?.(event.pointerId);
      fingers.set(event.pointerId, { x: event.clientX, y: event.clientY, slides: event.button === 2 || event.shiftKey });
      if (fingers.size === 2) ({ spread, middle } = both());
      stamp = performance.now(); travel = null; speed.yaw = speed.pitch = 0;
    });
    on('pointermove', (event) => {
      const finger = fingers.get(event.pointerId);
      if (!finger) return;
      const dx = event.clientX - finger.x, dy = event.clientY - finger.y;
      if (!dx && !dy) return;
      finger.x = event.clientX; finger.y = event.clientY;
      if (fingers.size === 1 && !finger.slides) {
        const now = performance.now(), dt = clamp((now - stamp) / 1000, 0.004, 0.1); stamp = now;
        const turn = -dx * 0.0085, lift = dy * 0.0075;
        taken();
        view.yaw += turn; tilt(lift);
        speed.yaw = clamp(turn / dt, -7, 7) * 0.7; speed.pitch = clamp(lift / dt, -5, 5) * 0.7;
      } else if (fingers.size === 1) { taken(); slide(dx, dy); } else if (fingers.size === 2) {
        const next = both();
        taken();
        if (spread > 0) zoom(spread / Math.max(1, next.spread));
        slide(next.middle[0] - middle[0], next.middle[1] - middle[1]);
        ({ spread, middle } = next);
      }
    });
    const lift = (event) => {
      if (!fingers.delete(event.pointerId)) return;
      if (fingers.size === 2) ({ spread, middle } = both());
      if (fingers.size || performance.now() - stamp > 60) speed.yaw = speed.pitch = 0;
      if (still) speed.yaw = speed.pitch = 0;
      wake();
    };
    on('pointerup', lift); on('pointercancel', lift);
    on('contextmenu', (event) => event.preventDefault());
    on('wheel', (event) => {
      event.preventDefault();
      const step = event.deltaY * (event.deltaMode === 1 ? 16 : 1);
      taken(); zoom(Math.exp(clamp(step, -120, 120) * (event.ctrlKey ? 0.010 : 0.0016)));
    }, { passive: false });
    on('dblclick', () => { taken(); reset(); });
    const KEYS = { ArrowLeft: () => { view.yaw -= 0.12; }, ArrowRight: () => { view.yaw += 0.12; }, ArrowUp: () => tilt(0.09), ArrowDown: () => tilt(-0.09), '+': () => zoom(0.86), '=': () => zoom(0.86), '-': () => zoom(1.16) };
    on('keydown', (event) => {
      if (event.key === 'Home' || event.key === '0') { event.preventDefault(); taken(); return reset(); }
      const act = KEYS[event.key];
      if (!act || event.metaKey || event.ctrlKey || event.altKey) return;
      event.preventDefault(); taken(); act();
    });
    on('webglcontextlost', (event) => { event.preventDefault(); if (!closed) onLost(); });

    function reset() { mode = 'around'; go(place(HOME.yaw, HOME.pitch)); }
    const visible = () => { if (!document.hidden) wake(); };
    document.addEventListener('visibilitychange', visible);

    resize();
    if (!canvas.width) { canvas.width = 640; canvas.height = 480; }
    // Первый показ: модель чуть поворачивается к зрителю — видно, что её можно крутить.
    if (!still) { view.yaw = HOME.yaw - 0.7; view.pitch = HOME.pitch; view.zoom = 1.06; go(place(HOME.yaw, HOME.pitch), 1.5); } else wake();

    return {
      box: about || box,
      top() { mode = 'top'; go(top()); },
      around() { reset(); },
      get mode() { return mode; },
      zoom(factor) { taken(); zoom(factor); },
      show(part, visibleNow) { if (visibleNow) hide.delete(part); else hide.add(part); castShadow(sunMap, SUN); wake(); },
      stage(color) { stage = color; stageLinear = lightOf(stage); wake(); },
      /** Чистовой кадр готов и дальше ничего не рисуется. */
      get settled() { return !loop; },
      close() {
        closed = true; cancelAnimationFrame(loop); watcher.disconnect(); document.removeEventListener('visibilitychange', visible);
        gl.getExtension('WEBGL_lose_context')?.loseContext();
      },
    };
  }

  window.ModelViewer = { open, parse };
})();
