"""Перекраска роликов и картинок в цвета «Площадки»: бетон, графит, сигнальный жёлтый.
Движение, размер и длина кадра не меняются: меняется только цвет.
Порядок: 1) баланс белого по фону; 2) маски «зелёное», «кожа», «свет», «тёплое» по осям OKLab;
3) сглаживание масок в пространстве и времени вдоль краёв предметов (без квадратиков сжатия и пятен);
4) краска каждой маски по яркости: бетон, графит, жёлтый, живая кожа."""
import os, subprocess, numpy as np, cv2
from scipy.ndimage import uniform_filter, gaussian_filter, gaussian_filter1d

ROOT=os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
SRC_DIR=ROOT+'/build/look/src/'                    # исходники: tools/look/sources.sh достаёт их из истории git
OUT_DIR=ROOT+'/build/look/out/'
for _d in ('v','p','glass','i3d','onb','promo'): os.makedirs(OUT_DIR+_d,exist_ok=True)

# ---------- чтение и запись ----------
def probe(path):
    o=subprocess.run(['ffprobe','-v','error','-select_streams','v:0','-show_entries','stream=width,height,r_frame_rate,nb_frames','-of','csv=p=0',path],capture_output=True,text=True).stdout.strip().split(',')
    n,d=o[2].split('/'); return int(o[0]),int(o[1]),float(n)/float(d),int(o[3])
def read(path,ss=None,frames=None,size=None):
    w,h,fps,n=probe(path)
    if size: w,h=size
    a=['ffmpeg','-v','error','-threads','1']+(['-ss',str(ss)] if ss is not None else [])+['-i',path]+(['-frames:v',str(frames)] if frames else [])
    vf=f'scale={w}:{h}:flags=lanczos+accurate_rnd+full_chroma_int+full_chroma_inp,format=gbrpf32le'
    raw=subprocess.run(a+['-vf',vf,'-f','rawvideo','-pix_fmt','gbrpf32le','-'],capture_output=True).stdout
    v=np.frombuffer(raw,np.float32).reshape(-1,3,h,w)
    return np.clip(np.stack([v[:,2],v[:,0],v[:,1]],-1),0,1),fps
def write(path,v,fps,crf=24,preset='veryslow',threads=1,maxsize=None,tune=None,extra='',profile='high'):
    """H.264 с метками цвета: матрица и основные цвета BT.709, передача sRGB — ролик совпадает по тону с обложкой JPEG."""
    T,h,w,_=v.shape
    a=['ffmpeg','-v','error','-y','-f','rawvideo','-pix_fmt','rgb24','-s',f'{w}x{h}','-r',f'{fps:g}','-i','-','-an',
       '-vf','scale=out_color_matrix=bt709:out_range=tv:flags=lanczos+accurate_rnd+full_chroma_int,format=yuv420p',
       '-c:v','libx264','-profile:v',profile,'-preset',preset,'-crf',str(crf),'-threads',str(threads)]+(['-tune',tune] if tune else [])+[
       '-x264-params','aq-mode=3:aq-strength=0.9:keyint=250:bframes=8:ref=6'+(':'+extra if extra else ''),
       '-colorspace','bt709','-color_primaries','bt709','-color_trc','iec61966-2-1','-color_range','tv','-movflags','+faststart',path]
    p=subprocess.run(a,input=(np.clip(v,0,1)*255+.5).astype(np.uint8).tobytes(),capture_output=True)
    if p.returncode: raise RuntimeError(p.stderr.decode()[-800:])

# ---------- цвет ----------
def ss(a,b,x):
    t=np.clip((x-a)/(b-a),0,1); return t*t*(3-2*t)
def lin(x): return np.where(x<=.04045,x/12.92,((np.maximum(x,0)+.055)/1.055)**2.4).astype(np.float32)
def srgb(x):
    x=np.clip(x,0,None); return np.where(x<=.0031308,x*12.92,1.055*np.power(x,1/2.4,where=x>0,out=np.zeros_like(x))-.055).astype(np.float32)
M1=np.array([[.4122214708,.5363325363,.0514459929],[.2119034982,.6806995451,.1073969566],[.0883024619,.2817188376,.6299787005]],np.float32)
M2=np.array([[.2104542553,.7936177850,-.0040720468],[1.9779984951,-2.4285922050,.4505937099],[.0259040371,.7827717662,-.8086757660]],np.float32)
I1=np.linalg.inv(M1).astype(np.float32); I2=np.linalg.inv(M2).astype(np.float32)
def oklab(rgb_lin): return np.cbrt(np.maximum(rgb_lin@M1.T,0))@M2.T
def unoklab(lab): return (lab@I2.T)**3@I1.T
def hexlab(h):
    h=h.lstrip('#'); return oklab(lin(np.array([int(h[i:i+2],16)/255 for i in(0,2,4)],np.float32)))

