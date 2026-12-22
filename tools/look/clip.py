from engine import *
O=SRC_DIR+'v/'
class Clip:
    """Ролик или картинка: каналы после баланса белого и готовые маски."""
    def __init__(s,path,wb='auto',wbk=1.0,size=None,ss=None,frames=None,rgb=None,fps=24,csig=1.2,ct=.6):
        s.path=path
        if rgb is None: s.rgb,s.fps=read(path,ss,frames,size)
        else: s.rgb,s.fps=rgb,fps
        s.T,s.h,s.w,_=s.rgb.shape; s.k=s.h/192
        R=lin(s.rgb); lab0=oklab(R); s.lab0=lab0
        if isinstance(wb,str) and wb=='auto':
            L,a,b=lab0[...,0],lab0[...,1],lab0[...,2]; sel=(a>.0)&(b>.004)&(L>.38)&(L<.93)&(np.hypot(a,b)<.13)
            if sel.mean()<.05: sel=(L>.38)&(L<.93)
            m=np.median(R[sel],axis=0)
        elif wb is None: m=np.ones(3,np.float32)
        elif np.ndim(wb)==1 and len(wb)==3: m=np.array(wb,np.float32)
        else:                                            # (t0,t1,x0,y0,x1,y1) — участок фона
            t0,t1,x0,y0,x1,y1=wb; k=s.k; q=R[int(t0*(s.T-1)):int(t1*(s.T-1))+1,int(y0*k):int(y1*k),int(x0*k):int(x1*k)].reshape(-1,3); m=np.median(q,axis=0)
        Y=m@np.array([.2126,.7152,.0722],np.float32); s.gain=(Y/np.maximum(m,1e-4))
        s.lin=R; s.lab=oklab(R*s.gain**wbk); s.L=s.lab[...,0]
        LL=np.maximum(s.L,.06)
        s.a=soft(s.lab[...,1],csig*s.k**.5,ct); s.b=soft(s.lab[...,2],csig*s.k**.5,ct)
        s.ra=s.a/np.maximum(soft(LL,csig*s.k**.5,ct),.10); s.rb=s.b/np.maximum(soft(LL,csig*s.k**.5,ct),.10)
        s.C=np.hypot(s.ra,s.rb); s.H=np.degrees(np.arctan2(s.rb,s.ra))%360
    def gf(s,m,r=(1,4,4),eps=2e-3): 
        r=(r[0],max(1,round(r[1]*s.k**.5)),max(1,round(r[2]*s.k**.5))); return np.clip(gf(s.L,m,r,eps),0,1)
    u0,u1=0.0,1.0                                      # какая часть ролика в памяти (длинные ролики идут кусками)
    def P(s,keys,feather=2.0): return poly(s.T,s.h,s.w,keys,feather*s.k**.5,s.k,s.u0,s.u1)
def track(c,pts,t0=1.0,win=21,smooth=2.0,extra=(),t1=0.0,t2=1.0):
    """Точки кадра t0 ведём по всему ролику (Лукас — Канаде): {доля: [(x,y)…]} для Clip.P. extra — опорные узлы:
    движение считаем по ним, а сами точки переносим общим сдвигом и масштабом. t1…t2 — где вести (дальше стоят)."""
    g=(np.clip(c.rgb.mean(-1),0,1)*255).astype(np.uint8); n=c.T; i0=round(t0*(n-1)); lo,hi=round(t1*(n-1)),round(t2*(n-1)); m=len(pts); ref=np.array(list(pts)+list(extra),np.float32)*c.k
    P=np.repeat(ref[None],n,0); src=slice(m,None) if len(extra) else slice(None)
    for st,rng in ((-1,range(i0,lo,-1)),(1,range(i0,hi))):
        for i in rng:
            q,ok,_=cv2.calcOpticalFlowPyrLK(g[i],g[i+st],P[i][src][:,None],None,winSize=(win,win),maxLevel=3); a,b=P[i][src],q[:,0]
            A=cv2.estimateAffinePartial2D(a,b,method=cv2.LMEDS)[0] if len(a)>=3 else np.float32([[1,0,*(b-a).mean(0)[:1]],[0,1,*(b-a).mean(0)[1:]]])
            P[i+st]=P[i]@np.float32(A)[:,:2].T+np.float32(A)[:,2]
    P[:lo]=P[lo]; P[hi+1:]=P[hi]; P=gaussian_filter1d(P,smooth,axis=0,mode='nearest')[:,:m]; idx=sorted({*range(0,n,3),n-1}); return {i/(n-1):[tuple(p/c.k) for p in P[i]] for i in idx}
