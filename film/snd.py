# своя музыка и звуки: чистый синтез, без чужих записей
import numpy as np, wave, sys
SR=48000
rng=np.random.default_rng(7)
def env(n,a,d): 
    t=np.arange(n)/SR; return np.minimum(t/a,1)*np.exp(-t/d)
def pluck(f,l=.6,b=1.):
    n=int(l*SR); t=np.arange(n)/SR
    x=sum(np.sin(2*np.pi*f*k*t)*np.exp(-t*(3+2.2*k)/b)/k**1.4 for k in range(1,7)); return x*np.minimum(t/.003,1)*np.minimum((l-t)/.05,1)
def pad(fs,l):
    n=int(l*SR); t=np.arange(n)/SR; x=np.zeros(n)
    for f in fs:
        for d in(-.4,.0,.5): x+=np.sin(2*np.pi*(f+d)*t)+.3*np.sin(4*np.pi*(f+d)*t)
    return x/len(fs)/3*np.minimum(t/.5,1)*np.minimum((l-t)/.6,1)
def lp(x,k): 
    c=np.cumsum(np.insert(x,0,0)); y=(c[k:]-c[:-k])/k; return np.pad(y,(0,len(x)-len(y)))
def kick(): 
    n=int(.28*SR);t=np.arange(n)/SR; return np.sin(2*np.pi*(48*t+ (110/30)*(1-np.exp(-30*t))))*np.exp(-t*13)
def hat(d=.03): 
    n=int(.09*SR); x=rng.normal(size=n); return (x-lp(x,6))*env(n,.001,d)
def snap(): 
    n=int(.16*SR); x=rng.normal(size=n); return (lp(x,3)-lp(x,18))*env(n,.001,.035)*2.2
def whoosh(l=.6):
    n=int(l*SR); x=rng.normal(size=n); t=np.linspace(0,1,n); a=lp(x,60);b=lp(x,8); return (a*3*(1-t)+(b-a)*1.6*t)*np.sin(np.pi*t)**2
def click(): 
    n=int(.05*SR); return (rng.normal(size=n)*env(n,.0005,.006)+np.sin(2*np.pi*1900*np.arange(n)/SR)*env(n,.0005,.008)*.6)
def shutter():
    x=np.zeros(int(.2*SR)); 
    for o,g in((0,1),(.07,.8)): c=click(); i=int(o*SR); x[i:i+len(c)]+=c*g
    return x
def thud():
    n=int(.35*SR);t=np.arange(n)/SR; return np.sin(2*np.pi*70*t)*np.exp(-t*16)+lp(rng.normal(size=n),40)*np.exp(-t*30)*2
def ding(f=1318):
    return pluck(f,1.4,3)*.8+pluck(f*1.5,1.4,3)*.4
def buzz():
    n=int(.35*SR);t=np.arange(n)/SR; return np.sign(np.sin(2*np.pi*146*t))*.35*np.minimum((.35-t)/.05,1)
def mid(m): return 440*2**((m-69)/12)
def add(b,x,t,g=1.):
    i=int(t*SR); 
    if i>=len(b): return
    x=x[:len(b)-i]; b[i:i+len(x)]+=x*g
def music(kind,L):
    b=np.zeros(int(L*SR)+SR)
    if kind=='play': bpm=112; ch=[[57,60,64,67],[53,57,60,64],[48,55,60,64],[55,59,62,67]]; pat=[0,2,1,3,2,1,3,2]
    if kind=='fun': bpm=104; ch=[[48,55,60,64],[48,55,60,64],[53,57,60,65],[55,59,62,65]]; pat=[0,None,2,None,1,3,None,2]
    if kind=='warm': bpm=84; ch=[[57,60,64,69],[53,57,60,65],[48,55,64,67],[55,59,62,67]]; pat=[0,1,2,3,2,1,2,1]
    B=60/bpm; bar=4*B; k=0; t=0
    while t<L:
        c=ch[k%4]
        if kind!='fun': add(b,pad([mid(x) for x in c],bar+.5),t,.20 if kind=='warm' else .10)
        for i,p in enumerate(pat):
            if p is None: continue
            add(b,pluck(mid(c[p]+12),.55 if kind!='warm' else 1.4,.6 if kind=='fun' else (1. if kind=='play' else 2.2)),t+i*B/2,.26)
        root=mid(c[0]-12)
        for q in ((0,1.5,2,3.5) if kind=='play' else (0,2) if kind=='fun' else (0,)): add(b,pluck(root,.7,1.6),t+q*B,.5)
        if kind!='warm':
            for q in range(4): add(b,kick(),t+q*B,.55 if kind=='play' or q%2==0 else 0)
            for q in (1,3): add(b,snap(),t+q*B,.4)
            for q in range(8): add(b,hat(),t+q*B/2+(B/4 if kind=='play' else 0),.10)
        t+=bar;k+=1
    b=b[:int(L*SR)]; b*=np.minimum(1,np.arange(len(b))/SR/.05)*np.minimum(1,(L-np.arange(len(b))/SR)/.7); return b/np.abs(b).max()
def save(p,x):
    x=np.clip(x,-1,1); w=wave.open(p,'wb'); w.setparams((1,2,SR,0,'NONE','')); w.writeframes((x*32767).astype('<i2').tobytes()); w.close()
