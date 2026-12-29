import * as T from 'three';
import {V,LIVE} from './data.js';
import {lvlHas,HB} from './layout.js';
import {M,Batch,wb,boxUV,fixUV,SC,rnd,P} from './world.js';
export {V,lvlHas};
// План: x вправо, y вниз → сцена x, z. Стены снаружи толще нарисованных: утеплитель и отделка.
const TH=.34;
const SL=.34;export const LV=[];V.levels.forEach((l,i)=>LV.push(i?LV[i-1]+V.levels[i-1].h+SL:.18));export const TOP=Math.max(0,V.levels.length-1),ROOF1=(LV[TOP]??.18)+(V.levels[TOP]?.h??2.7);
// свои полы живут в самой комнате (`fl`), у примера – только в сцене
const SAVED=LIVE.state||{},WALLS=SAVED.walls||{},FLOORS=LIVE.demo&&SAVED.floors||{};
// рисунок пола из приложения → материал сцены
const floorKind=f=>{const p=f&&f.pattern||'';return /walnut/.test(p)?'walnut':/marble/.test(p)?'marble':/concrete|microcement/.test(p)?'concrete':/tile/.test(p)?'tile':'oak'};
const tint=(g,hex)=>{const c=new T.Color(hex||'#f1ece4'),n=g.attributes.position.count,a=new Float32Array(n*3);for(let i=0;i<n;i++)a.set([c.r,c.g,c.b],i*3);g.setAttribute('color',new T.BufferAttribute(a,3));return g};
const offset=(q,t)=>{let a=0;q.forEach((p,i)=>{const n=q[(i+1)%q.length];a+=p[0]*n[1]-n[0]*p[1]});const s=a>0?1:-1;return q.map((p,i)=>{const b=q[(i-1+q.length)%q.length],n=q[(i+1)%q.length];const d1=[p[0]-b[0],p[1]-b[1]],d2=[n[0]-p[0],n[1]-p[1]],l1=Math.hypot(...d1)||1,l2=Math.hypot(...d2)||1;const n1=[d1[1]/l1*s,-d1[0]/l1*s],n2=[d2[1]/l2*s,-d2[0]/l2*s];return Math.abs(n1[0]*n2[0]+n1[1]*n2[1])>.9?[p[0]+n1[0]*t,p[1]+n1[1]*t]:[p[0]+(n1[0]+n2[0])*t,p[1]+(n1[1]+n2[1])*t]})};
const slab=(q,h,k)=>{const s=new T.Shape(q.map(p=>new T.Vector2(p[0],-p[1])));const g=new T.ExtrudeGeometry(s,{depth:h,bevelEnabled:false});g.rotateX(-Math.PI/2);const p=g.attributes.position,n=g.attributes.normal,u=g.attributes.uv,S=SC[k]||1;for(let i=0;i<p.count;i++)Math.abs(n.getY(i))>.5?u.setXY(i,p.getX(i)/S,p.getZ(i)/S):u.setXY(i,(Math.abs(n.getX(i))>.5?p.getZ(i):p.getX(i))/S,p.getY(i)/S);return g};
const wet=/Сан|Душ|Ван|Пост|Клад|Bath|Toilet|Shower|Laundry|Baño|Aseo|Lavad|卫|浴|洗衣/i,GAR=/гараж|garage|garaje|车库/i,FAM=/семейн|family|familiar|起居/i,KIT=/кухн|kitchen|cocina|厨房/i;

