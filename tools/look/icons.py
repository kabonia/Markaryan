"""Стеклянные плитки и объёмные значки — в бетон, графит и жёлтый; размеры — под настоящий показ."""
import sys,glob,os; from style import *; from PIL import Image
from concurrent.futures import ProcessPoolExecutor
A=SRC_DIR; OUT=OUT_DIR
def load(p): return np.asarray(Image.open(p).convert('RGB'),np.float32)[None]/255
def glass(p):
    n=os.path.basename(p)[:-4]; c=Clip('',rgb=load(p),wb=None); s=Style(c,bg=.90,bgL=.90,keep=.05)
    g=c.gf(ss(.012,.060,-c.ra),(0,3,3),2e-3); dk=tight(c.gf(ss(.030,.070,c.rb)*ss(.010,.040,-c.ra)*(1-ss(.70,.82,c.L)),(0,3,3),1e-3))      # трава и дерево — серые
    s.yellow(np.clip(g*(1-dk)*1.15,0,1),tgt=.88,k=1.05,p=.84,hi=.985); s.concrete(dk,tgt=.62,k=.9,keep=0); wood=tight(c.gf(ss(.035,.07,c.ra),(0,2,2),1e-3)); s.concrete(wood,tgt=.72,k=.8,keep=.1)
    v=s.done()[0]; Image.fromarray((np.clip(v,0,1)*255+.5).astype(np.uint8)).resize((200,200),Image.LANCZOS).save(OUT+'glass/'+n+'.jpg',quality=84,optimize=True); return n
def obj(p):
    n=os.path.basename(p)[:-4]; a=Image.open(p).convert('RGBA'); al=np.asarray(a,np.float32)[...,3]/255; rgb=np.asarray(a,np.float32)[...,:3]/255
    w=cv2.GaussianBlur(al,(0,0),3)[...,None]; fill=cv2.GaussianBlur(rgb*al[...,None],(0,0),3)/np.maximum(w,1e-3); rgb=np.where(al[...,None]>.02,rgb,np.clip(fill,0,1))      # края без тёмной каймы
    c=Clip('',rgb=rgb[None].astype(np.float32),wb=None,csig=.7); s=Style(c,bg=.93,bgL=.93,keep=.05); C=np.hypot(c.a,c.b); H=np.degrees(np.arctan2(c.b,c.a))%360
    slate=ss(236,250,H)*(1-ss(284,296,H))*(1-ss(.055,.075,C)); col=c.gf(ss(.035,.075,C),(0,2,2),8e-4); sl=c.gf(ss(.012,.030,C)*slate*(1-ss(.72,.84,c.L)),(0,2,2),8e-4)
    grass=c.gf(ss(.10,.13,c.b)*ss(.08,.11,-c.a)*ss(.60,.66,c.L),(0,2,2),8e-4) if n=='i3d_facade_site' else 0
    y=np.clip(col*(1-sl),0,1); s.yellow(y,tgt=.80,k=.95,p=wmed(c.L,y**2) if y.sum()>50 else .5,hi=.985); s.graphite(sl,tgt=.34,k=.95,p=wmed(c.L,sl) if sl.sum()>50 else .5)
    if n=='i3d_facade_site': s.concrete(grass,tgt=.70,k=.8,keep=0)
    v=(np.clip(s.done()[0],0,1)*255+.5).astype(np.uint8); im=Image.fromarray(np.dstack([v,(al*255+.5).astype(np.uint8)]),'RGBA'); S=384 if n=='i3d_cart' else 240
    r=im.convert('RGBa').resize((S,S),Image.LANCZOS).convert('RGBA') if S!=384 else im; q=r.quantize(256,method=Image.Quantize.FASTOCTREE,dither=Image.Dither.FLOYDSTEINBERG); q.save(OUT+'i3d/'+n+'.png',optimize=True); return n
if __name__=='__main__':
    for d in('glass','i3d'): os.makedirs(OUT+d,exist_ok=True)
    with ProcessPoolExecutor(2) as ex: list(ex.map(glass,sorted(glob.glob(A+'glass/*.jpg')))); list(ex.map(obj,sorted(glob.glob(A+'i3d/*.png'))))
