"""Промо‑картинки каруселей и ролики к ним: стол с чертежами, куча мусора, снимки экранов на бетоне."""
import sys,os; from rules import *; from PIL import Image
J=SRC_DIR+'j/'; SV=SRC_DIR+'v/'; OUT=OUT_DIR+'promo/'
def img(n,**k): return Clip('',rgb=np.asarray(Image.open(J+n+'.jpg').convert('RGB'),np.float32)[None]/255,**k)
def save(v,n,q=80): Image.fromarray((np.clip(v[0],0,1)*255+.5).astype(np.uint8)).save(OUT+n+'.jpg',quality=q,optimize=True,progressive=True); print(n,os.path.getsize(OUT+n+'.jpg'),os.path.getsize(J+n+'.jpg'))
def disk(k,r): n=max(1,int(round(r*k))); return cv2.getStructuringElement(cv2.MORPH_ELLIPSE,(2*n+1,2*n+1))
def morph(m,op,k,r): return np.stack([cv2.morphologyEx(f,op,disk(k,r)) for f in m])
# --- стол
def docs(c):
    s=Style(c,bg=.88,bgL=.86,keep=.12); s.graphite(green(c,(.008,.03))*c.P({0:BOX(-9,-9,64,56)},3)*dark(c,(.72,.84)),tgt=.40,k=.9,p=.5)
    pen=c.P({0:[(236,69.4),(243,69.2),(290,79.4),(290,86),(243,74.8)]},.6); s.yellow(pen*dark(c,(.84,.92)),tgt=.80,k=1.0,p=.66); ph=c.P({0:[(127,118),(147,106),(158,107),(209,140),(209,147),(186,164),(176,162),(127,130)]},1)
    s.concrete(ph*ss(.05,.09,c.C),tgt=.55,k=.6,p=.6,keep=0); s.graphite(ph*tight(c.gf(ss(.05,.10,-c.rb),(0,1,1),3e-4)),tgt=.28,k=.5,p=.5); s.yellow(ph*tight(c.gf(ss(.030,.065,-c.ra)*ss(-.05,-.02,c.rb),(0,1,1),3e-4)),tgt=.84,k=.4,p=.5); return s.done()
# --- куча: двор остаётся фотографией, разметка — жёлтая, подписи — графитом
PK={0:[(38,150),(58,138),(90,118),(118,97),(148,83),(166,79),(184,83),(208,99),(238,117),(264,135),(282,148),(272,158),(222,166),(168,168),(108,166),(56,158)]}
def pile(c,keys=None):
    """Двор остаётся фотографией; линии сетки на куче — жёлтые, подписи — графитом."""
    s=Style(c,bg=.8,bgL=.8); s.Lc=c.L; lab=c.lab0; s.out=lab.copy(); a,b=lab[...,1],lab[...,2]; C=np.hypot(a,b); H=np.degrees(np.arctan2(b,a))%360; hue=ss(136,150,H)*(1-ss(206,222,H))
    m=hue*ss(.022,.055,C); P=c.P(keys or PK,2); top=c.P({0:[(200,20),(366,20),(366,47),(200,47)]},1); tags=np.maximum(c.P({0:BOX(28,108,56,126)},1),c.P({0:BOX(142,162,176,180)},1))
    R=c.P({0:BOX(196,112,252,162)},4)*hue*ss(.006,.024,C); s.put(np.clip(R*P,0,1)*.85,np.stack([c.L,.0*c.L,np.clip(C*1.1,0,.10)],-1)); q=np.clip(m*P*1.15,0,1); s.put(q,paint_yellow(np.clip(.60+(c.L-.45)*.85,.45,.97))); s.put(np.clip(np.maximum(top,tags)*m*1.2,0,1),paint_graphite(np.clip(.26+(c.L-.52)*1.35,.2,.99)))
    return s.done()