export function buildHouse(){
 const root=new T.Group(),g=V.levels.map(()=>new T.Group()),roof=V.levels.map(()=>new T.Group()),bra=[],pick=[],rooms=[],glow=[];
 g.forEach((q,i)=>root.add(q,roof[i]));
 for(let l=0;l<V.levels.length;l++){const base=LV[l],lev=V.levels[l],B=new Batch(),R=new Batch(),top=lev.h;
  for(const r of lev.rooms){
   const cx=r.poly.reduce((a,p)=>a+p[0],0)/r.poly.length,cz=r.poly.reduce((a,p)=>a+p[1],0)/r.poly.length;let ar=0;r.poly.forEach((p,i)=>{const n=r.poly[(i+1)%r.poly.length];ar+=p[0]*n[1]-n[0]*p[1]});ar=Math.abs(ar/2);
   const saved=FLOORS[r.id],want=saved||(r.fl?floorKind(r.fl):GAR.test(r.name)?'floorC':wet.test(r.name)?'tile':'oak'),fk=want==='concrete'?'floorC':want,fm=M[fk].clone();fm.onBeforeCompile=M[fk].onBeforeCompile;fm.customProgramCacheKey=M[fk].customProgramCacheKey;
   const f=new T.Mesh(slab(r.poly,.04,fk),fm);f.position.y=base-.02;f.receiveShadow=true;f.userData={k:'room',room:r.name,area:ar,c:[cx,cz],l,mat:fk};g[l].add(f);pick.push(f);rooms.push({id:r.id,n:r.name,a:ar,x:cx,z:cz,l,f,poly:r.poly,open:r.open});
   // перекрытие под комнатой и потолок
   B.add(l?'plaster':'concrete',slab(offset(r.poly,TH-.02),l?SL-.04:.2,'plaster'),0,l?base-SL+.01:base-.2,0);
   R.add('inner',tint(slab(offset(r.poly,.05),.05,'inner'),'#f4f1ec'),0,base+top-.02,0);const wc=r.wall||'#f1ece4';
   // стены
   const in_=(W,H,D,x,y,z,a)=>{const q=new T.BoxGeometry(W,H,D);boxUV(q,W,H,D,SC.inner||1);B.add('inner',tint(q,wc),x,y,z,a)};
   for(const w of r.faces){const a=w.a,b=w.b,L=Math.hypot(b[0]-a[0],b[1]-a[1]);if(L<.05)continue;const u=[(b[0]-a[0])/L,(b[1]-a[1])/L],o=w.o,out=!w.s,th=out?TH:.06;
    const e0=out?((w.d[0]-a[0])*-u[0]+(w.d[1]-a[1])*-u[1])/.15*TH:0,e1=out?((w.c[0]-b[0])*u[0]+(w.c[1]-b[1])*u[1])/.15*TH:0;
    const hs=r.open.map(q=>{const p=t=>((t[0]-a[0])*u[0]+(t[1]-a[1])*u[1]),ds=t=>Math.abs((t[0]-a[0])*o[0]+(t[1]-a[1])*o[1]);const m=[(q.a[0]+q.b[0])/2,(q.a[1]+q.b[1])/2];if(ds(m)>.12)return null;const s=Math.min(p(q.a),p(q.b)),e=Math.max(p(q.a),p(q.b));return e>.02&&s<L-.02?{s:Math.max(0,s),e:Math.min(L,e),y0:q.e,y1:Math.min(top-.04,q.e+q.h),k:q.k,q}:null}).filter(Boolean).sort((x,y)=>x.s-y.s);
    const cut=[];let c=-e0;for(const h of hs){if(h.s>c+.01)cut.push([c,h.s,0,top]);if(h.y0>.02)cut.push([h.s,h.e,0,h.y0]);if(h.y1<top-.02)cut.push([h.s,h.e,h.y1,top]);c=h.e}if(c<L+e1-.01)cut.push([c,L+e1,0,top]);
    const ang=-Math.atan2(u[1],u[0]);const at=(s,d)=>[a[0]+u[0]*s+o[0]*d,a[1]+u[1]*s+o[1]*d];
    // наружная отделка: своя сетка у каждой стены, её можно нажать
    const mid=at(L/2,TH/2),south=o[1]>.5,east=o[0]>.5;let mk='plaster';if(out){if(l===0)mk=GAR.test(r.name)?(south?'slats':'plaster'):south||east?'stone':'plaster';else mk=FAM.test(r.name)?'slats':L<1.5?'slats':'plaster';if(LIVE.facade)mk=LIVE.facade;mk=WALLS[w.key]||SAVED.facade||mk}
    if(out&&l===0&&!GAR.test(r.name))for(const [s0,s1,y0,y1] of cut)if(y0===0&&y1===top&&s1-s0>.62&&bra.length<16){const n=s1-s0>5?2:1;for(let i=0;i<n;i++)bra.push({p:at(s0+(s1-s0)*(i+.5)/n,TH+.004),o,y:base+1.95,w:(s1-s0)/n})}
    const F=out?new Batch():null;
    for(const [s0,s1,y0,y1] of cut){const W=s1-s0,H=y1-y0,Lo=l&&y0===0?SL:0;
     if(out){const p=at((s0+s1)/2,TH-.04);const gg=new T.BoxGeometry(W,H+Lo,.08);boxUV(gg,W,H,.08,1);const uv=gg.attributes.uv,S=SC[mk]||1;for(let i=0;i<uv.count;i++)uv.setXY(i,(uv.getX(i)+(s0+s1)/2)/S,(uv.getY(i)+(y0+y1)/2)/S);F.add(mk,gg,p[0],base+(y0+y1-Lo)/2,p[1],ang);
      const q=at((Math.max(0,s0)+Math.min(L,s1))/2,(TH-.08)/2);if(Math.min(L,s1)-Math.max(0,s0)>.01)in_(Math.min(L,s1)-Math.max(0,s0),H,TH-.08,q[0],base+(y0+y1)/2,q[1],ang)}
     else{const q=at((s0+s1)/2,th/2);in_(W,H,th,q[0],base+(y0+y1)/2,q[1],ang)}}
    if(out&&cut.length){const m=F.build();m.children.forEach(x=>{x.userData={k:'wall',mat:mk,area:cut.reduce((s,c)=>s+(c[1]-c[0])*(c[3]-c[2]),0),l,room:r.name,key:w.key,o,uvS:SC[mk]||1};g[l].add(x);pick.push(x)});
     // парапет и тёмная крышка
     const up=lvlHas(l+1,at(L/2,-.3)),lf=L+e0+e1,pc=at((L+e1-e0)/2,TH-.13);if(!up){const ph=l?.42:.3;wb(R,l?'plaster':'plaster',lf,ph+SL,.26,pc[0],base+top+(ph+SL)/2-.02,pc[1],ang);wb(R,'cap',lf+.06,.05,.34,pc[0],base+top+ph+SL,pc[1],ang)}
     // тёплая полоса света под свесом
     if(l&&south&&L>2.4){const q=at(L/2,TH-.16);wb(R,'cap',.01,.01,.01,q[0],base,q[1]);const s=new T.Mesh(new T.BoxGeometry(L-.4,.03,.05),M.strip);s.position.set(q[0],base-SL-.015,q[1]);s.rotation.y=ang;g[1].add(s)}}
    // окна и двери
    if(out)for(const h of hs){const W=h.e-h.s,H=h.y1-h.y0,d=TH-.13,p=at((h.s+h.e)/2,d),yc=base+(h.y0+h.y1)/2;
     if(h.k==='window'||(h.k==='door'&&!GAR.test(r.name)&&!south)){const n=Math.max(1,Math.round(W/1.55)),fr=.055;for(const y of [h.y0+fr/2,h.y1-fr/2])wb(B,'frame',W,fr,.09,p[0],base+y,p[1],ang);for(let i=0;i<=n;i++){const q=at(h.s+fr/2+(W-fr)*i/n,d);wb(B,'frame',fr,H,.09,q[0],yc,q[1],ang)}
      const gl=new T.Mesh(new T.BoxGeometry(W-.06,H-.06,.02),M.glass);gl.position.set(p[0],yc,p[1]);gl.rotation.y=ang;gl.renderOrder=3;gl.userData={k:'window',id:r.id,room:r.name,l,w:W,h:H,c:[cx,cz],o};g[l].add(gl);pick.push(gl);
      if(h.y0>.1){const q=at((h.s+h.e)/2,TH+.04);wb(B,'cap',W+.1,.035,.16,q[0],base+h.y0-.01,q[1],ang)}
      // шторы
      if(W>1.4&&!wet.test(r.name)&&!GAR.test(r.name))for(const sd of [h.s+.16,h.e-.16])for(let i=0;i<5;i++){const q=at(sd+(i-2)*.07,-.1-(i%2)*.035);B.cyl('fabric',.035,.035,H-.02,q[0],yc,q[1],7)}
     }else if(GAR.test(r.name)&&W>1.6){const G2=new Batch();for(let i=0;i<5;i++)wb(G2,'dark',W-.04,H/5-.02,.06,0,-H/2+H/5*(i+.5),0);const m=G2.build();m.position.set(p[0],yc,p[1]);m.rotation.y=ang;m.children.forEach(x=>{x.userData={k:'gate',node:m,h:H,y:yc};pick.push(x)});g[0].add(m)}
     else{const D=new Batch();wb(D,'dark',W-.06,H-.05,.07,0,0,0);D.cyl('gold',.018,.018,1.5,W*.36,0,.07,8);const m=D.build();m.position.set(p[0],yc,p[1]);m.rotation.y=ang;m.children.forEach(x=>{x.userData={k:'door',node:m,w:W};pick.push(x)});g[l].add(m);wb(B,'frame',W,.05,.12,p[0],base+h.y1-.02,p[1],ang)}}
   }
   // кровля над комнатой
   if(l===TOP||!lvlHas(l+1,[cx,cz])||GAR.test(r.name)||KIT.test(r.name)){R.add(l<TOP&&GAR.test(r.name)?'green':'gravel',slab(offset(r.poly,TH-.2),.2,'gravel'),0,base+top+.06,0)}
   furnish(r,B,base,glow,l,top);
  }
  const bm=B.build();g[l].add(bm);const rm=R.build();rm.children.forEach(x=>{x.userData={k:'roof',l};pick.push(x)});roof[l].add(rm)}
 // мелочи на крыше: панели, вентиляция, дымоход
 const X=new Batch(),TR=V.levels[TOP]?.rooms||[],ins=(x,z,r)=>[[-r,-r],[r,-r],[r,r],[-r,r],[0,0]].every(q=>lvlHas(TOP,[x+q[0],z+q[1]])),tb=TR.flatMap(r=>r.poly),tx=tb.map(p=>p[0]),tz=tb.map(p=>p[1]),spots=[];
 for(let z=Math.min(...tz)+1;z<Math.max(...tz)-.6;z+=.5)for(let x=Math.min(...tx)+1;x<Math.max(...tx)-.6;x+=.5)if(ins(x,z,.8))spots.push([x,z]);
 const pickAt=(x,z)=>spots.reduce((a,p)=>!a||Math.hypot(p[0]-x,p[1]-z)<Math.hypot(a[0]-x,a[1]-z)?p:a,null),mx=(HB[0]+HB[2])/2,ch=pickAt(HB[2]-3.4,HB[1]+5.4),vt=pickAt(HB[0]+8,HB[1]+5),sk=pickAt(HB[0]+9.8,HB[1]+7.4);let pn=0;
 for(let j=0;j<2;j++)for(let i=0;i<6&&pn<8;i++){const x=mx+.7+(i-(j?0:0))*1.75-(HB[2]-HB[0]<14?3:0),z=HB[1]+3.2+j*1.9;if(!ins(x,z,.95)||ch&&Math.hypot(x-ch[0],z-ch[1])<1.5)continue;pn++;X.add('solar',new T.BoxGeometry(1.65,.04,1),x,ROOF1+.75,z,0,.32);wb(X,'metal',.04,.5,.04,x,ROOF1+.5,z-.4)}
 if(ch){wb(X,'stone',.9,1.5,.9,ch[0],ROOF1+.9,ch[1]);wb(X,'cap',1.02,.07,1.02,ch[0],ROOF1+1.68,ch[1])}if(vt)X.cyl('metal',.09,.09,.6,vt[0],ROOF1+.5,vt[1]).cyl('metal',.13,.13,.12,vt[0],ROOF1+.85,vt[1]);if(sk&&spots.length>60&&(!ch||Math.hypot(sk[0]-ch[0],sk[1]-ch[1])>2)){wb(X,'glass',1.4,.12,1.4,sk[0],ROOF1+.42,sk[1]);wb(X,'frame',1.5,.2,1.5,sk[0],ROOF1+.32,sk[1])}
 if(roof[TOP])roof[TOP].add(X.build());
 // колонны под консолями второго этажа
 for(let l=1;l<V.levels.length;l++){const C=new Batch(),seen=[];for(const r of V.levels[l].rooms){const mx=r.poly.reduce((a,p)=>a+p[0],0)/r.poly.length,mz=r.poly.reduce((a,p)=>a+p[1],0)/r.poly.length;for(const p of r.poly){const x=p[0]+Math.sign(mx-p[0])*.0,z=p[1]+Math.sign(mz-p[1])*-.02;if(V.levels[l].rooms.filter(q=>q.poly.some(k=>Math.hypot(k[0]-p[0],k[1]-p[1])<.3)).length>1)continue;if([[.5,0],[-.5,0],[0,.5],[0,-.5],[0,0]].some(d=>lvlHas(l-1,[p[0]+d[0],p[1]+d[1]]))||seen.some(q=>Math.hypot(q[0]-x,q[1]-z)<1.6))continue;seen.push([x,z]);const y0=l>1?LV[l-1]:0;wb(C,'frame',.14,LV[l]-SL-y0,.14,x,(LV[l]-SL+y0)/2,z)}}if(seen.length)g[l-1].add(C.build())}
 return{root,g,roof,bra,pick,rooms,glow,chimney:ch}}

