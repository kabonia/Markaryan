"""Значок из одобренных картинок: кадр крупнее (дом заметен и в 29 точках), фон — ровный градиент без зерна, 1024×1024 без прозрачности."""
import numpy as np, cv2
from PIL import Image
import sys
G=sys.argv[1].rstrip('/')+'/'                        # папка с icon-site-1.png и icon-site-dark.png (1000×1000)
def ss(a,b,x): t=np.clip((x-a)/(b-a),0,1); return t*t*(3-2*t)
def fit(im,mask,deg=5):
    h,w,_=im.shape; y,x=np.mgrid[0:h,0:w]/np.float64(h)*2-1; P=np.stack([x**i*y**j for i in range(deg+1) for j in range(deg+1-i)],-1); m=mask.copy(); m[1::2]=False; m[:,1::2]=False
    return np.stack([P@np.linalg.lstsq(P[m],im[...,c][m],rcond=None)[0] for c in range(3)],-1)
def clean(path,dark):
    im=np.asarray(Image.open(path).convert('RGB')).astype(np.float64); L=im.mean(-1)
    core=(L<95) if not dark else (L>70); core=cv2.morphologyEx(core.astype(np.uint8),cv2.MORPH_CLOSE,np.ones((25,25),np.uint8)); near=cv2.dilate(core,np.ones((31,31),np.uint8))>0
    m=~near; bg=fit(im,m)
    for _ in range(5):                                   # тень и пятна света — не фон
        d=np.abs(im-bg).max(-1); m=(~near)&(d<(9 if not dark else 5)); bg=fit(im,m)
    d=np.abs(cv2.GaussianBlur(im,(0,0),3)-cv2.GaussianBlur(bg,(0,0),3)).max(-1)
    k=np.maximum(cv2.GaussianBlur(near.astype(np.float64),(0,0),5),ss(5 if not dark else 3,14 if not dark else 8,d)); k=np.clip(cv2.GaussianBlur(k,(0,0),2)*1.05,0,1)[...,None]
    sm=cv2.bilateralFilter(im.astype(np.float32),7,10,3).astype(np.float64)                 # зерно материала — тише, деления остаются
    return bg*(1-k)+sm*k,core
def crop(im,c,s):
    x0,y0=c[0]-s/2,c[1]-s/2; M=np.float32([[1024/s,0,-x0*1024/s],[0,1024/s,-y0*1024/s]]); return cv2.warpAffine(im.astype(np.float32),M,(1024,1024),flags=cv2.INTER_LANCZOS4,borderMode=cv2.BORDER_REPLICATE)
def sharp(im,a=.35): return im+a*(im-cv2.GaussianBlur(im,(0,0),1.4))
S=820; day,_=clean(G+'icon-site-1.png',False); night,core=clean(G+'icon-site-dark.png',True)
C=(500,488)
d=np.clip(sharp(crop(day,C,S)),0,255); n=np.clip(sharp(crop(night,C,S)),0,255)
Image.fromarray((d+.5).astype(np.uint8)).save('AppIcon.png',optimize=True); Image.fromarray((n+.5).astype(np.uint8)).save('AppIcon-dark.png',optimize=True)
# одноцветный: серый, метр светлый на чёрном — систему красит сама
g=n@np.array([.30,.59,.11]); t=np.clip((g-34)/(190-34),0,1)**.9*246; Image.fromarray((t+.5).astype(np.uint8)).convert('RGB').save('AppIcon-tinted.png',optimize=True)
