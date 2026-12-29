import * as T from 'three';
import {G,NOISE,M,P,rnd,reseed,inst} from './world.js';
import {V,YARD} from './data.js';
import {MAP,PL as PLOT_,S as ST,DECK,NODECK,DECKFILL,DRIVE,CROSS,PORCH,SLABS,STEPS,GATEX,HB,GB} from './layout.js';
// Пять улучшений картинки. Каждое включается отдельно, чтобы сравнить «было» и «стало».
export const FX={pbr:true,refl:true,inst:true,bloom:true,grade:true,ao:true,vol:true,soft:true,deep:true,pom:true,dof:true,eye:true,glow:true};

// ——— выход на экран: HDR-кадр → свечение → цвет
const FS='varying vec2 v;void main(){v=uv;gl_Position=vec4(position.xy,0.,1.);}';
export const LOOKS={
 nat:{n:'Естественно',wb:[1.035,1,.97],con:1.09,sat:.99,vib:.14,ol:.85,sh:[-.008,.002,.014],hi:[.024,.009,-.024],vig:.26},
 kino:{n:'Кино',wb:[1.03,1,.97],con:1.12,sat:.95,vib:.16,ol:.8,sh:[-.022,.004,.03],hi:[.045,.016,-.04],vig:.36},
 film:{n:'Тёплая плёнка',wb:[1.07,1.01,.9],con:1,sat:.94,vib:.1,ol:.7,sh:[.02,.01,.008],hi:[.03,.012,-.035],vig:.3},
 mag:{n:'Журнал',wb:[1,1,1.01],con:1.02,sat:.86,vib:.2,ol:.9,sh:[.014,.014,.016],hi:[.012,.01,.004],vig:.1}};
