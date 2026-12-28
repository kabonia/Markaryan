import * as T from 'three';
import {GRASS_V} from './fx.js';
import {MAP,CX,CZ} from './layout.js';
const FL=v=>v.toFixed(1);
import {mergeGeometries} from 'three/examples/jsm/utils/BufferGeometryUtils.js';
import {RoundedBoxGeometry} from 'three/examples/jsm/geometries/RoundedBoxGeometry.js';

// ——— общее для всех материалов: золотая волна съёмки и ветер
export const G={uR:{value:0},uC:{value:new T.Vector2(CX,CZ)},uT:{value:0},uN:{value:0},uPick:{value:0},uRT:{value:null},uRM:{value:new T.Matrix4()},uRY:{value:.07},uRS:{value:1},uWet:{value:.6},uPB:{value:1},uIns:{value:0},uSoft:{value:1},uPom:{value:1},uDeep:{value:1},uCl:{value:1},uSnow:{value:0},uAut:{value:0},uRain:{value:0},uShel:{value:null},uSD:{value:new T.Vector3(0,1,0)},uSC:{value:new T.Color(0,0,0)}};
export const NOISE=`float h21(vec2 p){p=fract(p*vec2(123.34,456.21));p+=dot(p,p+45.32);return fract(p.x*p.y);}
float vn(vec2 p){vec2 i=floor(p),f=fract(p);f=f*f*(3.-2.*f);return mix(mix(h21(i),h21(i+vec2(1,0)),f.x),mix(h21(i+vec2(0,1)),h21(i+vec2(1,1)),f.x),f.y);}`;
// ——— общие куски: мягкие тени, облака, укрытие под крышей, снег, осень, дождь
const COMMON=`float ign_(vec2 p){return fract(52.9829189*fract(dot(p,vec2(.06711056,.00583715))));}
 vec2 vog_(int i,float n,float a){float r=sqrt((float(i)+.5)/n),t=float(i)*2.39996323+a;return vec2(cos(t),sin(t))*r;}
 // 1 – под открытым небом, 0 – под крышей или в доме
 float open_(vec3 w){float h=texture2D(uShel,(w.xz-vec2(${FL(MAP[0])},${FL(MAP[1])}))/vec2(${FL(MAP[2])},${FL(MAP[3])})).r*14.;return h<.2?1.:smoothstep(h-.35,h-.12,w.y);}
 float cloud_(vec2 p){return mix(1.,.3+.7*smoothstep(.6,.4,vn(p*.052+vec2(uT*.05,uT*.022))*.7+vn(p*.14+uT*.06)*.3),uCl);}
 vec3 rip_(vec2 p){vec2 c=floor(p),f=fract(p)-.5;float r=h21(c+7.3),t=fract(uT*1.1+r*7.);f-=(vec2(h21(c+1.1),h21(c+3.7))-.5)*.5;float d=length(f),w=sin((d-t*.42)*46.)*smoothstep(.07,.0,abs(d-t*.42))*(1.-t);return vec3(f/max(d,1e-3)*w,0.).xzy;}
`;
const PCSS=`
 #if defined(USE_SHADOWMAP)&&NUM_DIR_LIGHT_SHADOWS>0
 float pcss_(sampler2D m,vec2 sz,float inten,float bias,float rad,vec4 c){if(uSoft<.5)return getShadow(m,sz,inten,bias,rad,c);vec3 s=c.xyz/c.w;s.z+=bias;if(s.x<.002||s.x>.998||s.y<.002||s.y>.998||s.z>1.)return 1.;
  float a=ign_(gl_FragCoord.xy)*6.2832,zb=0.,n=0.;for(int i=0;i<9;i++){float d=unpackRGBAToDepth(texture2D(m,s.xy+vog_(i,9.,a)*.0095));if(d<s.z){zb+=d;n+=1.;}}
  if(n<.5)return 1.;zb/=n;float pen=clamp((s.z-zb)*179.*.05/88.,.00042,.0115),q=0.;for(int i=0;i<15;i++)q+=step(s.z,unpackRGBAToDepth(texture2D(m,s.xy+vog_(i,15.,a)*pen)));return q/15.;}
 #endif`;
const SC_=T.ShaderChunk,LFB=SC_.lights_fragment_begin.replace('getShadow( directionalShadowMap[ i ], directionalLightShadow.shadowMapSize, directionalLightShadow.shadowIntensity, directionalLightShadow.shadowBias, directionalLightShadow.shadowRadius, vDirectionalShadowCoord[ i ] )','SHF_( directionalShadowMap[ i ], directionalLightShadow.shadowMapSize, directionalLightShadow.shadowIntensity, directionalLightShadow.shadowBias, directionalLightShadow.shadowRadius, vDirectionalShadowCoord[ i ] )').replace('getDirectionalLightInfo( directionalLight, directLight );','getDirectionalLightInfo( directionalLight, directLight );directLight.color*=cl_;');
function common(f,o){
 f=f.replace('#include <shadowmap_pars_fragment>','#include <shadowmap_pars_fragment>'+PCSS).replace('#include <lights_fragment_begin>',`float cl_=cloud_(vW.xz);\n#define SHF_ ${o.grass||o.wind?'getShadow':'pcss_'}\n`+LFB);
 // объёмный камень: швы уходят вглубь
 if(o.pom)f=f.replace('#include <map_fragment>',`vec2 pU=vMapUv;
  #if defined(USE_AOMAP)&&defined(USE_NORMALMAP)
  float ds_=length(vViewPosition);if(uPom>.5&&ds_<26.){vec3 V_=vViewPosition/ds_,N_=normalize(vNormal),e0=dFdx(-vViewPosition),e1=dFdy(-vViewPosition);vec2 s0=dFdx(vMapUv),s1=dFdy(vMapUv);vec3 q1=cross(e1,N_),q0=cross(N_,e0),TT=q1*s0.x+q0*s1.x,BB=q1*s0.y+q0*s1.y;float dt_=max(dot(TT,TT),dot(BB,BB)),sc_=dt_==0.?0.:inversesqrt(dt_);
   vec3 vt=vec3(dot(V_,TT*sc_),dot(V_,BB*sc_),max(dot(V_,N_),.22));vec2 dl=vt.xy/vt.z*${o.pom}*smoothstep(26.,14.,ds_)/12.;float h_=1.,p_=1.,c_=1.;for(int i=0;i<12;i++){c_=textureGrad(aoMap,pU,s0,s1).b;if(h_<=c_)break;p_=c_;pU-=dl;h_-=1./12.;}
   float a_=c_-h_,b_=(h_+1./12.)-p_;pU+=dl*clamp(a_/max(a_+b_,1e-3),0.,1.);}
  #endif
`+SC_.map_fragment.replace(/vMapUv/g,'pU')).replace('#include <roughnessmap_fragment>',SC_.roughnessmap_fragment.replace(/vRoughnessMapUv/g,'pU')).replace('#include <normal_fragment_maps>',SC_.normal_fragment_maps.replace(/vNormalMapUv/g,'pU')).replace('#include <aomap_fragment>',SC_.aomap_fragment.replace(/vAoMapUv/g,'pU'));
 return f}