def run(src,out,fn,wb,crf,step=25,keys=None):
    """Длинный широкий ролик — кусками, цветовые метки те же."""
    w,h,fps,n=probe(src); ff=subprocess.Popen(['ffmpeg','-v','error','-y','-f','rawvideo','-pix_fmt','rgb24','-s',f'{w}x{h}','-r',f'{fps:g}','-i','-','-an','-vf','scale=out_color_matrix=bt709:out_range=tv:flags=lanczos+accurate_rnd+full_chroma_int,format=yuv420p','-c:v','libx264','-profile:v','high','-preset','slow','-crf',str(crf),'-threads','2','-x264-params','aq-mode=3:aq-strength=0.8:bframes=5:ref=5','-colorspace','bt709','-color_primaries','bt709','-color_trc','iec61966-2-1','-color_range','tv','-movflags','+faststart',out],stdin=subprocess.PIPE)
    if wb is not None: v,_=read(src,ss=.0,frames=2); k=h/192; wb=np.median(lin(v)[:,int(wb[1]*k):int(wb[3]*k),int(wb[0]*k):int(wb[2]*k)].reshape(-1,3),axis=0)
    a=0; N=0
    while a<n:
        b=min(n-1,a+step-1); A,B=max(0,a-2),min(n-1,b+2); v,_=read(src,ss=max(0,(A-.5)/fps) if A else None,frames=B-A+1); v=v[:B-A+1]; c=Clip('',wb=wb,rgb=v,fps=fps,csig=.8); c.u0=A/(n-1); c.u1=B/(n-1)
        o=(fn(c,keys) if keys else fn(c))[a-A:b-A+1]; ff.stdin.write((np.clip(o,0,1)*255+.5).astype(np.uint8).tobytes()); N+=len(o); a=b+1
    ff.stdin.close(); ff.wait(); assert N==n,(N,n); print(out,os.path.getsize(out),os.path.getsize(src),n)
def ui_base(c,front,back,photo=()):
    s=Style(c,bg=.9,bgL=.9); s.Lc=c.L; F=c.P({0:front},.35); B=c.P({0:back},.5); ph=np.maximum(F,B); L=.905+(c.L-.905)*.55; far=1-np.clip(gaussian_filter(ph,(0,9*c.k,9*c.k))*3,0,1); L=L*far+c.L*(1-far)
    s.out=paint_concrete(L,c.lab,0)*(1-ph[...,None])+c.lab0*ph[...,None]; sc=ph.copy(); pic=np.zeros_like(c.L)
    for q in photo: pic=np.maximum(pic,c.P({0:q},.4))
    return s,ph,F,B,pic
def ui(c,s,ph,pic,cta=True,g=(.045,.085)):
    """Внутри экранов: ровный светлый фон, зелёные кнопки — жёлтые с чёрной надписью, прочая краска — графит."""
    a,b=c.lab0[...,1],c.lab0[...,2]; C=np.hypot(a,b); w=ph*(1-pic); s.put(w*(1-ss(.045,.075,C)),np.stack([c.L,0*c.L,0*c.L+.001*c.L],-1))
    G=w*ss(g[0],g[1],-a)*ss(-.06,-.02,b+.0)*(1-ss(.86,.93,c.L)); G=tight(c.gf(G,(0,1,1),1.5e-4)); M=morph(G,cv2.MORPH_CLOSE,c.k,1.5); fill=morph(M,cv2.MORPH_OPEN,c.k,1.05); fill=np.stack([cv2.GaussianBlur(f,(0,0),.7) for f in fill])
    s.graphite(np.clip(G*(1-fill),0,1),tgt=.30,k=.6,p=.52)
    if cta:
        t=ss(.70,.88,c.L); y=paint_yellow(np.clip(.86+(c.L-.56)*.30,.74,.90)); s.put(fill,y*(1-t[...,None])+paint_graphite(np.full_like(c.L,.21))*t[...,None])
    else: s.put(fill,paint_yellow(np.clip(.86+(c.L-.56)*.30,.74,.90)))
    o=w*(1-fill)*(1-G); s.graphite(o*tight(c.gf(ss(.075,.12,C),(0,1,1),2e-4)),tgt=.36,k=.75,p=.60); return s,fill
def estimate(c):
    P=[(162.6,48.5),(214.8,54.6),(212,85.4),(162,79.6)]; s,ph,F,B,pic=ui_base(c,[(87.6,22),(91,17.6),(152,15),(157.6,20),(164.8,158),(160,163.4),(101,166.6),(95,161)],[(161,34),(166,27.4),(214,33.6),(221,41),(208.6,152),(202,157.4),(168,154.4),(164,150)],[P]); s,_=ui(c,s,ph,pic,cta=False)
    ring=c.P({0:CIR(110.4,70.8,13)},.4)*(1-c.P({0:CIR(110.4,70.8,7)},.4)); C=np.hypot(c.lab0[...,1],c.lab0[...,2]); s.put(ring*ss(.10,.14,c.lab0[...,1]+c.lab0[...,2]*.3)*ss(.02,.05,c.lab0[...,2]),paint_concrete(np.full_like(c.L,.66),c.lab,0));
    for (x,y),col in (((125.7,60.2),paint_yellow(np.full_like(c.L,.85))),((126.2,68.0),paint_graphite(np.full_like(c.L,.34))),((126.8,75.8),paint_concrete(np.full_like(c.L,.66),c.lab,0))): s.put(c.P({0:CIR(x,y,1.7)},.3)*ss(.05,.10,C),col)
    return s.done()