export function makePipe(R,{low=false}={}){
 const qs=new T.Scene(),qc=new T.OrthographicCamera(-1,1,1,-1,0,1),q=new T.Mesh(new T.PlaneGeometry(2,2));q.frustumCulled=false;qs.add(q);
 const o={type:T.HalfFloatType,depthBuffer:false,minFilter:T.LinearFilter,magFilter:T.LinearFilter};
 const main=new T.WebGLRenderTarget(4,4,{type:T.HalfFloatType,samples:low?2:4,depthTexture:new T.DepthTexture(4,4,T.UnsignedIntType)}),RT=()=>new T.WebGLRenderTarget(4,4,o),ao=[RT(),RT()],vo=[RT(),RT()],df=RT(),ey=[0,1].map(()=>new T.WebGLRenderTarget(1,1,{...o,minFilter:T.NearestFilter,magFilter:T.NearestFilter}));const mip=[...Array(6)].map(()=>new T.WebGLRenderTarget(4,4,o));
 const dn=new T.ShaderMaterial({uniforms:{t:{value:null},px:{value:new T.Vector2()},th:{value:-1}},depthTest:false,depthWrite:false,vertexShader:FS,fragmentShader:`varying vec2 v;uniform sampler2D t;uniform vec2 px;uniform float th;
 vec3 s(float x,float y){vec3 c=min(texture2D(t,v+px*vec2(x,y)).rgb,vec3(24.));if(th>0.){float l=max(c.r,max(c.g,c.b));float k=clamp(l-th+.35,0.,.7);k=k*k/1.4;c*=max(l-th,k)/max(l,1e-4);c/=1.+l*.06;}return c;}
 void main(){vec3 c=s(0.,0.)*.125+(s(-1.,-1.)+s(1.,-1.)+s(-1.,1.)+s(1.,1.))*.125+(s(-2.,-2.)+s(2.,-2.)+s(-2.,2.)+s(2.,2.))*.03125+(s(0.,-2.)+s(-2.,0.)+s(2.,0.)+s(0.,2.))*.0625;gl_FragColor=vec4(c,1.);}`});
 // ——— общий расчёт по глубине кадра
 const C0={tD:{value:main.depthTexture},uPI:{value:new T.Matrix4()},uP:{value:new T.Matrix4()},uRz:{value:new T.Vector2()}},DP=`varying vec2 v;uniform sampler2D tD;uniform mat4 uPI,uP;uniform vec2 uRz;
 float ig(vec2 p){return fract(52.9829189*fract(dot(p,vec2(.06711056,.00583715))));}
 vec3 vp(vec2 u){vec4 p=uPI*vec4(vec3(u,texture2D(tD,u).r)*2.-1.,1.);return p.xyz/p.w;}
 `,mk=(u,f)=>new T.ShaderMaterial({uniforms:{...C0,...u},depthTest:false,depthWrite:false,vertexShader:FS,fragmentShader:DP+f});
 // тени в углах и под предметами
 const mAO=mk({},`void main(){vec3 P=vp(v);if(-P.z>240.){gl_FragColor=vec4(1.);return;}vec2 e=1./uRz;vec3 r=vp(v+vec2(e.x,0.))-P,l=P-vp(v-vec2(e.x,0.)),u=vp(v+vec2(0.,e.y))-P,d=P-vp(v-vec2(0.,e.y));vec3 N=normalize(cross(abs(r.z)<abs(l.z)?r:l,abs(u.z)<abs(d.z)?u:d));
  float a=ig(gl_FragCoord.xy)*6.2832,s=0.,R=mix(.55,1.6,smoothstep(3.,30.,-P.z)),pr=min(.16,R*uP[1][1]*.5/-P.z);for(int i=0;i<12;i++){float t=(float(i)+.5)/12.,g=float(i)*2.4+a;vec2 o=vec2(cos(g)*uRz.y/uRz.x,sin(g))*t*pr;vec3 D=vp(v+o)-P;float dd=dot(D,D);s+=max(0.,dot(D,N)-.012-.0016*-P.z)/(dd+.02)*smoothstep(R*R*1.6,R*R*.3,dd)*(.35+.65*sqrt(dd));}
  gl_FragColor=vec4(vec3(clamp(1.-s*.24,0.,1.)),1.);}`);
 const mBl=mk({t:{value:null},px:{value:new T.Vector2()},sh:{value:.6}},`uniform sampler2D t;uniform vec2 px;uniform float sh;void main(){float z=vp(v).z,w=0.;vec4 c=vec4(0.);for(int y=-1;y<=2;y++)for(int x=-1;x<=2;x++){vec2 u=v+(vec2(float(x),float(y))-.5)*px;float k=exp(-abs(vp(u).z-z)*sh/(1.+abs(z)*.06));c+=texture2D(t,u)*k;w+=k;}gl_FragColor=c/max(w,1e-4);}`);
 // лучи солнца: дымка светится там, куда солнце достаёт
 const mV=mk({tS:{value:null},uSM:{value:new T.Matrix4()},uCW:{value:new T.Matrix4()},uCP:{value:new T.Vector3()},uSD:G.uSD,uVC:{value:new T.Color()},uAC:{value:new T.Color()},uDn:{value:.004},uT:G.uT},`uniform sampler2D tS;uniform mat4 uSM,uCW;uniform vec3 uCP,uSD,uVC,uAC;uniform float uDn,uT;
  float up_(vec4 q){return dot(q,vec4(255./256.,255./65536.,255./16777216.,1./16777216.));}
  float hh(vec2 p){p=fract(p*vec2(123.34,456.21));p+=dot(p,p+45.32);return fract(p.x*p.y);}float n2(vec2 p){vec2 i=floor(p),f=fract(p);f=f*f*(3.-2.*f);return mix(mix(hh(i),hh(i+vec2(1,0)),f.x),mix(hh(i+vec2(0,1)),hh(i+vec2(1,1)),f.x),f.y);}
  float hg(float m,float g){return (1.-g*g)/pow(1.+g*g-2.*g*m,1.5)*.0796;}
  void main(){vec3 W=(uCW*vec4(vp(v),1.)).xyz,d=W-uCP;float L=min(length(d),72.);d=normalize(d);float st=L/16.,j=ig(gl_FragCoord.xy),Tr=1.,mu=dot(d,uSD),ph=hg(mu,.7)*1.05+hg(mu,-.2)*.3;vec3 a=vec3(0.);
   for(int i=0;i<16;i++){vec3 p=uCP+d*st*(float(i)+j);float den=uDn*(exp(-max(p.y,0.)*.17)+.12)*(.45+1.1*n2(p.xz*.13+vec2(uT*.12,p.y*.3)));vec4 s=uSM*vec4(p,1.);s.xyz/=s.w;float lit=1.;if(s.x>0.&&s.x<1.&&s.y>0.&&s.y<1.&&s.z<1.)lit=step(s.z-.0015,dot(texture2D(tS,s.xy),vec4(1.,1./256.,1./65536.,1./16777216.))*(255./256.));
    a+=Tr*den*st*(uVC*ph*lit+uAC);Tr*=exp(-den*st);}gl_FragColor=vec4(a,Tr);}`);
 // фокус камеры: резкое то, куда смотрим
 const mD=mk({t:{value:null},uF:{value:10},uA:{value:0}},`uniform sampler2D t;uniform float uF,uA;float F_;float cc(float z){return clamp((1./F_-1./z)*uA,-1.,1.);}
  void main(){F_=0.;for(int i=0;i<9;i++)F_+=1./max(.4,-vp(vec2(.5,uF)+(vec2(float(i%3),float(i/3))-1.)*.035).z);F_=9./F_;float z=-vp(v).z,c0=cc(z),a=ig(gl_FragCoord.xy)*6.28;vec3 c=texture2D(t,v).rgb;float w=1.;for(int i=0;i<26;i++){float r=sqrt((float(i)+.5)/26.),g=float(i)*2.39996+a;vec2 u=v+vec2(cos(g),sin(g))*r*vec2(uRz.y/uRz.x,1.)*.0165;float zi=-vp(u).z,ci=abs(cc(zi));if(zi>z)ci=min(ci,abs(c0));float k=smoothstep(r-.25,r+.05,ci);vec3 q=min(texture2D(t,u).rgb,vec3(12.));c+=q*k*(1.+dot(q,vec3(.15)));w+=k*(1.+dot(q,vec3(.15)));}gl_FragColor=vec4(c/w,abs(c0));}`);
 // глаз привыкает к свету
 const mE=mk({t:{value:null},pv:{value:null},k:{value:1}},`uniform sampler2D t,pv;uniform float k;void main(){float s=0.,w=0.;for(int y=0;y<9;y++)for(int x=0;x<9;x++){vec2 u=(vec2(float(x),float(y))+.5)/9.;float q=1.2-length(u-.5);s+=log(max(dot(min(texture2D(t,u).rgb,vec3(6.)),vec3(.2,.7,.1)),.002))*q;w+=q;}float l=s/w;gl_FragColor=vec4(mix(texture2D(pv,vec2(.5)).r,l,k),0.,0.,1.);}`);
 const up=new T.ShaderMaterial({uniforms:{t:{value:null},px:{value:new T.Vector2()},k:{value:1}},depthTest:false,depthWrite:false,transparent:true,blending:T.CustomBlending,blendSrc:T.OneFactor,blendDst:T.OneFactor,vertexShader:FS,fragmentShader:`varying vec2 v;uniform sampler2D t;uniform vec2 px;uniform float k;vec3 s(float x,float y){return texture2D(t,v+px*vec2(x,y)).rgb;}
 void main(){vec3 c=s(0.,0.)*.25+(s(-1.,0.)+s(1.,0.)+s(0.,-1.)+s(0.,1.))*.125+(s(-1.,-1.)+s(1.,-1.)+s(-1.,1.)+s(1.,1.))*.0625;gl_FragColor=vec4(c*k,1.);}`});
 const g=n=>({value:n});const fin=new T.ShaderMaterial({uniforms:{t:g(null),b:g(null),uB:g(0),uG:g(0),wb:g(new T.Vector3(1,1,1)),con:g(1),sat:g(1),vib:g(0),ol:g(0),sh:g(new T.Vector3()),hi:g(new T.Vector3()),vig:g(0),uT:G.uT,as:g(1),pv:g(null),uW:g(-1),tA:g(null),tV:g(null),tF:g(null),tE:g(null),px:g(new T.Vector2()),uAO:g(0),uVo:g(0),uDf:g(0),uEy:g(0),uKy:g(-1.6)},depthTest:false,depthWrite:false,vertexShader:FS,fragmentShader:`varying vec2 v;uniform sampler2D t,b,pv,tA,tV,tF,tE;uniform vec2 px;uniform float uAO,uVo,uDf,uEy,uKy;uniform float uW;uniform float uB,uG,con,sat,vib,ol,vig,uT,as;uniform vec3 wb,sh,hi;
 float h2(vec2 p){p=fract(p*vec2(443.89,441.42));p+=dot(p,p+19.19);return fract(p.x*p.y);}
 void main(){vec3 c=texture2D(t,v).rgb;
  if(uEy>0.){vec3 n=(texture2D(t,v+vec2(px.x,0.)).rgb+texture2D(t,v-vec2(px.x,0.)).rgb+texture2D(t,v+vec2(0.,px.y)).rgb+texture2D(t,v-vec2(0.,px.y)).rgb)*.25;vec3 a=c/(1.+c),b0=n/(1.+n);a=clamp(a+clamp((a-b0)*.55,-.05,.05),0.,.985);c=a/(1.-a);}
  if(uDf>0.){vec4 f=texture2D(tF,v);c=mix(c,f.rgb,smoothstep(.08,.3,f.a)*uDf);}
  if(uAO>0.){float a=texture2D(tA,v).r;a=mix(1.,a,uAO*(1.-.45*smoothstep(.6,2.4,max(c.r,max(c.g,c.b)))));c*=mix(vec3(a),vec3(1.),a*.4);}
  if(uVo>0.){vec4 f=texture2D(tV,v);c=mix(c,c*f.a+f.rgb,uVo);}
  if(uEy>0.){float e=clamp(exp((uKy-texture2D(tE,vec2(.5)).r)*.42),.72,1.65);c*=mix(1.,e,uEy);}
  if(uB>0.)c+=texture2D(b,v).rgb*uB;
  if(uG>0.){c*=mix(vec3(1.),wb,uG);c=.18*pow(max(c,0.)/.18,vec3(mix(1.,con,uG)));}
  gl_FragColor=vec4(c,1.);
  #include <tonemapping_fragment>
  #include <colorspace_fragment>
  if(uG>0.){vec3 d=gl_FragColor.rgb,d0=d;
   // зелень из «кислотной» в природную, оливковую
   float gd=max(0.,d.g-max(d.r,d.b));d.r+=gd*.42*ol;d.g-=gd*.14*ol;d.b+=gd*.02*ol;
   float l=dot(d,vec3(.2126,.7152,.0722)),mx=max(d.r,max(d.g,d.b)),mn=min(d.r,min(d.g,d.b));
   d=mix(vec3(l),d,sat*(1.+vib*(1.-(mx-mn))));
   d+=sh*pow(1.-l,3.)+hi*smoothstep(.35,1.,l);
   vec2 p=(v-.5)*vec2(mix(1.,as,.55),1.);d*=1.-vig*smoothstep(.18,.95,length(p)*1.25);
   d+=(h2(v*917.+fract(uT))-.5)*.014;gl_FragColor.rgb=mix(d0,clamp(d,0.,1.),uG);}
  gl_FragColor.rgb+=(h2(v*1311.)-.5)/255.;if(v.x<uW)gl_FragColor=vec4(texture2D(pv,v).rgb,1.);}`});
 const run=(m,t)=>{q.material=m;R.setRenderTarget(t);R.render(qs,qc)};let W=0,H=0;
 let ei=0,first=true;return{main,fin,mV,mD,ey,size(w,h){W=w;H=h;main.setSize(w,h);main.depthTexture.image.width=w;main.depthTexture.image.height=h;main.depthTexture.needsUpdate=true;for(const q of ao)q.setSize(w>>1,h>>1);for(const q of vo)q.setSize(Math.ceil(w/2.5),Math.ceil(h/2.5));df.setSize(w>>1,h>>1);fin.uniforms.px.value.set(1/w,1/h);C0.uRz.value.set(w>>1,h>>1);first=true;let a=w,b=h;for(const m of mip){a=Math.max(2,a>>1);b=Math.max(2,b>>1);m.setSize(a,b)}fin.uniforms.as.value=w/h},
 look(a,b,k){const u=fin.uniforms;for(const n of ['con','sat','vib','ol','vig'])u[n].value=a[n]+(b[n]-a[n])*k;for(const n of ['wb','sh','hi'])u[n].value.set(...a[n].map((x,i)=>x+(b[n][i]-x)*k))},
 render(S,cam,th,sun,dt){const u=fin.uniforms,ac=R.autoClear;R.setRenderTarget(main);R.render(S,cam);
  C0.uPI.value.copy(cam.projectionMatrixInverse);C0.uP.value.copy(cam.projectionMatrix);const bl=(a,b,sh)=>{mBl.uniforms.t.value=a.texture;mBl.uniforms.px.value.set(1/a.width,1/a.height);mBl.uniforms.sh.value=sh;run(mBl,b)};
  if(u.uAO.value>0){run(mAO,ao[0]);bl(ao[0],ao[1],1.6);u.tA.value=ao[1].texture}
  if(u.uVo.value>0&&sun.shadow.map){const m=mV.uniforms;m.tS.value=sun.shadow.map.texture;m.uSM.value.copy(sun.shadow.matrix);m.uCW.value.copy(cam.matrixWorld);m.uCP.value.setFromMatrixPosition(cam.matrixWorld);run(mV,vo[0]);bl(vo[0],vo[1],.35);u.tV.value=vo[1].texture}
  if(u.uDf.value>0){mD.uniforms.t.value=main.texture;run(mD,df);u.tF.value=df.texture}
  if(u.uEy.value>0){const a=ey[ei],b=ey[1-ei];mE.uniforms.t.value=main.texture;mE.uniforms.pv.value=a.texture;mE.uniforms.k.value=first?1:1-Math.exp(-dt*1.7);run(mE,b);u.tE.value=b.texture;ei=1-ei;first=false}
  if(u.uB.value>.001){let s=main.texture,w=W,h=H;R.autoClear=false;for(let i=0;i<mip.length;i++){dn.uniforms.t.value=s;dn.uniforms.px.value.set(1/w,1/h);dn.uniforms.th.value=i?-1:th;run(dn,mip[i]);s=mip[i].texture;w=mip[i].width;h=mip[i].height}
   for(let i=mip.length-1;i>0;i--){up.uniforms.t.value=mip[i].texture;up.uniforms.px.value.set(1/mip[i].width,1/mip[i].height);up.uniforms.k.value=.86;run(up,mip[i-1])}u.b.value=mip[0].texture;R.autoClear=ac}
  u.t.value=main.texture;run(fin,null)}}}