const SEAS=o=>`{vec3 gs_=inverseTransformDirection(normalize(vNormal),viewMatrix);float op_=uSnow+uAut>.001?open_(vW):0.;
  ${o.leafy?`float au_=uAut*op_*smoothstep(-.1,.5,uAut*1.2-vn(vW.xz*.35)*.55),lu_=dot(diffuseColor.rgb,vec3(.3,.6,.1));diffuseColor.rgb=mix(diffuseColor.rgb,lu_*mix(vec3(2.6,1.5,.12),vec3(2.7,.72,.08),smoothstep(.3,.75,vn(vW.xz*.6+5.))),au_);`:''}
  float sn_=uSnow*op_*smoothstep(${o.wind?'.05,.75,gs_.y*.75+(vn(vW.xz*3.+vW.y*2.)-.35)*.6':'.45,.8,gs_.y+(vn(vW.xz*1.6)-.5)*.3'});diffuseColor.rgb=mix(diffuseColor.rgb,vec3(.86,.89,.94)*(.93+.07*vn(vW.xz*7.)),sn_*${o.wind?'.8':'.97'});roughnessFactor=mix(roughnessFactor,.82,sn_);${o.refl==='wet'?'':'metalnessFactor*=1.-sn_;'}}`;
// отражения, мокрая плитка, вода: общий кусок шейдера
const REFL=k=>`{vec3 gn_=inverseTransformDirection(normalize(vNormal),viewMatrix),wn_=inverseTransformDirection(normal,viewMatrix);float up_=smoothstep(.9,.99,gn_.y)*step(abs(vW.y-uRY),.75);
 if(uRS>0.&&up_>0.){vec4 rp_=uRM*vec4(vW.x,uRY,vW.z,1.);vec2 ru_=rp_.xy/rp_.w+(wn_.xz-gn_.xz)*${k==='water'?'.16':k==='wet'?'.05':'.035'};float ro_=${k==='water'?'0.':k==='wet'?'mix(3.2,.4,pud_)':'clamp(roughnessFactor*5.5,.0,4.)'};
  vec3 rc_=min(texture2D(uRT,clamp(ru_,.002,.998),ro_).rgb,vec3(14.));${k==='wet'?'rc_=mix(rc_,vec3(dot(rc_,vec3(.42,.5,.08))),.82);':''}vec3 V_=normalize(cameraPosition-vW);float f_=pow(1.-max(dot(V_,wn_),0.),5.);
  ${k==='water'?'float k_=.16+.84*pow(1.-max(dot(V_,wn_),0.),2.6);outgoingLight=mix(outgoingLight-reflectedLight.indirectSpecular,rc_,clamp(k_,0.,1.)*uRS*up_);':k==='wet'?'float k_=mix((.03+.62*f_)*wet_,.05+.95*pow(1.-max(dot(V_,wn_),0.),3.6),pud_);outgoingLight+=(rc_-reflectedLight.indirectSpecular*step(.02,wet_))*k_*uRS*up_;':'float k_=(.05+.75*f_)*clamp(1.35-roughnessFactor*1.7,0.,1.);outgoingLight+=rc_*k_*uRS*up_;'}}}`;
