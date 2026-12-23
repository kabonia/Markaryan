"""Картинки знакомства: основа для выносок (дальше onboarding.js) и перекраска ванной и схемы стены."""
from style import *; from PIL import Image
S=SRC_DIR+'onb/'; O=OUT_DIR+'onb/'
# макет квартиры на 1040×533, поля продолжены тем же бетоном
for s,n in (('SiteApartment.jpg','base'),('SiteApartment-dark.jpg','base-n')):
    a=cv2.imread(ROOT+'/Markaryan/Assets.xcassets/SiteApartment.imageset/'+s).astype(np.float32); k=.742; b=cv2.resize(a,None,fx=k,fy=k,interpolation=cv2.INTER_AREA); W,H=1040,533; L=86; top=25; h,w=b.shape[:2]
    c=cv2.copyMakeBorder(b,0,0,L,W-L-w,cv2.BORDER_REPLICATE)[top:top+H]; s2=cv2.GaussianBlur(cv2.GaussianBlur(c,(0,0),sigmaX=10,sigmaY=26),(0,0),6); x=np.arange(W,dtype=np.float32)
    m=np.clip(np.maximum((L+44-x)/50,(x-(L+w-44))/50),0,1)[None,:,None]; m=m*m*(3-2*m); g=np.random.default_rng(3).normal(0,1.0 if n=='base' else .5,(H,W,1)).astype(np.float32); g=cv2.GaussianBlur(g,(0,0),.6)[...,None]*1.6; c=c*(1-m)+(s2+g)*m; cv2.imwrite(O+n+'.png',np.clip(c,0,255).astype(np.uint8))
def load(n): return np.asarray(Image.open(S+n+'.jpg').convert('RGB'),np.float32)[None]/255
def save(v,n): Image.fromarray((np.clip(v[0],0,1)*255+.5).astype(np.uint8)).save(O+n+'.png')
c=Clip('',rgb=load('onb-room3d'),wb=None,csig=.8); s=Style(c,bg=.915,bgL=.935,keep=.03); C=np.hypot(c.a,c.b); red=tight(c.gf(ss(.10,.14,c.a),(0,1,1),2e-4)); gr=c.gf(ss(.018,.05,-c.a),(0,2,2),6e-4); s.yellow(gr,tgt=.80,k=1.1,p=.42); s.put(red,np.stack([c.L*.93,c.lab[...,1],c.lab[...,2]],-1)); save(s.done(),'onb-room3d')
c=Clip('',rgb=load('onb-wall'),wb=None,csig=.6); lab=c.lab.copy(); C=np.hypot(c.a,c.b); k=np.maximum(ss(.018,.045,C),ss(.006,.016,c.a))[...,None]; q=lab.copy(); q[...,1:]=0; q[...,0]=np.clip(c.L*1.004,0,1); save(srgb(np.clip(unoklab(q*(1-k)+lab*k),0,1)),'onb-wall')