// ——— зеркало: один и тот же двор второй раз, снизу вверх
export function makeMirror(){
 const rt=new T.WebGLRenderTarget(4,4,{type:T.HalfFloatType,generateMipmaps:true,minFilter:T.LinearMipmapLinearFilter,samples:0});const rc=new T.PerspectiveCamera(),n=new T.Vector3(0,1,0),r=new T.Matrix4(),pl=new T.Plane(),cp=new T.Vector4(),qv=new T.Vector4(),B=new T.Matrix4().set(.5,0,0,.5,0,.5,0,.5,0,0,.5,.5,0,0,0,1);
 return{rt,size(w,h){rt.setSize(Math.max(8,w|0),Math.max(8,h|0))},render(R,S,cam,y,hide){
  const at=new T.Vector3(0,y,0),c=new T.Vector3().setFromMatrixPosition(cam.matrixWorld);if(c.y<=y+.02)return false;r.extractRotation(cam.matrixWorld);
  const v=at.clone().sub(c).reflect(n).negate().add(at),t=at.clone().sub(new T.Vector3(0,0,-1).applyMatrix4(r).add(c)).reflect(n).negate().add(at);
  rc.position.copy(v);rc.up.set(0,1,0).applyMatrix4(r).reflect(n);rc.lookAt(t);rc.far=cam.far;rc.updateMatrixWorld();rc.projectionMatrix.copy(cam.projectionMatrix);
  G.uRM.value.copy(B).multiply(rc.projectionMatrix).multiply(rc.matrixWorldInverse);
  pl.setFromNormalAndCoplanarPoint(n,at).applyMatrix4(rc.matrixWorldInverse);cp.set(pl.normal.x,pl.normal.y,pl.normal.z,pl.constant);const p=rc.projectionMatrix,e=p.elements;
  qv.set((Math.sign(cp.x)+e[8])/e[0],(Math.sign(cp.y)+e[9])/e[5],-1,(1+e[10])/e[14]);cp.multiplyScalar(2/cp.dot(qv));e[2]=cp.x;e[6]=cp.y;e[10]=cp.z+1-.003;e[14]=cp.w;
  const on=hide.filter(o=>o.visible);on.forEach(o=>o.visible=false);const rs=G.uRS.value;G.uRS.value=0;G.uRT.value=null;R.setRenderTarget(rt);R.clear();R.render(S,rc);on.forEach(o=>o.visible=true);G.uRS.value=rs;G.uRT.value=rt.texture;G.uRY.value=y;return true}}}

