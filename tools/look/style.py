from clip import *
def wmed(x,w,q=.5):
    x=x.ravel(); w=w.ravel(); i=np.argsort(x); cw=np.cumsum(w[i]); return float(x[i][np.searchsorted(cw,q*cw[-1])]) if cw[-1]>1 else .5
def stretch(L,p,tgt,k,lo=.02,hi=.99):
    """Яркость предмета: середина p ложится на tgt, размах теней — в k раз; края мягко упираются в lo и hi."""
    x=tgt+(L-p)*k; up=hi-tgt; dn=tgt-lo
    return np.where(x>tgt,tgt+up*np.tanh((x-tgt)/up),tgt-dn*np.tanh((tgt-x)/dn)).astype(np.float32)
class Style:
    def __init__(s,c,bg=.80,bgL=None,keep=.10,black=.20,white=.97):
        s.c=c; s.layers=[]
        a0=(np.abs(c.ra)<.03)&(c.L>.30)&(c.L<.96)
        s.bgL=bgL if bgL else float(np.median(c.L[a0])) if a0.any() else .7
        x=s.bgL; y=bg; pts=[(0,0),(min(black,x*.4),min(black,x*.4)*(.92 if y>=x else .85)),(x,y)]
        if x<white-.06: pts.append((white,max(y+.05,.965)))
        pts.append((1.02,1.0)); s.pts=pts
        s.Lc=curve(c.L,pts); s.base=paint_concrete(s.Lc,c.lab,keep)
        s.out=s.base.copy()
    def put(s,m,lab): s.out=s.out*(1-m[...,None])+lab*m[...,None]; return s
    def yellow(s,m,tgt=.82,k=.9,p=None,sat=1.0,hi=.99,lo=.02):
        p=p if p is not None else wmed(s.c.L[::4],m[::4]); q=paint_yellow(stretch(s.c.L,p,tgt,k,lo,hi)); q[...,1:]*=sat; return s.put(m,q)
    def graphite(s,m,tgt=.33,k=.75,p=None,hi=.97,lo=.03):
        p=p if p is not None else wmed(s.c.L[::4],m[::4]); return s.put(m,paint_graphite(stretch(s.c.L,p,tgt,k,lo,hi)))
    def concrete(s,m,tgt=.82,k=.8,p=None,keep=.08,hi=.985,lo=.03):
        p=p if p is not None else wmed(s.c.L[::4],m[::4]); return s.put(m,paint_concrete(stretch(s.c.L,p,tgt,k,lo,hi),s.c.lab,keep))
    def natural(s,m,sat=1.0,wb=.50,L=None,floor=None):
        """Живой цвет (руки): баланс белого частичный, яркость — как у фона."""
        lab=oklab(s.c.lin*s.c.gain**wb); l=s.Lc if L is None else L; r=(l/np.maximum(lab[...,0],.05))[...,None]
        q=lab*np.clip(r,.6,1.6); q[...,0]=l; q[...,1:]*=sat
        if floor: q[...,1]=np.maximum(q[...,1],floor[0]*l); q[...,2]=np.maximum(q[...,2],floor[1]*l)      # кончик пальца на цветном экране: сжатие съело румянец
        return s.put(m,q)
    def light(s,m,sat=1.0):
        """Свет ламп и окон: тёплый, в тон жёлтому."""
        L=np.clip(s.c.L*1.03,0,1); return s.put(m,np.stack([L,(.030-.055*(L-.6))*sat*.6,(.135-.16*np.maximum(L-.82,0))*sat],-1))
    def done(s): return srgb(np.clip(unoklab(s.out),0,1.0))
# ---------- маски ----------
def tight(m,a=.22,b=.78): return ss(a,b,m)
def green(c,t=(.008,.026),r=(1,2,2),eps=6e-4,edge=True):
    m=c.gf(ss(t[0],t[1],-c.ra),r,eps); return tight(m) if edge else m
def skin(c,t=(.012,.032),r=(1,2,2),eps=6e-4,rb=(-.10,-.06)):
    """Кожа: краснее фона; область задаёт правило ролика, поэтому порог низкий."""
    return tight(c.gf(ss(t[0],t[1],c.ra)*ss(.06,.16,c.L)*ss(rb[0],rb[1],c.rb),r,eps))
def warm(c,t=(.05,.10),r=(1,2,2),eps=6e-4): return c.gf(ss(t[0],t[1],c.rb),r,eps)
def lamp(c,t=(.05,.11),l=(.62,.80),r=(1,2,2),eps=6e-4): return c.gf(ss(t[0],t[1],c.rb)*ss(l[0],l[1],c.L),r,eps)
def mint(c,t=(.05,.09),l=(.55,.68),r=(1,2,2),eps=6e-4): return tight(c.gf(ss(t[0],t[1],-c.ra)*ss(l[0],l[1],c.L),r,eps))
def ridge(c,sig=3.0,t=(.02,.07)):
    """Светлые тонкие линии и свечение: насколько точка ярче соседей."""
    m=gaussian_filter(c.L,(0,sig*c.k,sig*c.k)); return ss(t[0],t[1],c.L-m).astype(np.float32)
def wide(c,m,sig=5): 
    x=gaussian_filter(m,(1,sig*c.k,sig*c.k)); return np.clip(x*2.2,0,1)
def dark(c,t,r=(1,2,2),eps=6e-4): return c.gf(1-ss(t[0],t[1],c.L),r,eps)
def bright(c,t,r=(1,2,2),eps=6e-4): return c.gf(ss(t[0],t[1],c.L),r,eps)
def when(c,*k):
    """Вес по времени: ключи (доля ролика, значение)."""
    u=np.linspace(c.u0,c.u1,c.T); return np.interp(u,[a for a,_ in k],[b for _,b in k]).astype(np.float32)[:,None,None]
def grow(c,m,px=1.0):
    q=max(1,round(px*c.k*2)); K=cv2.getStructuringElement(cv2.MORPH_ELLIPSE,(2*q+1,2*q+1)) if q>1 else np.ones((3,3),np.uint8)
    return np.stack([cv2.GaussianBlur(cv2.dilate(f,K),(0,0),.6*c.k**.5) for f in m])
def valley(c,sig=3.0,t=(.02,.05)):
    """Тёмные тонкие линии (арматура, швы)."""
    m=gaussian_filter(c.L,(0,sig*c.k,sig*c.k)); return ss(t[0],t[1],m-c.L).astype(np.float32)
def amber(c,m,s,gain=2.2,tgt=None,k=.9,p=.5,cmax=.17,lo=0):
    """Плавно: чем теплее вещь, тем желтее — без порога, поэтому не мигает на смазанных кадрах."""
    L=s.Lc if tgt is None else stretch(c.L,p,tgt,k); ch=np.clip((c.rb-lo)*c.L*gain,0,cmax); return s.put(m,np.stack([L,ch*.02,ch],-1))