def studio(c):
    P=[(161,50.6),(205.8,47.6),(208.6,76),(163,81.6)]; M3=[(97,76),(113,62),(120,62),(122,70),(134,71),(160,79),(159.6,90),(152,109),(110,92),(98,84)]; s,ph,F,B,pic=ui_base(c,[(96,21),(101,16.4),(161,18.6),(166,24),(159.4,162),(154,167.4),(92,163.6),(86.6,158)],[(162,34),(168,30),(203,28),(209,33),(221.8,146),(217,152),(170,157),(165,152)],[P,M3])
    s,_=ui(c,s,ph,pic); s.put(c.P({0:BOX(116,151.4,128,155.4)},.4)*(1-ss(.90,.955,c.L)),paint_graphite(np.clip(c.L-.2,.2,.9))); orb=c.P({0:CIR(149.8,34.6,4.6)},.5); s.put(orb,paint_yellow(np.clip(.62+(c.L-.62)*1.3,.45,.97))); sl=c.P({0:BOX(138,54.6,158,58)},.4)*ss(.04,.08,np.hypot(c.a,c.b)); s.put(sl,paint_yellow(np.full_like(c.L,.84))); return s.done()
def walk(c):
    front=[(96,21),(101,16.4),(161,18.6),(166,24),(157.6,162),(152,167.4),(92,163.6),(86.6,158)]; back=[(165,34),(170,30),(203,28),(208.6,33),(221.8,146),(217,152),(170,157),(165,152)]; s,ph,F,B,pic=ui_base(c,front,back); a,b=c.lab0[...,1],c.lab0[...,2]
    keep=np.maximum(F,B*(1-c.P({0:[(163,28),(209,28),(212,70),(166,77)]},1))); G=tight(c.gf((B+c.P({0:[(94,143),(128,146),(129,156),(94,153)]},.6))*ss(.045,.085,-a)*(1-ss(.86,.93,c.L)),(0,1,1),1.5e-4)); M=morph(np.clip(G,0,1),cv2.MORPH_CLOSE,c.k,1.5); fill=np.stack([cv2.GaussianBlur(f,(0,0),.7) for f in morph(M,cv2.MORPH_OPEN,c.k,1.05)])
    s.put(B*(1-c.P({0:[(163,28),(209,28),(212,70),(166,77)]},1))*0,s.out); s.put(B*(1-keep)*(1-ss(.05,.08,np.hypot(a,b))),np.stack([c.L,0*c.L,.001*c.L],-1)); s.graphite(np.clip(G*(1-fill),0,1),tgt=.30,k=.6,p=.52); t=ss(.70,.88,c.L); big=c.P({0:[(94,143),(128,146),(129,156),(94,153)]},.6); big=np.maximum(big,c.P({0:CIR(173.4,134,4.6)},.4)); big=np.maximum(big,c.P({0:[(186,125),(217,121),(218,128),(187,133)]},.5))
    y=paint_yellow(np.clip(.86+(c.L-.56)*.30,.74,.90)); s.put(fill*big,y*(1-t[...,None])+paint_graphite(np.full_like(c.L,.21))*t[...,None]); s.put(fill*(1-big),paint_graphite(np.clip(.27+ss(.60,.86,c.L)*.70,.2,.98)))
    mp=np.maximum(c.P({0:[(98,18.4),(118,20.6),(117.4,31.6),(97.4,29.8)]},.4),c.P({0:[(164,49),(175.6,50.6),(174.6,61.6),(164,63)]},.6)); s.graphite(mp*ss(.02,.05,-b),tgt=.32,k=.9,p=.36); return s.done()
if __name__=='__main__':
    w=sys.argv[1:] or ['docs','pile','estimate','studio','walk']
    if 'docs' in w: save(docs(img('carousel-docs')),'carousel-docs')
    if 'pile' in w: save(pile(img('carousel-pile',wb=None,csig=.7)),'carousel-pile')
    if 'vdocs' in w: run(SV+'clip-docs.mp4',OUT+'clip-docs.mp4',docs,(92,70,112,86),25)
    if 'vpile' in w: run(SV+'clip-pile.mp4',OUT+'clip-pile.mp4',pile,None,27)
    if 'estimate' in w: save(estimate(img('carousel-ui-estimate',wb=None,csig=.6)),'carousel-ui-estimate')
    if 'studio' in w: save(studio(img('carousel-ui-studio',wb=None,csig=.6)),'carousel-ui-studio')
    if 'walk' in w: save(walk(img('carousel-ui-walk',wb=None,csig=.6)),'carousel-ui-walk')