// ——— где трава растёт: карта участка сверху
const [MX,MZ,MW,MH]=MAP,PX=Math.min(14,2000/Math.max(MW,MH)),SX=Math.min(8,1000/Math.max(MW,MH)),fl=v=>v.toFixed(1);
export function makeMask(ring){
 const c=document.createElement('canvas');c.width=MW*PX;c.height=MH*PX;const x=c.getContext('2d',{willReadFrequently:true}),t=new T.CanvasTexture(c);t.flipY=false;t.minFilter=t.magFilter=T.LinearFilter;t.generateMipmaps=false;
 const r=(x0,z0,x1,z1,f)=>{x.fillStyle=f;x.fillRect((x0-MX)*PX,(z0-MZ)*PX,(x1-x0)*PX,(z1-z0)*PX)},cr=(a,b,w,d,f='#000')=>r(a-w/2,b-d/2,a+w/2,b+d/2,f);
 const plot=()=>{x.beginPath();ring.forEach((p,i)=>x[i?'lineTo':'moveTo']((p[0]-MX)*PX,(p[1]-MZ)*PX));x.closePath()};
 const draw=F=>{x.globalCompositeOperation='source-over';r(MX,MZ,MX+MW,MZ+MH,'rgb(70,190,255)');plot();x.fillStyle='rgb(255,120,0)';x.fill();
  // у забора трава выше
  x.save();x.clip();x.strokeStyle='rgb(255,215,0)';x.lineWidth=.8*PX;x.stroke();x.restore();
  r(MX,ST+1.05,MX+MW,ST+9.8,'#000');r(DECK[0]-.05,DECK[1]-.05,DECK[2]+.05,DECK[3]+.36,'#000');for(const q of DECKFILL)r(...q,'#000');if(PORCH)r(...PORCH,'#000');if(DRIVE)r(DRIVE[0]-.03,DRIVE[1],DRIVE[2]+.03,DRIVE[3]+.1,'#000');r(CROSS[0],CROSS[1]-.03,CROSS[2],CROSS[3]+.03,'#000');
  for(const p of SLABS)cr(p[0],p[1],1.27,.64);for(const p of STEPS)cr(p[0],p[1],.64,1.12);
  x.fillStyle=x.strokeStyle='#000';x.lineWidth=.74*PX;x.lineJoin='miter';for(const m of V.levels[0]?.rooms||[]){x.beginPath();m.poly.forEach((p,i)=>x[i?'lineTo':'moveTo']((p[0]-MX)*PX,(p[1]-MZ)*PX));x.closePath();x.fill();x.stroke()}
  for(const f of F)r(f[0]+.18,f[1]+.18,f[2]-.18,f[3]-.18,'#000');t.needsUpdate=true};
 draw([]);return{t,draw,ok:(a,b)=>{const d=x.getImageData(Math.round((a-MX)*PX),Math.round((b-MZ)*PX),1,1).data;return d[0]>200}}}