export const matReg=[];
export function P(m,o={},U={}){
 m.onBeforeCompile=s=>{Object.assign(s.uniforms,{uR:G.uR,uC:G.uC,uT:G.uT,uN:G.uN,uRT:G.uRT,uRM:G.uRM,uRY:G.uRY,uRS:G.uRS,uWet:G.uWet,uPB:G.uPB,uIns:G.uIns,uSoft:G.uSoft,uPom:G.uPom,uDeep:G.uDeep,uCl:G.uCl,uSnow:G.uSnow,uAut:G.uAut,uRain:G.uRain,uShel:G.uShel,uSD:G.uSD,uSC:G.uSC},U);
  if(o.grass)s.vertexShader='uniform vec2 uCen;uniform float uSp,uNn,uIn,uK,uPx;uniform sampler2D uMask;varying vec4 vGr;varying vec2 vWs;\n'+NOISE+'\n'+s.vertexShader.replace('#include <begin_vertex>','#include <begin_vertex>\n'+GRASS_V);
  s.vertexShader='varying vec3 vW;uniform float uT,uSnow;'+(o.water?'attribute vec3 aB;varying vec3 vB,vLp,vLv;':'')+'\n'+s.vertexShader.replace('#include <project_vertex>',`
  vec4 wp_=vec4(transformed,1.);
  #ifdef USE_INSTANCING
  wp_=instanceMatrix*wp_;
  #endif
  wp_=modelMatrix*wp_;
  ${o.wind?`{float k_=${o.wind==='g'?'uv.y*.035':'.012*max(0.,wp_.y-2.)+length(uv-vec2(0.,.5))*.05'};wp_.x+=sin(uT*1.3+wp_.x*.35+wp_.z*.22)*k_+sin(uT*3.1+wp_.z*1.7)*k_*.3;wp_.z+=cos(uT*1.1+wp_.x*.3)*k_*.6;}`:''}
  vW=wp_.xyz;${o.water?'vB=aB;vLp=position;vLv=transpose(mat3(modelMatrix))*(wp_.xyz-cameraPosition);':''}vec4 mvPosition=viewMatrix*wp_;gl_Position=projectionMatrix*mvPosition;`);
  let f='varying vec3 vW;uniform float uR,uT,uN,uRY,uRS,uWet,uPB,uIns;uniform vec2 uC;uniform vec3 uSD,uSC;uniform sampler2D uRT,uShel;uniform mat4 uRM;uniform float uSoft,uPom,uDeep,uCl,uSnow,uAut,uRain;\n'+(o.grass?'varying vec4 vGr;varying vec2 vWs;\n':'')+NOISE+(o.water?'varying vec3 vB,vLp,vLv;\n':'')+'\n'+COMMON+s.fragmentShader;f=common(f,o);
  if(o.ground)f=f.replace('#include <map_fragment>',`
   vec2 q_=vW.xz;vec3 a_=texture2D(map,q_/1.9).rgb,b_=texture2D(map,mat2(.8,-.6,.6,.8)*q_/5.3).rgb;
   float n1=vn(q_*.11),n2=vn(q_*.42+7.),n3=vn(q_*1.7);
   vec3 c_=mix(a_,b_,.45);
   float in_=step(${FL(MAP[0]+7)},q_.x)*step(q_.x,${FL(MAP[0]+MAP[2]-8)})*step(${FL(MAP[1]+7)},q_.y)*step(q_.y,${FL(MAP[1]+MAP[3]-14)});
   float st_=smoothstep(.42,.58,abs(fract(q_.x/2.6)-.5)*2.);
   c_*=mix(1.,mix(.9,1.1,st_),in_*.85);
   c_*=mix(vec3(.82,.86,.7),vec3(1.1,1.08,.9),n1)*mix(.86,1.1,n2)*mix(.92,1.06,n3);
   vec3 for_=mix(vec3(.10,.085,.045),vec3(.15,.17,.06),n2)*(.75+.5*n3);
   float out_=smoothstep(3.,10.,max(max(${FL(MAP[0]+7)}-q_.x,q_.x-${FL(MAP[0]+MAP[2]-8)}),max(${FL(MAP[1]+7)}-q_.y,q_.y-${FL(MAP[1]+MAP[3]+2)})));
   diffuseColor.rgb*=mix(c_*vec3(.92,.95,.8),for_,out_);`);
  if(o.wind)f=f.replace('#include <normal_fragment_begin>','#include <normal_fragment_begin>\n normal=normalize(vNormal);nonPerturbedNormal=normal;');
  // полости темнее: виден рельеф даже на солнце
  if(!o.grass)f=f.replace('#include <color_fragment>',`#include <color_fragment>
   #ifdef USE_AOMAP
   diffuseColor.rgb*=mix(1.,texture2D(aoMap,vAoMapUv).r,.62);
   #endif`);
  if(o.ground)f=f.replace('#include <normal_fragment_maps>',`if(uPB>.5){vec3 n_=texture2D(normalMap,vW.xz/1.9).xyz*2.-1.;normal=normalize((viewMatrix*vec4(n_.x*1.1,n_.z,-n_.y*1.1,0.)).xyz);}`);
  if(o.refl==='wet')f=f.replace('#include <roughnessmap_fragment>',`#include <roughnessmap_fragment>
   float wn0_=vn(vW.xz*.62+3.)*.62+vn(vW.xz*1.9)*.38,wet_=clamp(uWet+uRain*.4,0.,1.)*uRS*(1.-uSnow)*mix(.12,1.,open_(vW))*smoothstep(.75,.95,inverseTransformDirection(normalize(vNormal),viewMatrix).y),pud_=smoothstep(.55,.72,wn0_+(vn(vW.xz*9.)-.5)*.07+.12*(uWet-.6))*wet_*smoothstep(.96,.995,inverseTransformDirection(normalize(vNormal),viewMatrix).y);
   wet_*=.55+.45*smoothstep(.3,.6,wn0_);diffuseColor.rgb*=mix(vec3(1.),vec3(.58,.6,.63),wet_);diffuseColor.rgb*=1.-.35*pud_;roughnessFactor=mix(mix(roughnessFactor,.34,wet_*.8),.05,pud_);`).replace('#include <normal_fragment_maps>',`#include <normal_fragment_maps>
   {vec2 q_=vW.xz*7.;float t_=uT*1.4;vec3 rp_=vec3(sin(q_.x+t_)*.012,0.,cos(q_.y*1.2+t_*.8)*.012)+rip_(vW.xz*5.)*.5*uRain;normal=normalize(mix(normal,nonPerturbedNormal+(viewMatrix*vec4(rp_,0.)).xyz,pud_));}`);
  if(o.refl==='water')f=f.replace('#include <normal_fragment_maps>',`#include <normal_fragment_maps>
   if(uRS>0.&&inverseTransformDirection(normal,viewMatrix).y>.9){vec2 p_=vW.xz;const float e_=.06;
   #define WV(q) (vn((q)*1.7+uT*.45)*.6+vn((q)*4.1-uT*.7)*.26+vn((q)*9.-uT*1.1)*.08)
   float a_=WV(p_),b_=WV(p_+vec2(e_,0.)),c_=WV(p_+vec2(0.,e_));normal=normalize((viewMatrix*vec4((a_-b_)*.36,1.,(a_-c_)*.36,0.)).xyz);normal=normalize(normal+(viewMatrix*vec4(rip_(vW.xz*4.)*.35*uRain,0.)).xyz);}`)
   .replace('#include <emissivemap_fragment>',`#include <emissivemap_fragment>
   {vec2 p_=vW.xz;float c_=pow(1.-abs(vn(p_*3.+uT*.5)-vn(p_*3.4-uT*.4+9.)),7.);totalEmissiveRadiance+=vec3(.03,.5,.66)*uN*(.75+1.5*c_)*(uDeep>.5&&vB.x>.01?0.:1.);}`);
  if(o.water)f=f.replace('#include <opaque_fragment>',`if(uDeep>.5&&vB.x>.01){vec3 nl_=inverseTransformDirection(normal,viewMatrix);vec3 r_=refract(normalize(vLv),normalize(vec3(nl_.x*.8,1.,nl_.z*.8)),.75);vec3 t3_=vec3(((r_.x>0.?vB.x:-vB.x)-vLp.x)/r_.x,-vB.z/r_.y,((r_.z>0.?vB.y:-vB.y)-vLp.z)/r_.z);
    // плавный спуск: у дальнего торца мельче
    float t_=min(t3_.x,min(t3_.y,t3_.z));vec3 h_=vLp+r_*t_;float bt_=step(t3_.y,min(t3_.x,t3_.z));vec2 u_=bt_>.5?h_.xz:t3_.x<t3_.z?vec2(h_.z,h_.y-vLp.y):vec2(h_.x,h_.y-vLp.y);vec2 g_=abs(fract(u_/.3)-.5),gw_=fwidth(u_/.3)+.001;float ln_=1.-min(smoothstep(.5-gw_.x*1.4-.02,.5,g_.x)+smoothstep(.5-gw_.y*1.4-.02,.5,g_.y),1.)*.22*smoothstep(.5,.1,gw_.x);
    float hh_=h21(floor(u_/.3));vec3 til=mix(vec3(.50,.80,.86),vec3(.72,.92,.95),hh_)*ln_*(bt_>.5?1.:.78);float dp_=vLp.y-h_.y;
    vec2 cq=(h_.xz+vec2(0.,h_.y))*1.5;float ca_=pow(1.-abs(vn(cq*1.6+uT*.5)-vn(cq*1.75-uT*.42+9.)),8.);float dl_=dot(reflectedLight.directDiffuse+reflectedLight.indirectDiffuse,vec3(.33))/max(dot(diffuseColor.rgb,vec3(.33)),.05);
    vec3 wc_=til*(dl_*(.8+1.5*ca_*(1.-uN)))+til*vec3(.18,1.,1.15)*uN*(.8+1.2*ca_)*exp(-abs(h_.x)*.12);wc_*=exp(-t_*vec3(.62,.12,.075));wc_+=vec3(.0,.035,.045)*dl_*(1.-exp(-t_*.35));outgoingLight=wc_+reflectedLight.directSpecular;diffuseColor.a=1.;}
   #include <opaque_fragment>`);
  if(!o.ground&&!o.grass&&!o.water&&!o.glass)f=f.replace('#include <normal_fragment_maps>','#include <normal_fragment_maps>\n'+SEAS(o));
  if(o.ground)f=f.replace('#include <normal_fragment_begin>',`#include <normal_fragment_begin>
   {diffuseColor.rgb=mix(diffuseColor.rgb,diffuseColor.rgb*vec3(1.35,1.02,.6),uAut*.55);float sn_=uSnow*smoothstep(-.35,.25,uSnow*1.1-.35-vn(vW.xz*.9)*.4+vn(vW.xz*.23)*.2);diffuseColor.rgb=mix(diffuseColor.rgb,vec3(.86,.89,.94)*(.9+.1*vn(vW.xz*5.)),sn_*.97);}`);
  if(o.refl)f=f.replace('#include <opaque_fragment>',REFL(o.refl)+'\n#include <opaque_fragment>');
  if(o.glass)f=f.replace('#include <opaque_fragment>',`#include <opaque_fragment>
   if(uRS>0.){vec3 V_=normalize(vViewPosition);float f_=.05+.95*pow(1.-abs(dot(V_,normalize(normal))),4.6);float ba_=mix(mix(.56,.07,uN),.04,uIns),a_=clamp(ba_+f_*(1.-ba_),0.,1.);
    vec3 e_=getIBLRadiance(V_,normal,.02);gl_FragColor=vec4((e_*f_+diffuseColor.rgb*.02*(1.-uN)+reflectedLight.directSpecular)/a_,a_);}`);
  // солнце просвечивает листья и траву
  if(o.wind||o.grass)f=f.replace('#include <opaque_fragment>',`{vec3 V_=normalize(vW-cameraPosition);float b_=pow(max(dot(V_,uSD),0.),3.)*uPB;outgoingLight+=diffuseColor.rgb*vec3(1.05,1.1,.45)*uSC*b_*${o.grass?'(.15+.9*vGr.x)':'.5'}*shT_;}
   #include <opaque_fragment>`).replace('#include <lights_fragment_maps>',`#include <lights_fragment_maps>
   float shT_=1.;
   #if defined(USE_SHADOWMAP)&&(NUM_DIR_LIGHT_SHADOWS>0)
   shT_=cl_*getShadow(directionalShadowMap[0],directionalLightShadows[0].shadowMapSize,directionalLightShadows[0].shadowIntensity,directionalLightShadows[0].shadowBias,directionalLightShadows[0].shadowRadius,vDirectionalShadowCoord[0]);
   #endif`);
  if(o.grass)f=f.replace('#include <map_fragment>',`{float n1=vn(vWs*.11),n2=vn(vWs*.42+7.),st_=smoothstep(.42,.58,abs(fract(vWs.x/2.6)-.5)*2.);
   vec3 a_=mix(vec3(.05,.105,.018),vec3(.135,.235,.045),vGr.x),dry=vec3(.27,.245,.09);a_=mix(a_,dry*(.35+.75*vGr.x),step(.93,vGr.y)*.75+vGr.z*.45);
   a_*=mix(.86,1.14,st_)*mix(vec3(.86,.9,.8),vec3(1.12,1.08,.95),n1)*mix(.84,1.12,n2)*(.8+.4*vGr.y)*(.58+.6*vGr.x);diffuseColor.rgb=mix(a_*1.6*mix(vec3(1.),vec3(1.4,1.02,.55),uAut*.55),vec3(.8,.83,.88),uSnow*.8*vGr.x);}`).replace('#include <normal_fragment_begin>','#include <normal_fragment_begin>\n normal=normalize(vNormal);nonPerturbedNormal=normal;');
  if(o.tint)f=f.replace('#include <map_fragment>','#include <map_fragment>\n'+o.tint);
  s.fragmentShader=f.replace('#include <dithering_fragment>',`#include <dithering_fragment>
  {float d_=distance(vW.xz,uC)+vW.y*.35+vn(vW.xz*1.3+vW.y)*.9;float e_=smoothstep(uR-.9,uR,d_);
   if(e_>0.||d_>uR-2.){vec3 g_=vW*2.,w_=fwidth(g_),l_=abs(fract(g_-.5)-.5)/max(w_,1e-4);l_+=step(w_,vec3(2e-3))*9.;
   float k_=1.-min(min(l_.x,min(l_.y,l_.z)),1.);
   vec3 wire=vec3(.0045,.0047,.0052)+vec3(1.,.55,.02)*k_*.62*exp(-max(0.,d_-uR)*.045);
   gl_FragColor.rgb=mix(gl_FragColor.rgb,wire,e_);
   gl_FragColor.rgb+=vec3(1.,.5,.05)*exp(-pow((d_-uR+.5)/.55,2.))*2.6*step(uR,199.);}}`)};
 m.customProgramCacheKey=()=>JSON.stringify(o);return m}