function furnish(r,B,y,glow,l,top){
 for(const f of r.fur){const w=f.w,d=f.d,h=Math.max(.05,f.h),q=new Batch(),a=-f.r*Math.PI/180,k=f.k;const N=f.n.toLowerCase();
  const E=y+(f.e||0);const b=(m,W,H,D,x,Y,z,R)=>q.rbox(m,W,H,D,x,Y,z,0,R??.04);
  if(k==='sofa'){const arm=Math.min(.22,w*.12);b('fabric',w,.22,d,0,.22,0,.08);const n=Math.max(1,Math.round((w-2*arm)/.85));for(let i=0;i<n;i++){const cw=(w-2*arm)/n;b('fabric',cw-.03,.18,d*.7,-w/2+arm+cw*(i+.5),.41,d*.1,.07);b('fabric',cw-.05,.42,.2,-w/2+arm+cw*(i+.5),.62,-d/2+.24,.08)}b('fabric',arm,.5,d,-w/2+arm/2,.36,0,.09);b('fabric',arm,.5,d,w/2-arm/2,.36,0,.09);b('terra',.42,.34,.14,-w/2+arm+.3,.62,.02,.06);b('grey',.4,.32,.14,w/2-arm-.3,.62,.02,.06)}
  else if(k==='bed'){b('wood',w+.06,.26,d,0,.2,0,.04);b('white',w-.04,.24,d-.1,0,.42,.02,.1);b('fabric',w+.02,.12,d*.62,0,.55,d*.17,.06);b('wood',w+.12,1.1,.09,0,.55,-d/2+.02,.04);for(const s of w>1.2?[-1,1]:[0])b('white',Math.min(.66,w*.42),.16,.42,s*w*.24,.6,-d/2+.36,.08);b('terra',w+.03,.05,.5,0,.63,d*.36,.03)}
  else if(k==='table'||k==='desk'){const t=h>1.1?.75:h;b('wood',w,.05,d,0,t-.025,0,.02);for(const s of [-1,1])for(const e of [-1,1])q.box('frame',.05,t-.05,.05,s*(w/2-.07),(t-.05)/2,e*(d/2-.07));if(w>1.2){q.cyl('white',.07,.05,.24,w*.12,t+.12,0,12);q.rbox('gold',.3,.02,.2,-w*.2,t+.01,0,0,.01)}}
  else if(k==='chair'){if(w>.65){b('terra',w,.2,d,0,.34,0,.08);b('terra',w,.5,.16,0,.62,-d/2+.1,.08);b('terra',.13,.32,d*.9,-w/2+.07,.5,0,.06);b('terra',.13,.32,d*.9,w/2-.07,.5,0,.06)}else{b('fabric',w*.92,.07,d*.9,0,.46,0,.03);b('fabric',w*.9,.42,.05,0,.74,-d/2+.05,.03);for(const s of [-1,1])for(const e of [-1,1])q.cyl('wood',.015,.02,.44,s*w*.38,.22,e*d*.36,8)}}
  else if(k==='kitchen'){const H=h>1.4?h:.9;if(H>1.4){b('dark',w,H,d,0,H/2,0,.02)}else{b('dark',w,.86,d,0,.43,0,.02);b('white',w+.02,.05,d+.03,0,.9,0,.01);if(d<.8&&w>1.6){b('dark',w,.7,.34,0,1.95,-d/2+.17,.02);q.box('strip',w-.1,.02,.03,0,1.59,-d/2+.3)}q.cyl('gold',.015,.015,.3,w*.2,1.05,-d*.25,8);q.box('black',.58,.012,.5,-w*.2,.93,0)}}
  else if(k==='storage'){const H=Math.min(h,2.5);if(/книж|стелл/.test(N)){b('wood',w,H,.03,0,H/2,-d/2+.02,.01);for(let i=0;i<=5;i++)q.box('wood',w,.03,d,0,H*i/5,0);for(const s of [-1,1])q.box('wood',.03,H,d,s*w/2,H/2,0);for(let i=0;i<5;i++)for(let x=-w/2+.1;x<w/2-.15;x+=.055+rnd()*.03)if(rnd()>.25)q.box(['terra','white','grey','green','gold','dark'][rnd()*6|0],.035,.2+rnd()*.1,d*.6,x,H*i/5+.14,0)}else{b('white',w,H,d,0,H/2,0,.02);const n=Math.max(1,Math.round(w/.55));for(let i=1;i<n;i++)q.box('grey',.006,H-.06,.004,-w/2+w*i/n,H/2,d/2+.001)}}
  else if(k==='plant'){q.cyl('white',.14,.19,.36,0,.18,0,18);const s=Math.max(.7,Math.min(1.5,h||1.2));for(let i=0;i<9;i++){const g=new T.PlaneGeometry(s*.62,s*.62);q.add('leaf',withCol(g),Math.sin(i*2.4)*.13,.36+s*.18+i%3*s*.2,Math.cos(i*2.4)*.13,i*.7,(rnd()-.5)*.6)}}
  else if(k==='light'||k==='floorlamp'){if(k==='floorlamp'){q.cyl('frame',.13,.13,.02,0,.01,0).cyl('frame',.012,.012,1.45,0,.73,0,8).cyl('lamp',.19,.14,.24,0,1.52,0,20);glow.push([f.x,E+1.5,f.y,l])}else if(f.m==='pendant'){const Y=top-(f.e||0);q.cyl('frame',.006,.006,.7,0,Y-.35,0,6).cyl('lamp',.2,.06,.18,0,Y-.78,0,20);glow.push([f.x,y+top-.9,f.y,l])}else q.box('lamp',.1,.2,.08,0,.1,0)}
  else if(k==='tv'){b('black',w,Math.max(.5,w*.56),.05,0,h>.9?h*.6:w*.4,0,.01)}
  else if(k==='bathtub'){b('white',w,.55,d,0,.28,0,.12);b('water',w*.8,.02,d*.7,0,.5,0,.01)}
  else if(k==='sink'){b('wood',w,.4,d,0,.62,0,.02);b('white',w,.1,d,0,.87,0,.03)}
  else if(k==='toilet'){b('white',w*.9,.38,d*.6,0,.2,d*.12,.1);b('white',w,.8,.16,0,.4,-d/2+.1,.04)}
  else if(k==='shower'){q.box('tile',w,.05,d,0,.025,0);q.box('glass',.02,2,d,w/2,1,0);q.box('glass',w,2,.02,0,1,d/2);q.cyl('gold',.012,.012,2.1,-w/2+.1,1.05,-d/2+.1,8)}
  else if(k==='mirror'){q.box('metal',w,Math.max(.6,h),.02,0,h/2,0)}
  else if(k==='stairs'){const n=16,H=top+SL,long=Math.max(w,d),x=w>d;for(let i=0;i<n;i++){const t=-long/2+long/n*(i+.5);q.rbox('wood',x?long/n+.06:w,.05,x?d:long/n+.06,x?t:0,H/n*(i+1)-.03,x?0:-t,0,.01)}q.box('frame',x?long:.04,.06,x?.04:long,x?0:w/2-.03,.02,x?d/2-.03:0)}
  else if(k==='washer'||k==='appliance'||k==='boiler'){b('white',w,h,d,0,h/2,0,.03);if(k==='washer')q.cyl('black',w*.3,w*.3,.02,0,h*.5,d/2+.01,24,Math.PI/2)}
  else if(k==='decor'){if(f.flat){const sz=Math.min(w,d);b(/ков/.test(N)?'rug':'grey',w,.022,d,0,.012,0,.01);if(sz>1.2){b('fabric',w-.24,.004,d-.24,0,.025,0,.002)}}else b('gold',w*.5,Math.min(.5,h),d*.5,0,.2,0,.05)}
  else if(k==='towel')b('terra',w,.6,.05,0,.3,0,.02);
  for(const m in q.m)for(const g of q.m[m]){g.applyMatrix4(new T.Matrix4().makeRotationY(a));g.translate(f.x,E,f.y);(B.m[m]??=[]).push(g)}}
}
const withCol=g=>{const n=g.attributes.position.count;g.setAttribute('color',new T.BufferAttribute(new Float32Array(n*3).fill(.95),3));return g};