// ——— трава: каждая травинка считается на видеокарте из своего места на участке
export function makeGrass(mask,n){
 const b=new T.InstancedBufferGeometry(),v=[],id=[];const ys=[0,.45,.78,1],ws=[1,.86,.55,0];ys.forEach((y,i)=>{if(i<3)v.push(-.5*ws[i],y,0,.5*ws[i],y,0);else v.push(0,1,0)});id.push(0,1,2,2,1,3,2,3,4,4,3,5,4,5,6);
 b.setAttribute('position',new T.BufferAttribute(new Float32Array(v),3));b.setAttribute('normal',new T.BufferAttribute(new Float32Array(v.length).map((_,i)=>i%3===1?1:0),3));b.setIndex(id);
 const root=new T.Group();root.R=[];[[.06,0],[.115,.06*n/2],[.21,.115*n/2]].forEach(([sp,inn],i)=>{const g=i?b.clone():b;g.instanceCount=n*n;const u={uCen:{value:new T.Vector2()},uSp:{value:sp},uNn:{value:n},uIn:{value:inn},uK:{value:[1,1.22,1.62][i]},uPx:{value:.001},uMask:{value:mask.t}};
  const m=P(new T.MeshStandardMaterial({color:0xffffff,roughness:.72,side:T.DoubleSide}),{grass:1},u);const o=new T.Mesh(g,m);o.frustumCulled=false;o.receiveShadow=true;o.castShadow=false;root.add(o);root.R.push({u,half:sp*n/2})});
 const f=new T.Vector3();root.aim=(cam,h)=>{cam.getWorldDirection(f);const L=Math.hypot(f.x,f.z)||1,fx=f.x/L,fz=f.z/L,pit=Math.asin(Math.max(-1,Math.min(1,-f.y))),fv=cam.fov*Math.PI/360,a=Math.min(1.5,pit+fv);const d0=a>.05?cam.position.y/Math.tan(a):40;for(const r of root.R){const d=Math.min(70,d0)+r.half*.82;r.u.uCen.value.set(cam.position.x+fx*d,cam.position.z+fz*d);r.u.uPx.value=2*Math.tan(fv)/h}};
 return root}
export const GRASS_V=`
 {float id_=float(gl_InstanceID);vec2 ij_=vec2(mod(id_,uNn),floor(id_/uNn))-uNn*.5,ce_=floor(uCen/uSp)+ij_;float r1=h21(ce_*.371+1.7),r2=h21(ce_*.613+4.1),r3=h21(ce_*.833+9.2);vec2 w_=(ce_+vec2(r1,r2))*uSp;
 vec4 mk=texture2D(uMask,(w_-vec2(${fl(MX)},${fl(MZ)}))/vec2(${fl(MW)},${fl(MH)}));float hf=uNn*uSp*.5,ed=max(abs(w_.x-uCen.x),abs(w_.y-uCen.y));
 float kp=step(r3*.98+.01,mk.r)*smoothstep(hf,hf*.78,ed);if(uIn>0.)kp*=smoothstep(uIn*.72,uIn*.98,ed);
 float cl=vn(w_*.9),t_=position.y,Hh=(.05+.05*r3+.035*cl)*(.55+mk.g*1.35)*uK*kp*(1.-.55*uSnow);float ds=distance(cameraPosition,vec3(w_.x,0.,w_.y));
 float an=r1*6.283,be=r2*6.283;vec2 si=vec2(cos(an),sin(an)),bd=vec2(cos(be),sin(be))*(.25+.75*r3)*Hh*.75;
 float gu=vn(w_*.16-vec2(uT*.55,uT*.2)),wi=(gu*1.25-.35+sin(uT*2.4+w_.x*1.3+r1*4.)*.1)*Hh*.95;
 float wd=max(.0085*uK*(.7+.6*r2),ds*uPx*.62)*step(.01,Hh);
 vec2 of=si*position.x*wd+(bd+vec2(.86,.5)*wi)*t_*t_;transformed=vec3(w_.x+of.x,Hh*t_*(1.-.18*t_)-.004,w_.y+of.y);
 vGr=vec4(t_,r2,mk.b,cl);vWs=w_;}`;