const L=new T.TextureLoader();
export const load=[];
const tex=(n,r=1,srgb=true)=>{const t=new T.Texture();t.wrapS=t.wrapT=T.RepeatWrapping;t.anisotropy=8;if(srgb)t.colorSpace=T.SRGBColorSpace;t.repeat.set(r,r);load.push(new Promise(ok=>L.load(n,i=>{t.image=i.image;t.needsUpdate=true;ok()},undefined,()=>ok())));return t};
const cv=(w,h,f)=>{const c=document.createElement('canvas');c.width=w;c.height=h;f(c.getContext('2d'),w,h);const t=new T.CanvasTexture(c);t.wrapS=t.wrapT=T.RepeatWrapping;t.anisotropy=8;t.colorSpace=T.SRGBColorSpace;return t};
let seed=7;export const rnd=()=>{seed=(seed*16807)%2147483647;return seed/2147483647};export const reseed=n=>seed=n;
const grain=(a,b,n=9000,s=256)=>cv(s,s,(c)=>{c.fillStyle=a;c.fillRect(0,0,s,s);for(let i=0;i<n;i++){c.globalAlpha=.05+rnd()*.12;c.fillStyle=rnd()>.5?b:'#fff';const r=.5+rnd()*1.6;c.fillRect(rnd()*s,rnd()*s,r,r)}});
const S=(o,p)=>P(new T.MeshStandardMaterial(o),p);
const t_='t/';
export const M={};
export function makeMaterials(){
 const slats=tex(t_+'slats.webp');
 Object.assign(M,{
 ground:S({map:tex(t_+'grass.webp'),normalMap:tex(t_+'grass_n.webp',1,false),roughness:.95},{ground:1}),
 plaster:S({color:0xf3efe8,roughness:.92}),
 slats:S({map:slats,roughness:.72}),
 dark:S({color:0x3a3632,map:slats,roughness:.7}),
 stone:S({map:tex(t_+'stone.webp'),roughness:.9},{pom:'.034'}),
 brick:S({map:cv(512,512,(c,w,h)=>{c.fillStyle='#b9ada0';c.fillRect(0,0,w,h);for(let y=0;y<16;y++)for(let x=-1;x<5;x++){const l=28+rnd()*14;c.fillStyle=`hsl(${12+rnd()*8},${42+rnd()*12}%,${l}%)`;c.fillRect(x*128+(y%2)*64+3,y*32+3,122,26)}}),roughness:.9},{pom:'.03'}),
 inner:S({color:0xffffff,vertexColors:true,roughness:.95}),
 frame:S({color:0x1d1d1e,roughness:.5,metalness:.15}),
 cap:S({color:0x262627,roughness:.55,metalness:.12}),
 gravel:S({map:grain('#8d8a84','#4a4742',16000,512),roughness:1}),
 concrete:S({map:grain('#b4b1aa','#7d7a74',12000,512),roughness:.95},{refl:'wet'}),
 paver:S({map:tex(t_+'paver.webp'),roughness:.93},{refl:'wet'}),
 deck:S({map:slats,color:0xcfc4b6,roughness:.75},{refl:'wet'}),
 oak:S({map:cv(512,512,(c,w,h)=>{for(let y=0;y<8;y++)for(let x=-1;x<3;x++){c.fillStyle=`hsl(${28+rnd()*5},${32+rnd()*8}%,${46+rnd()*9}%)`;const X=x*256+(y%2)*128;c.fillRect(X,y*64,254,62);for(let k=0;k<26;k++){c.fillStyle=`rgba(60,34,14,${.03+rnd()*.07})`;c.fillRect(X+rnd()*200,y*64+rnd()*62,60+rnd()*90,.8)}}}),roughness:.5},{refl:'floor'}),
 tile:S({map:cv(256,256,(c,w,h)=>{c.fillStyle='#cfccc6';c.fillRect(0,0,w,h);c.strokeStyle='#a9a59d';c.lineWidth=2;c.strokeRect(0,0,128,128);c.strokeRect(128,0,128,128);c.strokeRect(0,128,128,128);c.strokeRect(128,128,128,128)}),roughness:.35},{refl:'floor'}),
 asphalt:S({map:grain('#3d3e42','#22232a',16000,512),roughness:.95},{refl:'wet'}),
 glass:S({color:0x9fc0cc,transparent:true,opacity:.2,roughness:.03,metalness:.1,envMapIntensity:2.6,depthWrite:false},{glass:1}),
 water:S({color:0x14a3bd,transparent:true,opacity:.82,roughness:.05,metalness:.1,envMapIntensity:1.6},{refl:'water',water:1,tint:'{vec2 p_=vW.xz;float c_=pow(1.-abs(vn(p_*3.+uT*.5)-vn(p_*3.4-uT*.4+9.)),9.);diffuseColor.rgb+=c_*.35;}'}),
 fabric:S({color:0xd9d2c5,roughness:1}),
 grey:S({color:0x7b7d80,roughness:1}),terra:S({color:0xa5512f,roughness:.95}),
 wood:S({color:0x8a5d3a,roughness:.6}),white:S({color:0xf7f5f0,roughness:.35}),black:S({color:0x141416,roughness:.4}),
 metal:S({color:0x9a9da2,roughness:.35,metalness:.9}),gold:S({color:0xd8a531,roughness:.3,metalness:.9}),
 rug:S({color:0xe6dfd1,roughness:1}),green:S({map:tex(t_+'grass.webp'),color:0xc9d29a,roughness:1}),soil:S({color:0x38281c,roughness:1}),
 roof:S({color:0x565b62,roughness:.6,metalness:.15}),tileRoof:S({color:0x9c4a2c,roughness:.8}),
 solar:S({map:cv(256,256,(c,w,h)=>{c.fillStyle='#0d1c38';c.fillRect(0,0,w,h);c.strokeStyle='#6d83a8';c.lineWidth=1.4;for(let i=0;i<=8;i++){c.beginPath();c.moveTo(i*32,0);c.lineTo(i*32,h);c.moveTo(0,i*32);c.lineTo(w,i*32);c.stroke()}}),roughness:.15,metalness:.5}),
 lamp:new T.MeshStandardMaterial({color:0xfff1d6,emissive:0xffc37a,emissiveIntensity:0}),
 bulb:new T.MeshStandardMaterial({color:0xfff1d6,emissive:0xffb25c,emissiveIntensity:0}),
 strip:new T.MeshStandardMaterial({color:0xffe9c8,emissive:0xffb866,emissiveIntensity:0}),
 fire:new T.MeshBasicMaterial({color:0xffa030,transparent:true,opacity:.9,depthWrite:false,blending:T.AdditiveBlending}),
 bark:S({map:tex(t_+'bark.webp'),roughness:1}),
 birchBark:S({map:cv(128,256,(c,w,h)=>{c.fillStyle='#e9e6df';c.fillRect(0,0,w,h);for(let i=0;i<60;i++){c.fillStyle=`rgba(30,28,26,${.4+rnd()*.5})`;c.fillRect(rnd()*w,rnd()*h,6+rnd()*26,1+rnd()*4)}}),roughness:.9}),
 pine:S({map:tex(t_+'pine.webp'),alphaTest:.42,side:T.DoubleSide,roughness:1,vertexColors:true,color:new T.Color(1.5,1.62,1.2)},{wind:1}),
 leaf:S({map:tex(t_+'birch.webp'),alphaTest:.45,side:T.DoubleSide,roughness:.9,vertexColors:true,color:new T.Color(.66,.7,.46)},{wind:1,leafy:1}),
 flower:S({map:tex(t_+'flower.webp'),alphaTest:.4,side:T.DoubleSide,roughness:.95},{wind:'g'}),
 tuft:S({map:tex(t_+'tuft.webp'),alphaTest:.4,side:T.DoubleSide,roughness:1,color:new T.Color(.78,.86,.55)},{wind:'g'}),
 forest:P(new T.MeshBasicMaterial({map:tex(t_+'forest.webp'),transparent:true,alphaTest:.05,depthWrite:false,fog:true}),{})
 });
 M.floorC=S({map:M.concrete.map,roughness:.5},{refl:'floor'});M.marble=S({color:0xeceae6,roughness:.12},{refl:'floor'});M.walnut=S({map:M.oak.map,color:0x8a5230,roughness:.5},{refl:'floor'});
 for(const k in M)M[k].userData.k=k;setupPBR();
 return M}