# ---------- сглаживание ----------
def gf(I,p,r=(1,4,4),eps=2e-3):
    """Направляемый фильтр в пространстве и времени: край маски ложится на край предмета, пятна внутри уходят."""
    s=tuple(2*k+1 for k in r) if I.ndim==3 else tuple(2*k+1 for k in r[-2:])
    U=lambda x: uniform_filter(x,s,mode='nearest')
    mI,mp=U(I),U(p); a=(U(I*p)-mI*mp)/(U(I*I)-mI*mI+eps); b=mp-a*mI
    return U(a)*I+U(b)
def soft(x,sig=1.2,t=.6):
    return gaussian_filter(x,(t,sig,sig) if x.ndim==3 else sig,mode='nearest').astype(np.float32)

# ---------- области с движением ----------
def _rs(q,n=48):
    """Разное число вершин у ключей: обводим по длине, первая вершина — общая."""
    q=np.asarray(q,np.float32); d=np.r_[0,np.cumsum(np.hypot(*(np.roll(q,-1,0)-q).T))]; e=np.vstack([q,q[:1]]); u=np.linspace(0,d[-1],n,endpoint=False)
    return np.stack([np.interp(u,d,e[:,0]),np.interp(u,d,e[:,1])],-1)
def poly(T,h,w,keys,feather=2.0,scale=1.0,u0=0.0,u1=1.0):
    """keys: {время 0…1: [(x,y),…]} — многоугольник, вершины движутся между ключами; наружу — 0."""
    ts=sorted(keys); K=[keys[t] for t in ts]
    if len({len(k) for k in K})>1: K=[_rs(k) for k in K]
    P=np.array(K,np.float32)*scale; out=np.zeros((T,h,w),np.float32); last=None
    for i in range(T):
        u=u0+(u1-u0)*i/max(1,T-1); k=np.searchsorted(ts,u)
        if k==0: q=P[0]
        elif k>=len(ts): q=P[-1]
        else:
            f=(u-ts[k-1])/(ts[k]-ts[k-1]); q=P[k-1]*(1-f)+P[k]*f
        if last is not None and np.array_equal(q,last): out[i]=out[i-1]; continue
        m=np.zeros((h*2,w*2),np.uint8); cv2.fillPoly(m,[np.round(q*2).astype(np.int32)],255)
        m=cv2.resize(m,(w,h),interpolation=cv2.INTER_AREA).astype(np.float32)/255
        out[i]=cv2.GaussianBlur(m,(0,0),feather) if feather else m; last=q
    return out

# ---------- краски ----------
def ramp(x,stops):
    xs=[s[0] for s in stops]; ys=np.array([s[1] for s in stops],np.float32); return np.stack([np.interp(x,xs,ys[:,i]) for i in range(ys.shape[1])],-1).astype(np.float32)
def _r(*st): return [(hexlab(h)[0],hexlab(h)) for h in st]
YEL=_r('#000000','#241800','#4A3200','#7A5500','#AD7C00','#D99F00','#FFC400','#FFD754','#FFE9A0','#FFFFFF')
def paint_yellow(L): return ramp(L,YEL)
def paint_graphite(L): return np.stack([L,np.full_like(L,-.0008),-.0045*ss(.1,.3,L)*(1-ss(.75,.95,L))],-1)
def paint_concrete(L,lab,keep=.10): return np.stack([L,lab[...,1]*keep+.0006,lab[...,2]*keep+.0030],-1)
def curve(L,pts):
    from numpy import interp
    xs,ys=zip(*pts); xs=np.array(xs); ys=np.array(ys)                      # плавная монотонная кривая (Fritsch–Carlson)
    d=np.diff(ys)/np.diff(xs); m=np.concatenate([[d[0]],(d[1:]+d[:-1])/2,[d[-1]]])
    for i in range(len(d)):
        if d[i]==0: m[i]=m[i+1]=0
        else:
            a,b=m[i]/d[i],m[i+1]/d[i]; s=a*a+b*b
            if s>9: t=3/np.sqrt(s); m[i]=t*a*d[i]; m[i+1]=t*b*d[i]
    k=np.clip(np.searchsorted(xs,L,side='right')-1,0,len(d)-1); h=xs[k+1]-xs[k]; t=np.clip((L-xs[k])/h,0,1); t2=t*t; t3=t2*t
    return ((2*t3-3*t2+1)*ys[k]+(t3-2*t2+t)*h*m[k]+(-2*t3+3*t2)*ys[k+1]+(t3-t2)*h*m[k+1]).astype(np.float32)