// ——— мелочи, которые делают двор живым
export function makeLife(mask,trees,S){const g=new T.Group();reseed(311);const B=(q,c)=>{const n=q.attributes.position.count,a=new Float32Array(n*3);for(let i=0;i<n;i++)a.set(c,i*3);q.setAttribute('color',new T.BufferAttribute(a,3));return q};
 const merge=L=>{const o={position:[],normal:[],color:[],uv:[]};for(let q of L){q=q.index?q.toNonIndexed():q;for(const k in o)o[k].push(...q.attributes[k].array)}const r=new T.BufferGeometry();for(const k in o)r.setAttribute(k,new T.BufferAttribute(new Float32Array(o[k]),k==='uv'?2:3));return r};
 // ромашки и клевер
 const dc=(r,c,y,n)=>{const q=new T.CircleGeometry(r,n);q.rotateX(-Math.PI/2);q.translate(0,y,0);return B(q,c)};const da=merge([dc(.026,[.95,.95,.9],.1,7),dc(.009,[1,.62,.05],.103,6)]),cl=merge([0,2.1,4.2].map(a=>{const q=new T.CircleGeometry(.014,6);q.rotateX(-Math.PI/2+.25);q.translate(Math.cos(a)*.013,.062,Math.sin(a)*.013);return B(q,[.2,.36,.09])}));
 const vm=P(new T.MeshStandardMaterial({vertexColors:true,roughness:.8,side:T.DoubleSide}),{});const L1=[],L2=[],PA=(PLOT_[2]-PLOT_[0])*(ST-PLOT_[1]),cen=[...Array(Math.min(34,Math.round(PA/72)))].map(()=>[PLOT_[0]+1+rnd()*(PLOT_[2]-PLOT_[0]-2),PLOT_[1]+1+rnd()*(ST-PLOT_[1]-2),.6+rnd()*1.7]);
 for(const [x,z,r] of cen)for(let i=0;i<70*r;i++){const a=rnd()*6.28,q=Math.sqrt(rnd())*r,X=x+Math.cos(a)*q,Z=z+Math.sin(a)*q*.8;if(X<PLOT_[0]+.2||X>PLOT_[2]-.2||Z<PLOT_[1]+.2||Z>ST-.3||!mask.ok(X,Z))continue;(rnd()<.45?L1:L2).push([X,Z,.8+rnd()*.6])}
 g.add(inst(da,vm,L1,false),inst(cl,vm,L2,false));
 // опавшие листья и шишки
 const lf=new T.PlaneGeometry(.055,.04,2,1);{const p=lf.attributes.position;for(let i=0;i<p.count;i++)p.setZ(i,Math.abs(p.getX(i))*.35);lf.rotateX(-Math.PI/2);lf.computeVertexNormals();B(lf,[1,1,1])}
 const L3=[];for(const t of trees)if(t[2]==='Берёза')for(let i=0;i<64;i++){const a=rnd()*6.28,r=Math.pow(rnd(),.6)*4.4,x=t[0]+Math.cos(a)*r,z=t[1]+Math.sin(a)*r;if(x<PLOT_[0]+.2||x>PLOT_[2]-.3||z>ST-.2||z<PLOT_[1]+.2||x>GB[0]-.6&&x<GB[2]+.9&&z>GB[1]-.6&&z<GB[3]+.4)continue;const k=.6+rnd()*.5,onT=x>DECK[0]&&x<DECK[2]&&z>DECK[1]&&z<DECK[3];L3.push([x,z,.8+rnd()*.6,onT?.185:.07,rnd()*6.28,1,[k,k*(.45+rnd()*.35),.05]])}
 g.add(inst(lf,vm,L3,false));
 // галька вдоль дорожек и терраски
 const pg=new T.IcosahedronGeometry(1,1);{const p=pg.attributes.position;for(let i=0;i<p.count;i++)p.setY(i,p.getY(i)*.55);pg.computeVertexNormals();B(pg,[1,1,1])}
 const L4=[],ln=(x0,z0,x1,z1,w,n)=>{for(let i=0;i<n;i++){const t=rnd(),k=.35+rnd()*.5,b=rnd()*.1;L4.push([x0+(x1-x0)*t+(rnd()-.5)*w*(x0===x1?1:0),z0+(z1-z0)*t+(rnd()-.5)*w*(z0===z1?1:0),.014+Math.pow(rnd(),2.4)*.05,.008,rnd()*6.28,1,[k+b,k+b*.5,k]])}};
 const nn=(a,b,k)=>Math.max(20,Math.round(Math.abs(b-a)*k));if(DRIVE){ln(DRIVE[2]+.14,Math.max(DRIVE[1]+.6,CROSS[1]),DRIVE[2]+.14,ST-.1,.28,nn(CROSS[1],ST,58));ln(DRIVE[0]-.16,DRIVE[1]+.4,DRIVE[0]-.16,ST-.1,.26,nn(DRIVE[1],ST,44))}if(!NODECK)ln(DECK[0]+.1,DECK[3]+.48,DECK[2],DECK[3]+.48,.3,nn(DECK[0],DECK[2],58));ln(DRIVE?DRIVE[2]+.1:CROSS[0],CROSS[3]+.17,CROSS[2],CROSS[3]+.17,.22,nn(CROSS[0],CROSS[2],33));if(!YARD)ln(GB[2]+1.4,GB[1]-.4,GB[2]+1.4,DECK[1],.3,nn(GB[1],DECK[1],45));
 g.add(inst(pg,P(new T.MeshStandardMaterial({roughness:.85}),{}),L4,false));
 if(YARD)return g;
 // валуны: на снятом дворе своих не кладём
 const bo=new T.IcosahedronGeometry(1,3);{const p=bo.attributes.position;const h=(x,y,z)=>Math.sin(x*2.1+y*1.3)*.13+Math.sin(z*2.7-x*1.1)*.11+Math.sin(y*4.3+z*3.1)*.05;const u=bo.attributes.uv;for(let i=0;i<p.count;i++){const x=p.getX(i),y=p.getY(i),z=p.getZ(i),k=1+h(x,y,z);p.setXYZ(i,x*k*1.25,Math.max(-.2,y*k*.72),z*k);u.setXY(i,u.getX(i)*3,u.getY(i)*2)}bo.computeVertexNormals()}
 g.add(inst(bo,M.concrete,[[HB[2]+3.9,1.2,.5],[HB[2]+4.6,1.7,.3],[HB[2]+3.5,1.9,.22],[PLOT_[2]-2.2,9.6,.62],[PLOT_[2]-1.7,10.7,.38],[PLOT_[0]+1.6,8.2,.55],[PLOT_[0]+2,9,.32],[HB[2]+1.7,ST-5,.4],[HB[2]+2.2,ST-4.6,.24],[PLOT_[2]-12,PLOT_[1]+1.4,.6],[PLOT_[2]-11.1,PLOT_[1]+1.7,.35]].filter(p=>p[0]>PLOT_[0]+.8&&p[0]<PLOT_[2]-.8&&p[1]>PLOT_[1]+.8&&p[1]<ST-.8&&mask.ok(p[0],p[1])).map(p=>[...p,.02,rnd()*6,1,[.62+rnd()*.2,.6+rnd()*.18,.56+rnd()*.16]])));
 return g}