// ——— склейка мелких деталей в одну сетку на материал
// ——— PBR: у каждой поверхности цвет, рельеф, блеск и тень в щелях
export const PB={};
function setupPBR(){const T3=(n,rp=1)=>({n:tex(t_+n+'_n.webp',rp,false),o:tex(t_+n+'_o.webp',rp,false)}),C=(n,rp=1)=>({...T3(n,rp),m:tex(t_+n+'.webp',rp)}),v=x=>new T.Vector2(x,x),col=h=>new T.Color(h);
 const sl=T3('slats'),oak=C('oak'),con=C('concrete'),gr=C('gravel',1.7),pl=C('plaster'),fa=C('fabric',2.4),br=C('brick'),st=T3('stone'),pv=T3('paver'),bk=T3('bark'),mb=C('marble'),sm=T3('seam');
 const on={plaster:{...pl,s:v(.9),c:col(0xffffff)},inner:{n:pl.n,s:v(.16)},slats:{...sl,s:v(1.1)},dark:{...sl,s:v(1.1)},deck:{...sl,s:v(1.1)},stone:{...st,s:v(1.35)},brick:{...br,s:v(1.2)},paver:{...pv,s:v(1.1)},concrete:{...con,s:v(.6),c:col(0xf2f2f2)},floorC:{...con,s:v(.5),c:col(0xe9e9e9)},gravel:{...gr,s:v(1.2),c:col(0xe6e4e0)},asphalt:{...gr,s:v(.7),c:col(0x64625f)},oak:{...oak,s:v(.8)},walnut:{...oak,s:v(.8),c:col(0x8a5638)},marble:{...mb,s:v(.2),c:col(0xffffff)},fabric:{...fa,s:v(1.1),c:col(0xf4efe6)},grey:{...fa,s:v(1.1),c:col(0x85878b)},terra:{...fa,s:v(1.1),c:col(0xb4552f)},rug:{...fa,s:v(1.5),c:col(0xf7f2e8)},wood:{...oak,s:v(.8),c:col(0xa97f5c)},roof:{...sm,s:v(1.2),c:col(0x6d6f72)},bark:{...bk,s:v(1.3)},ground:{o:tex(t_+'grass_o.webp',1,false)},soil:{n:gr.n,s:v(1)},tileRoof:{n:sl.n,s:v(1)}};
 for(const k in on){const m=M[k];PB[k]={on:on[k],off:{m:m.map,c:m.color.clone(),r:m.roughness,e:m.metalness,n:k==='ground'?m.normalMap:null}}}}
export function setPBR(v,list=[]){G.uPB.value=v?1:0;const go=(m,k)=>{const p=PB[k];if(!p)return;const a=p.on,b=p.off;m.map=v&&a.m?a.m:b.m;m.color.copy(v&&a.c?a.c:b.c);m.normalMap=v?a.n||b.n:b.n;if(a.s)m.normalScale.copy(a.s);if(k!=='ground'){m.roughnessMap=v&&a.o||null;m.aoMap=v&&a.o||null;m.metalnessMap=null;m.roughness=v&&a.o?1:b.r;m.metalness=v&&k==='roof'?.18:b.e}m.needsUpdate=true};for(const k in PB)go(M[k],k);for(const [m,k] of list)go(m,k)}
export class Batch{constructor(){this.m={}}
 add(k,g,x=0,y=0,z=0,ry=0,rx=0,rz=0,sx=1,sy=1,sz=1){if(k==='roof'&&g.type==='BoxGeometry'){boxUV(g,0,0,0,2);if(rz){const u=g.attributes.uv;for(let i=0;i<u.count;i++)u.setXY(i,u.getY(i),u.getX(i))}}const m=new T.Matrix4().compose(new T.Vector3(x,y,z),new T.Quaternion().setFromEuler(new T.Euler(rx,ry,rz,'YXZ')),new T.Vector3(sx,sy,sz));g=g.index?g.toNonIndexed():g.clone();g.applyMatrix4(m);for(const a of Object.keys(g.attributes))if(!['position','normal','uv','color',k==='water'?'aB':'-'].includes(a))g.deleteAttribute(a);if(k==='water'&&!g.attributes.aB)g.setAttribute('aB',new T.BufferAttribute(new Float32Array(g.attributes.position.count*3),3));(this.m[k]??=[]).push(g);return this}
 box(k,w,h,d,x,y,z,ry=0,uv=1){const g=new T.BoxGeometry(w,h,d);boxUV(g,w,h,d,uv);return this.add(k,g,x,y,z,ry)}
 rbox(k,w,h,d,x,y,z,ry=0,r=.04){const g=new RoundedBoxGeometry(w,h,d,2,Math.min(r,w/2.1,h/2.1,d/2.1));boxUV(g,w,h,d,SC[k]||1);return this.add(k,g,x,y,z,ry)}
 cyl(k,r0,r1,h,x,y,z,seg=16,rx=0,rz=0,ry=0){return this.add(k,new T.CylinderGeometry(r1,r0,h,seg),x,y,z,ry,rx,rz)}
 build(cast=true,recv=true){const g=new T.Group();for(const k in this.m){const has=this.m[k].some(q=>q.attributes.color);if(has)this.m[k].forEach(q=>{if(!q.attributes.color)q.setAttribute('color',new T.BufferAttribute(new Float32Array(q.attributes.position.count*3).fill(1),3))});const m=new T.Mesh(mergeGeometries(this.m[k]),M[k]);m.castShadow=cast&&!['glass','water','fire'].includes(k);m.receiveShadow=recv;m.userData.mat=k;g.add(m)}return g}}