// ——— гирлянда над террасой и пятна света под фонарями
export function makeLights(add,spots){const g=new T.Group(),bulb=new T.SphereGeometry(.045,10,8),P0=[];const wire=(a,b,n,s)=>{const pts=[];for(let i=0;i<=n;i++){const t=i/n;pts.push(new T.Vector3(a[0]+(b[0]-a[0])*t,a[1]+(b[1]-a[1])*t-Math.sin(Math.PI*t)*s,a[2]+(b[2]-a[2])*t))}g.add(new T.Mesh(new T.TubeGeometry(new T.CatmullRomCurve3(pts),n*3,.006,4),M.black));for(let i=1;i<n;i++)P0.push([pts[i].x,pts[i].z,1,pts[i].y-.05])};
 if(!NODECK){const gx=[DECK[0]+Math.min(5.4,(DECK[2]-DECK[0])*.3),0,DECK[2]-.3],gz=DECK[3]-.15;gx[1]=(gx[0]+gx[2])/2;for(const [x,z] of gx.map(x=>[x,gz])){const m=new T.Mesh(new T.CylinderGeometry(.025,.03,2.9,8),M.frame);m.position.set(x,1.6,z);m.castShadow=true;g.add(m)}
 for(let i=0;i<2;i++)wire([gx[i],3,gz],[gx[i+1],3,gz],Math.max(5,Math.round((gx[i+1]-gx[i])*1.9)),.36);g.add(inst(bulb,M.bulb,P0,false))}
 const c=document.createElement('canvas');c.width=c.height=128;const x=c.getContext('2d'),r=x.createRadialGradient(64,64,0,64,64,64);r.addColorStop(0,'rgba(255,255,255,1)');r.addColorStop(.25,'rgba(255,255,255,.5)');r.addColorStop(.6,'rgba(255,255,255,.12)');r.addColorStop(1,'rgba(255,255,255,0)');x.fillStyle=r;x.fillRect(0,0,128,128);const pm=new T.MeshBasicMaterial({map:new T.CanvasTexture(c),color:0xffb060,transparent:true,blending:T.AdditiveBlending,depthWrite:false,opacity:0,polygonOffset:true,polygonOffsetFactor:-3,polygonOffsetUnits:-3});
 for(const [a,b,s,y] of spots){const m=new T.Mesh(new T.PlaneGeometry(s,s),pm);m.rotation.x=-Math.PI/2;m.position.set(a,y||.075,b);m.renderOrder=2;g.add(m)}g.pm=pm;return g}

// ——— где есть крыша над головой: туда не падает ни снег, ни дождь
export function makeShelter(LV){const c=document.createElement('canvas');c.width=Math.ceil(MW*SX);c.height=Math.ceil(MH*SX);const x=c.getContext('2d'),t=new T.CanvasTexture(c);t.flipY=false;t.minFilter=t.magFilter=T.LinearFilter;t.generateMipmaps=false;const h=(l,y)=>{const k=Math.min(255,Math.round(y*255/14));x.fillStyle=x.strokeStyle=`rgb(${k},${k},${k})`;x.lineWidth=.62*SX;x.lineJoin='miter';for(const m of V.levels[l].rooms){x.beginPath();m.poly.forEach((p,i)=>x[i?'lineTo':'moveTo']((p[0]-MX)*SX,(p[1]-MZ)*SX));x.closePath();x.fill();x.stroke()}};
 const draw=F=>{x.fillStyle='#000';x.fillRect(0,0,c.width,c.height);V.levels.forEach((l,i)=>h(i,LV[i]+l.h+.05));for(const f of F){const k=Math.min(255,Math.round(f[4]*255/14));x.fillStyle=`rgb(${k},${k},${k})`;x.fillRect((f[0]-MX)*SX,(f[1]-MZ)*SX,(f[2]-f[0])*SX,(f[3]-f[1])*SX)}t.needsUpdate=true};draw([]);return{t,draw}}