const SC={green:1.6,slats:1.5,dark:1.5,deck:1.5,stone:1.6,brick:1,paver:2.4,oak:1.6,tile:1.2,gravel:2,concrete:2,plaster:1.2,asphalt:4,solar:1.6,bark:1,fabric:.8,grey:.8,terra:.8,rug:.8,wood:1.6,marble:2.4,walnut:1.6,floorC:2,inner:1.2,soil:1,tileRoof:1};
export function boxUV(g,w,h,d,s=1){const p=g.attributes.position,n=g.attributes.normal,u=g.attributes.uv;for(let i=0;i<p.count;i++){const X=p.getX(i),Y=p.getY(i),Z=p.getZ(i),a=Math.abs(n.getX(i))>.5,b=Math.abs(n.getY(i))>.5;u.setXY(i,(a?Z:X)/s,(b?Z:Y)/s)}}
// общий масштаб рисунка материала, метры
export const fixUV=(g,k)=>{const s=SC[k];if(!s)return g;const u=g.attributes.uv;for(let i=0;i<u.count;i++)u.setXY(i,u.getX(i)/s,u.getY(i)/s);return g};
export const wb=(b,k,w,h,d,x,y,z,ry=0)=>{const g=new T.BoxGeometry(w,h,d);boxUV(g,w,h,d,SC[k]||1);return b.add(k,g,x,y,z,ry)};
export {SC};

// ——— растения
const card=(w,h,ax=0)=>{const g=new T.PlaneGeometry(w,h);g.translate(ax*w,0,0);return g};
const shadeSet=(g,c,cen,mix,j=0)=>{const jx=(rnd()-.5)*j,jy=(rnd()-.5)*j,jz=(rnd()-.5)*j;const p=g.attributes.position,n=g.attributes.normal,col=new Float32Array(p.count*3),v=new T.Vector3();for(let i=0;i<p.count;i++){v.set(p.getX(i),p.getY(i),p.getZ(i)).sub(cen);const d=v.length();v.normalize();n.setXYZ(i,v.x+jx,v.y*.8+.35+jy,v.z+jz);const k=c*(.55+.45*Math.min(1,d/mix));col[i*3]=k;col[i*3+1]=k;col[i*3+2]=k*.95}g.setAttribute('color',new T.BufferAttribute(col,3));return g};
// сосна: ствол и облака хвои на концах веток, между ними просветы
export function pineGeo(h,n){const t=[],c=[];const bend=(rnd()-.5)*.7,bx=y=>Math.sin(y/h*2.4)*bend,seg=9,rad=.19*h/14;
 for(let i=0;i<seg;i++){const y0=h*i/seg*.95,y1=h*(i+1)/seg*.95,r0=rad*(1-.86*i/seg)*(i?1:1.3),r1=rad*(1-.86*(i+1)/seg);const g=new T.CylinderGeometry(r1,r0,y1-y0,9,1,true);const u=g.attributes.uv;for(let k=0;k<u.count;k++)u.setXY(k,u.getX(k)*2,(u.getY(k)+i)*(h/seg)/1.4);g.translate((bx(y0)+bx(y1))/2,(y0+y1)/2,0);t.push(g.toNonIndexed())}
 const cl=Math.round(n/5),per=5,cen=new T.Vector3();for(let i=0;i<cl;i++){const u=i/(cl-1),y=h*(.5+.5*Math.pow(u,.85)),a=i*2.39996+rnd()*.9,prof=Math.sin(Math.PI*Math.min(1,.2+(1-u)*.72)),R=(i===cl-1?.05:(.9+2.1*prof)*(.62+rnd()*.5))*h/15,px=bx(y)+Math.cos(a)*R,pz=Math.sin(a)*R,py=y+R*.16+(rnd()-.5)*.3,S=(1.15+1.05*prof*(.6+rnd()*.6))*h/15;
  // ветка к облаку
  const A=new T.Vector3(bx(y-.6),y-.45-R*.18,0),D=new T.Vector3(px,py-.12,pz).sub(A),L=D.length(),g=new T.CylinderGeometry(.018,.05*h/14*(1.2-u*.7),L,5,1,true);g.translate(0,L/2,0);g.applyQuaternion(new T.Quaternion().setFromUnitVectors(new T.Vector3(0,1,0),D.normalize()));g.translate(A.x,A.y,A.z);t.push(g.toNonIndexed());
  cen.set(px*.82,py-S*.45,pz*.82);for(let k=0;k<per;k++){const w=S*(1.25+rnd()*.5),q=card(w,w*(k<2?.95:.8));if(k<2)q.rotateX(-Math.PI/2+(rnd()-.5)*.55);else q.rotateX((rnd()-.5)*.5);q.rotateY(k*1.26+rnd());q.translate(px+(rnd()-.5)*S*.55,py+(rnd()-.35)*S*.34,pz+(rnd()-.5)*S*.55);c.push(shadeSet(q.toNonIndexed(),.66+.42*u,cen,S*.95,.5))}}
 return[mergeGeometries(t),mergeGeometries(c)]}
// берёза: пониклые пряди, рваный край
export function birchGeo(h,n){const t=[],c=[];const N=3;for(let s=0;s<N;s++){const a=s*2.1+rnd(),L=h*(s?.62:.9),g=new T.CylinderGeometry(.018,s?.045:.1,L,7,5,true),p=g.attributes.position;g.translate(0,L/2,0);for(let i=0;i<p.count;i++){const y=p.getY(i)/h;const k=s?y*y*1.9:Math.sin(y*3)*.12;p.setX(i,p.getX(i)+Math.cos(a)*k);p.setZ(i,p.getZ(i)+Math.sin(a)*k)}g.computeVertexNormals();if(s)g.translate(0,h*.24,0);t.push(g.toNonIndexed())}
 const cen=new T.Vector3(),cl=Math.round(n/3.4);for(let i=0;i<cl;i++){const u=(i+.5)/cl,a=i*2.39996+rnd()*.8,pr=Math.sin(Math.PI*(.14+.82*Math.pow(1-u,.85))),R=h*.25*pr*(.45+.65*rnd()),y=h*(.34+.62*u),S=h*(.085+.07*pr)*(.75+rnd()*.5),px=Math.cos(a)*R,pz=Math.sin(a)*R;
  // тонкая ветка и пониклая прядь на ней
  const A=new T.Vector3(0,y-R*.55,0),D=new T.Vector3(px,y,pz).sub(A),L=D.length(),g=new T.CylinderGeometry(.004,.011,L,4,1,true);g.translate(0,L/2,0);g.applyQuaternion(new T.Quaternion().setFromUnitVectors(new T.Vector3(0,1,0),D.normalize()));g.translate(A.x,A.y,A.z);t.push(g.toNonIndexed());
  cen.set(px*.6,y-S*.6,pz*.6);for(let k=0;k<6;k++){const w=S*(.85+rnd()*.5),q=card(w,w*(1.3+rnd()*.5));q.rotateX((rnd()-.5)*.8);q.rotateZ((rnd()-.5)*.5);q.rotateY(k*1.05+rnd());q.translate(px+(rnd()-.5)*S*1.25,y-S*(.1+rnd()*.95),pz+(rnd()-.5)*S*1.25);c.push(shadeSet(q.toNonIndexed(),.62+.4*u*(.6+.6*rnd()),cen,S*1.3,.6))}}
 return[mergeGeometries(t),mergeGeometries(c)]}
export function bushGeo(w,h,n){const c=[],cen=new T.Vector3(0,h*.35,0);for(let i=0;i<n*1.7;i++){const a=rnd()*6.28,u=rnd(),r=w*.44*Math.sqrt(rnd())*(.8+.25*Math.sin(a*3)),s=h*.44*(.7+rnd()*.7);const g=card(s,s);g.rotateX((rnd()-.5)*.9);g.rotateY(rnd()*6.28);g.translate(Math.cos(a)*r,h*(.25+.55*u*(1-r/w*.8)),Math.sin(a)*r);c.push(shadeSet(g.toNonIndexed(),.6+.5*u,cen,w*.5,.45))}return mergeGeometries(c)}
export function tuftGeo(w,h,n=2,tilt=0){const a=[];for(let i=0;i<n;i++){const g=new T.PlaneGeometry(w,h);g.translate(0,h/2,0);if(tilt)g.rotateX(tilt*(i%2?1:-1));g.rotateY(i*Math.PI/n);const nn=g.attributes.normal;for(let k=0;k<nn.count;k++)nn.setXYZ(k,0,1,0);a.push(g.toNonIndexed())}return mergeGeometries(a)}
export function inst(g,m,list,cast=true){const o=new T.InstancedMesh(g,m,list.length),d=new T.Object3D(),c=new T.Color();list.forEach((p,i)=>{d.position.set(p[0],p[3]||0,p[1]);d.rotation.set(0,p[4]??rnd()*6.28,0);const s=p[2]||1;d.scale.set(s,s*(p[5]||1),s);d.updateMatrix();o.setMatrixAt(i,d.matrix);if(p[6]){c.setRGB(...p[6]);o.setColorAt(i,c)}});o.castShadow=cast;o.receiveShadow=true;o.frustumCulled=false;return o}

// ——— небо
export const sky=new T.Mesh(new T.SphereGeometry(400,48,24),new T.ShaderMaterial({side:T.BackSide,depthWrite:false,fog:false,uniforms:{uS:{value:new T.Vector3(0,1,0)},uT:G.uT,uTop:{value:new T.Color()},uHor:{value:new T.Color()},uSun:{value:new T.Color()},uStar:{value:0},uR:G.uR},
 vertexShader:'varying vec3 v;void main(){v=normalize(position);gl_Position=projectionMatrix*modelViewMatrix*vec4(position,1.);}',
 fragmentShader:`varying vec3 v;uniform vec3 uS,uTop,uHor,uSun;uniform float uT,uStar,uR;${NOISE}
 float fbm(vec2 p){float a=.5,s=0.;for(int i=0;i<5;i++){s+=a*vn(p);p=p*2.03+7.1;a*=.5;}return s;}
 void main(){vec3 d=normalize(v);float h=max(d.y,0.);float k=pow(1.-h,3.2);vec3 c=mix(uTop,uHor,k);
 float sd=max(dot(d,normalize(uS)),0.);c+=uSun*(pow(sd,900.)*18.+pow(sd,60.)*.55+pow(sd,7.)*.22);
 if(d.y>.02){vec2 p=d.xz/(d.y+.12)*1.15+vec2(uT*.006,0.);float n=smoothstep(.47,.82,fbm(p));vec3 cl=mix(uHor*1.12,vec3(1.)*max(uHor.r,uTop.b)*1.15+uSun*.25,.55+.45*pow(sd,3.));c=mix(c,cl,n*.72*smoothstep(.02,.2,d.y));
 float st=step(.9972,h21(floor(d.xz/(d.y+.3)*170.)));c+=st*uStar*(.5+.5*sin(uT*2.+d.x*90.));}
 c=mix(c,vec3(.0045,.0047,.0052),smoothstep(60.,0.,uR));
 gl_FragColor=vec4(c,1.);
 #include <tonemapping_fragment>
 #include <colorspace_fragment>
 }`}));