// ——— дождь, снег, светлячки и пылинки на солнце
export function makeAir(low){const g=new T.Group();const base=(n,v)=>{const p=new Float32Array(n*3),q=[];for(let i=0;i<n;i++)for(let k=0;k<3;k++)p[i*3+k]=rnd();const b=new T.BufferGeometry();b.setAttribute('position',new T.BufferAttribute(p,3));return b};const U={uT:G.uT,uShel:G.uShel,uRain:G.uRain,uSnow:G.uSnow,uK:{value:1},uH:{value:800},uN:G.uN};
 const O=`uniform sampler2D uShel;float op(vec3 w){float h=texture2D(uShel,(w.xz-vec2(${fl(MX)},${fl(MZ)}))/vec2(${fl(MW)},${fl(MH)})).r*14.;return h<.2?1.:step(h,w.y);}`;
 // дождь: тонкие штрихи
 {const n=low?900:2600,p=new Float32Array(n*6),e=new Float32Array(n*2);for(let i=0;i<n;i++){const a=[rnd(),rnd(),rnd()];p.set([...a,...a],i*6);e[i*2+1]=1}const b=new T.BufferGeometry();b.setAttribute('position',new T.BufferAttribute(p,3));b.setAttribute('e',new T.BufferAttribute(e,1));
  const m=new T.LineSegments(b,new T.ShaderMaterial({uniforms:U,transparent:true,depthWrite:false,vertexShader:`attribute float e;uniform float uT,uRain;varying float a;${O}void main(){vec3 B=vec3(34.,17.,34.),p=position*B;p.y-=uT*(13.+position.x*4.);p.x-=uT*1.6;p=mod(p-cameraPosition+B*.5,B)-B*.5+cameraPosition;p.y=max(p.y,.02);vec3 w=p;p+=vec3(.045,.42,0.)*e;a=op(w)*(1.-e*.8)*step(position.z,uRain);gl_Position=projectionMatrix*viewMatrix*vec4(p,1.);if(a<.01)gl_Position=vec4(2.,2.,2.,1.);}`,fragmentShader:`uniform float uN;varying float a;void main(){gl_FragColor=vec4(vec3(.75,.82,.92)*mix(.9,.25,uN),a*.34);}`}));m.frustumCulled=false;g.add(m);g.rain=m}
 {const m=new T.Points(base(low?1200:4200),new T.ShaderMaterial({uniforms:U,transparent:true,depthWrite:false,vertexShader:`uniform float uT,uSnow,uH;varying float a;${O}void main(){vec3 B=vec3(36.,16.,36.),p=position*B;p.y-=uT*(.9+position.x*.7);p.x+=sin(uT*.7+position.z*40.)*.5;p.z+=cos(uT*.6+position.x*40.)*.5;p=mod(p-cameraPosition+B*.5,B)-B*.5+cameraPosition;a=op(p)*step(.02,p.y)*step(position.z,uSnow);vec4 q=viewMatrix*vec4(p,1.);gl_Position=projectionMatrix*q;gl_PointSize=clamp(uH*.028/-q.z,1.5,9.);if(a<.01)gl_Position=vec4(2.,2.,2.,1.);}`,fragmentShader:`uniform float uN;varying float a;void main(){float d=length(gl_PointCoord-.5);gl_FragColor=vec4(vec3(1.05,1.08,1.14)*mix(1.,.3,uN),a*smoothstep(.5,.15,d)*.9);}`}));m.frustumCulled=false;g.add(m);g.snow=m}
 // светлячки ночью
 {const m=new T.Points(base(low?70:130),new T.ShaderMaterial({uniforms:U,transparent:true,depthWrite:false,blending:T.AdditiveBlending,vertexShader:`uniform float uT,uH,uN,uK;varying float a;${O}void main(){vec3 p=vec3(${fl(PLOT_[0]+1)}+position.x*${fl(PLOT_[2]-PLOT_[0]-2)},.25+position.y*1.7,${fl(PLOT_[1]+1)}+position.z*${fl(ST-PLOT_[1]-2)});p+=vec3(sin(uT*.5+position.y*50.),sin(uT*.8+position.x*60.)*.35,cos(uT*.45+position.z*50.))*.7;a=op(p)*uK*smoothstep(.55,.95,uN)*pow(.5+.5*sin(uT*1.6+position.x*90.),3.);vec4 q=viewMatrix*vec4(p,1.);gl_Position=projectionMatrix*q;gl_PointSize=clamp(uH*.05/-q.z,2.,11.);if(a<.01)gl_Position=vec4(2.,2.,2.,1.);}`,fragmentShader:`varying float a;void main(){float d=length(gl_PointCoord-.5);gl_FragColor=vec4(vec3(2.6,3.,.6)*a*smoothstep(.5,.0,d),1.);}`}));m.frustumCulled=false;g.add(m);g.fly=m}
 {const m=new T.Points(base(low?90:220),new T.ShaderMaterial({uniforms:U,transparent:true,depthWrite:false,blending:T.AdditiveBlending,vertexShader:`uniform float uT,uH,uN,uK,uRain,uSnow;varying float a;void main(){vec3 B=vec3(9.,3.4,9.),p=position*B+vec3(sin(uT*.21+position.y*30.),uT*.05+sin(uT*.3+position.x*30.)*.2,cos(uT*.19+position.x*30.))*.6;p=mod(p-cameraPosition+B*.5,B)-B*.5+cameraPosition;vec4 q=viewMatrix*vec4(p,1.);a=uK*(1.-uN)*(1.-uRain)*(1.-uSnow)*smoothstep(.6,1.6,-q.z)*(.4+.6*sin(uT+position.x*70.));gl_Position=projectionMatrix*q;gl_PointSize=clamp(uH*.007/-q.z,1.,4.);}`,fragmentShader:`varying float a;void main(){gl_FragColor=vec4(vec3(1.,.9,.7)*max(a,0.)*.3*smoothstep(.5,.1,length(gl_PointCoord-.5)),1.);}`}));m.frustumCulled=false;g.add(m)}
 g.U=U;return g}

// ——— бра на фасаде: свет вверх и вниз по стене
export function makeSconces(L){const g=new T.Group();const c=document.createElement('canvas');c.width=128;c.height=256;const x=c.getContext('2d'),d=x.createImageData(128,256);for(let j=0;j<256;j++)for(let i=0;i<128;i++){const y=(j+.5)/256,X=(i-63.5)/64,w=.10+.62*Math.pow(y,.62),e=Math.max(0,1-Math.pow(Math.abs(X)/w,2.6)),k=e*Math.exp(-y*3.1)*Math.pow(1-y,1.6)*Math.min(1,y*14)*1.25+Math.exp(-(Math.pow(X/.16,2)+Math.pow((y-.03)/.05,2)))*.7;const v=Math.min(255,k*255);d.data.set([v,v,v,255],(j*128+i)*4)}x.putImageData(d,0,0);const t=new T.CanvasTexture(c);
 const m=new T.MeshBasicMaterial({map:t,color:0xffa64d,transparent:true,blending:T.AdditiveBlending,depthWrite:false,polygonOffset:true,polygonOffsetFactor:-2,polygonOffsetUnits:-2});for(const s of L){const q=new T.Group();q.position.set(s.p[0],s.y,s.p[1]);q.rotation.y=Math.atan2(s.o[0],s.o[1]);const b=new T.Mesh(new T.BoxGeometry(.09,.2,.09),M.black);b.position.z=.05;b.castShadow=false;q.add(b);for(const k of [1,-1]){const W=Math.min(1.5,s.w*.96),a=new T.Mesh(new T.PlaneGeometry(W,1.7),m);a.position.set(0,k*.95,.006);if(k>0)a.rotation.z=Math.PI;a.renderOrder=2;q.add(a);const e=new T.Mesh(new T.BoxGeometry(.07,.012,.07),M.strip);e.position.set(0,k*.104,.05);q.add(e)}g.add(q)}g.m=m;return g}
