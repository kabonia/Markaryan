"""howto.mp4 — «Как это работает»: 48 с, 1440 кадров. Каждый сюжет красится своим правилом кусками по 30 кадров;
фотографии готового дома не трогаем; на переходах — плавное смешение соседних чистых кадров."""
import sys,os; from rules import *; from PIL import Image
SRC=O+'howto.mp4'; W,H,FPS,N=960,540,30,1440
def trackseg(f0,f1,pts,ref,extra=(),win=31):
    class Q: pass
    q=Q(); q.rgb,_=read(SRC,ss=(f0-.5)/FPS,frames=f1-f0+1,size=(682,384)); q.T=len(q.rgb); q.k=2.0; return track(q,pts,(ref-f0)/(f1-f0),win=win,smooth=1.5,extra=extra)
def h_scan(c):
    s=Style(c,bg=.62,bgL=.58,keep=.05)
    h=skin(c,(.016,.040),rb=(-.12,-.08))*c.P({.06:[(84,112),(150,104),(165,108),(214,108),(350,164),(350,200),(110,200),(84,160)],.24:[(106,112),(170,106),(185,108),(234,108),(350,158),(350,200),(130,200),(106,165)],.40:[(138,112),(200,106),(212,108),(264,110),(350,163),(350,200),(160,200),(138,165)],.56:[(122,120),(190,112),(205,116),(257,118),(350,168),(350,200),(140,200),(122,175)],.72:[(100,132),(175,116),(190,120),(252,122),(350,163),(350,200),(120,200),(100,180)],.88:[(90,132),(180,118),(195,122),(252,124),(350,168),(350,200),(110,200),(90,185)]},5)
    hol=c.P({.60:[(116,60),(145,56),(232,58),(230,118),(144,132),(116,108)],.66:[(98,50),(143,46),(250,50),(248,120),(143,138),(98,110)],.72:[(88,44),(142,41),(262,45),(258,122),(143,142),(88,110)],.80:[(78,35),(141,28),(267,36),(262,119),(142,142),(78,108)],.88:[(71,27),(141,17),(270,29),(266,117),(141,141),(71,107)],1:[(68,23),(141,13),(274,25),(270,116),(141,141),(68,106)]},2)*when(c,(0,0),(.57,0),(.66,1),(1,1))
    st=wide(c,ss(.055,.095,-c.ra),6); r=ridge(c,2.6,(.012,.050)); beam=ss(.72,.86,c.L)*ss(.03,.07,-c.ra)*st
    m=np.clip(np.maximum(st*r*.95,np.maximum(beam,hol*ridge(c,2.4,(.010,.050)))),0,1)*(1-h); s.put(hol*(1-h)*.16,paint_yellow(np.full_like(c.L,.80))); s.natural(h)
    glow=np.clip(np.maximum(gaussian_filter(beam,(.6,3.4*c.k/1.46,3.4*c.k/1.46)),hol*gaussian_filter(m,(.6,3*c.k/1.46,3*c.k/1.46)))*1.1,0,.45); s.put(glow*(1-m)*(1-h),paint_yellow(np.clip(s.Lc+.08,0,.8))); s.yellow(m,tgt=.86,k=.45,p=.72); return s.done()
def h_plan(c):
    s=Style(c,bg=.90,bgL=.86,keep=.05)
    A=c.P({.6:[(56,73),(151,10),(152,10),(264,32),(281,51),(281,51),(276,114),(232,156),(200,146),(170,174),(61,138)],.66:[(51,68),(155,5),(156,5),(264,30),(281,49),(281,49),(277,115),(229,159),(196,148),(163,176),(56,137)],.70:[(48,64),(162,3),(163,3),(267,29),(283,51),(283,51),(279,118),(225,162),(193,149),(156,178),(53,133)],.76:[(44,58),(170,0),(171,0),(275,31),(287,54),(287,54),(282,123),(218,166),(187,152),(144,180),(50,127)],.92:[(40,40),(190,-3),(205,-3),(292,36),(291,109),(287,111),(284,139),(192,176),(168,158),(109,180),(46,112)],1:[(41,29),(183,-3),(230,-3),(298,42),(297,118),(287,120),(284,142),(178,174),(158,158),(88,178),(46,106)]},.8)*when(c,(0,0),(.60,0),(.66,1),(1,1))
    s.yellow(A*green(c,(.012,.032)),tgt=.80,k=.95,p=.62); return s.done()
def h_draw(c):
    s=Style(c,bg=.74,bgL=.80,keep=.06); Hn=c.P({0:[(60,-9),(350,-9),(350,126),(262,158),(172,190),(60,140)]},3)*when(c,(0,1),(.475,1),(.50,0),(1,0))
    Sc=c.P({.08:[(-5,113),(100,88),(205,62),(215,60),(350,92),(350,140),(215,192),(180,200),(-5,138)],.24:[(-5,110),(100,81),(207,52),(216,53),(350,87),(350,138),(200,192),(180,200),(-5,138)],.5:[(-5,110),(100,82),(207,54),(216,55),(350,92),(350,142),(205,192),(185,200),(-5,142)],.56:[(-5,111),(100,84),(207,57),(218,58),(350,98),(350,146),(214,192),(130,196),(-5,156)],.61:[(-5,112),(62,94),(207,58),(225,60),(350,102),(350,160),(258,193),(66,193),(-5,169)],.65:[(-5,112),(60,99),(180,60),(292,98),(350,114),(350,169),(290,193),(24,193),(-5,181)],.69:[(-5,112),(54,102),(180,60),(296,92),(350,108),(350,182),(318,196),(-5,196),(-5,196)],.80:[(-5,112),(41,103),(180,60),(303,95),(350,112),(350,200),(318,200),(-5,200),(-5,200)],1:[(-5,116),(28,109),(180,60),(306,82),(350,106),(350,200),(318,200),(-5,200),(-5,200)]},1.2)
    h=Hn*tight(c.gf(Sc*ss(-.012,.016,c.ra)*ss(.30,.38,c.L)+(1-Sc)*ss(.020,.042,c.ra),(1,2,2),4e-4)); g=green(c,(.016,.040)); scr=1-c.P({0:[(-9,-9),(120,-9),(-9,28)]},2); ln=when(c,(0,0),(.04,0),(.08,1),(.56,1),(.64,0),(1,0))
    m=ln*(1-h)*np.clip(wide(c,ss(.080,.115,-c.ra),4)*ridge(c,2.8,(.012,.050))*1.15,0,1)
    s.graphite(np.maximum(np.maximum(g*scr,Sc),dark(c,(.30,.40)))*(1-h)*(1-m),tgt=.27,k=.7,p=.50); s.natural(h,sat=1.1,wb=.4,floor=(.055,.050)); s.put(np.clip(gaussian_filter(m,(0,3*c.k/1.46,3*c.k/1.46))*1.4,0,.6)*(1-m)*(1-h),paint_yellow(np.full_like(c.L,.58))); s.yellow(m,tgt=.84,k=.25,p=.80)
    B=c.P({.56:[(69,106),(180,74),(286,109),(286,145),(172,184),(71,140)],.61:[(63,88),(180,58),(290,92),(289,149),(168,192),(65,143)],.65:[(59,76),(180,47),(293,82),(291,152),(164,196),(62,147)],.69:[(53,58),(182,29),(296,64),(293,158),(160,202),(56,150)],.72:[(49,49),(184,20),(299,56),(295,161),(158,207),(53,152)],.80:[(38,33),(194,6),(304,45),(299,171),(145,214),(43,157)],.88:[(31,26),(200,1),(307,45),(302,184),(125,218),(36,158)],.97:[(24,19),(210,-1),(307,48),(302,195),(95,212),(31,158)],1:[(23,18),(212,-1),(307,48),(302,196),(92,212),(31,158)]},.8)*when(c,(0,0),(.53,0),(.62,1),(1,1))
    s.put(B*.62,paint_yellow(np.clip(.80+(c.L-.72)*.8,.5,.95))); s.yellow(B*np.clip(ridge(c,3.0,(.012,.05)),0,1),tgt=.92,k=.4,p=.86); return s.done()
def sf(l,bl,br,r,t,a,b): return [(l,a+14),(l+4,a+4),(l+10,a),(bl-4,a),(bl,t+3),(bl+4,t),(br-4,t),(br,t+3),(br+4,a),(r-8,a),(r-2,a+6),(r,a+16),(r-2,b-12),(r-8,b-2),(l+9,b-2),(l+2,b-14)]
def h_design(c):
    s=Style(c,bg=.82,bgL=.74,keep=.08); S=c.P({.36:sf(76,104,240,267,94,103,153),.4:sf(75,104,240,268,94,103,153.5),.56:sf(70,98.5,243,272,94.5,103.5,155),.72:sf(65,95,246,278,94,103.5,157),.92:sf(58.5,92,250,284,93.5,102.5,161),1:sf(56,90,252,286,93.5,102,162)},.8)*when(c,(0,0),(.355,0),(.40,1),(1,1))
    S=S*(1-c.P({0:BOX(274,86,300,140)},2)*dark(c,(.24,.32))*when(c,(0,0),(.66,0),(.74,1),(1,1))); F=c.P({0:BOX(-9,154,350,200)},3)*(1-S); g=green(c,(.010,.030)); s.concrete(g*F,tgt=.66,k=.8,p=.70,keep=.02)
    pl=g*(1-S)*(1-F)*dark(c,(.62,.72))*when(c,(0,0),(.48,0),(.56,1),(1,1)); s.graphite(pl,tgt=.34,k=.9,p=.36); s.graphite(tight(c.gf(ss(.030,.055,c.ra),(1,2,2),6e-4))*c.P({0:BOX(26,-9,106,150)},2)*when(c,(0,0),(.40,0),(.5,1),(1,1)),tgt=.44,k=.9,p=.50)
    s.yellow(S*dark(c,(.70,.80)),tgt=.77,k=1.0,p=.47); s.light(lamp(c,(.03,.08),(.70,.86))*c.P({0:BOX(228,20,350,130)},8)*when(c,(0,0),(.70,0),(.8,1),(1,1))*(1-S),sat=.75); return s.done()
HALL=None
def ring(q,d): return {t:[(q[t][0][0]+d,q[t][0][1]+d),(q[t][1][0]-d,q[t][1][1]+d),(q[t][2][0]-d,q[t][2][1]+d),(q[t][3][0]-d,q[t][3][1]+d),(q[t][4][0]-d,q[t][4][1]-d),(q[t][5][0]+d,q[t][5][1]-d)] for t in q}
def h_plan2d(c):
    s=Style(c,bg=.9,bgL=.9,keep=0); s.Lc=c.L; s.out=c.lab*np.array([1,.30,.30],np.float32); g=tight(c.gf(ss(.030,.065,-c.ra),(0,1,1),2e-4)); b=tight(c.gf(ss(.035,.075,-c.rb)*ss(-.03,-.01,c.ra),(0,1,1),2e-4)); Oq=c.P(ring(HALL,-1.2),.3); In=c.P(ring(HALL,2.6),.3); fill=In*ss(.90,.95,c.L)*tight(c.gf(ss(.001,.007,-c.ra),(0,3,3),1e-3))
    s.put(fill*.55,paint_yellow(np.full_like(c.L,.955))); s.graphite(b,tgt=.62,k=.4,p=.60); s.graphite(g,tgt=.26,k=.6,p=.50); s.yellow(np.clip(Oq-In,0,1)*np.maximum(g,ss(.02,.05,-c.ra)),tgt=.85,k=.5,p=.50); return s.done()
def h_3d(c): s=Style(c,bg=.9,bgL=.9); s.Lc=c.L; lab=oklab(c.lin*c.gain); s.out=lab; return s.done()
def h_phones(c):
    s=Style(c,bg=.9,bgL=.9); s.Lc=c.L; s.out=c.lab.copy(); k=c.k
    G=tight(c.gf(ss(.050,.095,-c.ra)*ss(.20,.30,c.L)*(1-ss(.84,.92,c.L)),(0,1,1),2e-4)); n=int(round(1.7*k)); K=cv2.getStructuringElement(cv2.MORPH_ELLIPSE,(2*n+1,2*n+1)); M=np.stack([cv2.morphologyEx(f,cv2.MORPH_CLOSE,K) for f in G])
    R=np.maximum(c.P({.2:[(108,170),(164,177),(164,195),(106,192)],.33:[(105,174),(166,181),(166,200),(103,198)],.5:[(100,180),(168,187),(168,206),(98,204)],.67:[(94,192),(170,196),(170,214),(92,212)]},1)*when(c,(0,1),(.75,1),(.8,0),(1,0)),c.P({.1:CIR(228,158,9),.2:CIR(227,159,9.5),.87:CIR(217,175,11.5),1:CIR(216,177,12)},.8))
    mb=tight(c.gf(ss(.003,.012,-c.ra)*ss(.74,.82,c.L),(0,4,4),2e-3))*(1-M); s.put(mb,paint_concrete(np.clip(c.L,0,1),c.lab,0)); b=tight(c.gf(ss(.05,.10,-c.rb)*(1-ss(.7,.8,c.L)),(0,1,1),3e-4)); s.graphite(b*c.P({0:BOX(110,-9,345,60)},1),tgt=.40,k=.6,p=.45)
    t=ss(.66,.86,c.L); s.put(np.maximum(G,0)*(1-R),paint_graphite(np.clip(.27+ss(.60,.86,c.L)*.70,.2,.98))); I=M*R; s.put(I,paint_yellow(np.clip(.86+(c.L-.56)*.35,.7,.9))*(1-t[...,None])+paint_graphite(np.full_like(c.L,.2))*t[...,None]); return s.done()
PEN=LEAF=PHONE=None
def h_docs(c):
    s=Style(c,bg=.88,bgL=.86,keep=.12); s.graphite(green(c,(.008,.03))*c.P({0:BOX(-9,-9,62,50)},3)*dark(c,(.72,.84)),tgt=.40,k=.9,p=.5); pen=c.P(PEN,.7); s.yellow(pen*dark(c,(.84,.92)),tgt=.80,k=1.0,p=.66); ph=c.P(PHONE,1)
    s.concrete(ph*ss(.05,.09,c.C),tgt=.55,k=.6,p=.6,keep=0); s.graphite(ph*tight(c.gf(ss(.05,.10,-c.rb),(0,1,1),3e-4)),tgt=.28,k=.5,p=.5); s.yellow(ph*tight(c.gf(ss(.030,.065,-c.ra)*ss(-.05,-.02,c.rb),(0,1,1),3e-4)),tgt=.84,k=.4,p=.5); return s.done()
# сюжет: (первый кадр шкалы, последний, правило, баланс белого (от, до, x0, y0, x1, y1)), чистые кадры
SEG=[(0,149,h_scan,(3,20,246,40,276,80),0,142),(150,299,h_plan,(160,185,110,145,230,155),157,292),(300,449,h_draw,(306,330,30,50,110,66),307,443),(450,599,h_design,None,457,592),(600,719,h_plan2d,'one',607,705),(720,839,h_3d,(722,740,300,4,340,24),716,834),(840,929,h_phones,'one',848,929),(930,1259,None,None,942,1252),(1260,1439,h_docs,(1275,1290,70,62,100,74),1270,1439)]
def wbgain(seg):
    q=seg[3]
    if q=='one': return np.ones(3,np.float32)
    if q is None:
        v,_=read(SRC,ss=(seg[0]+100-.5)/FPS,frames=2,size=(480,270)); R=lin(v); lab=oklab(R); L,a,b=lab[...,0],lab[...,1],lab[...,2]; sel=(L>.55)&(L<.93)&(np.hypot(a,b)<.05)&(np.arange(270)[None,:,None]<120); return np.median(R[sel],axis=0)
    v,_=read(SRC,ss=(q[0]-.5)/FPS,frames=2); R=lin(v); k=H/192; return np.median(R[:,int(q[3]*k):int(q[5]*k),int(q[2]*k):int(q[4]*k)].reshape(-1,3),axis=0)
def chunk(seg,a,b,m,wb):
    f0,f1=seg[4],seg[5]; A,B=max(f0,a-m),min(f1,b+m); v,_=read(SRC,ss=(A-.5)/FPS,frames=B-A+1); v=v[:B-A+1]
    if seg[2] is None: return v[a-A:b-A+1]
    c=Clip('',wb=wb,rgb=v,fps=FPS); c.u0=(A-seg[0])/(seg[1]-seg[0]); c.u1=(B-seg[0])/(seg[1]-seg[0]); return seg[2](c)[a-A:b-A+1]
def prep(which=None):
    global HALL,PEN,PHONE
    if which in(None,4): q=trackseg(600,719,[(96,15),(129.5,15),(129.5,50),(151.5,50),(151.5,175.5),(96,175.5)],655); HALL=q
    if which in(None,8): q=trackseg(1262,1439,[(290,59),(312,62.5),(345,70),(345,79),(309,70),(147,128),(181,109),(253,155),(222,184)],1434,extra=[(70,75),(170,41),(208,79),(95,118),(262,78),(278,133),(330,90),(40,125)]); q={((t*177+2)/179):p for t,p in q.items()}; PEN={t:p[:5] for t,p in q.items()}; PHONE={t:p[5:] for t,p in q.items()}
def preview(out,frames):
    prep(); R=[]
    for f in frames:
        for i,s in enumerate(SEG):
            if s[4]<=f<=s[5]: R.append((f,read(SRC,ss=(f-.5)/FPS,frames=1)[0][0],chunk(s,f,f,3,wbgain(s) if s[2] else None)[0]))
    w,h=480,270; im=Image.new('RGB',(w*4,((len(R)+1)//2)*h))
    for i,(f,a,b) in enumerate(R):
        for j,q in enumerate((a,b)): im.paste(Image.fromarray((np.clip(q,0,1)*255+.5).astype(np.uint8)).resize((w,h),Image.LANCZOS),(((i%2)*2+j)*w,(i//2)*h))
    im.save(out)
def render(out,crf=26):
    prep(); ff=subprocess.Popen(['ffmpeg','-v','error','-y','-f','rawvideo','-pix_fmt','rgb24','-s',f'{W}x{H}','-r',str(FPS),'-i','-','-an','-vf','scale=out_color_matrix=bt709:out_range=tv:flags=lanczos+accurate_rnd+full_chroma_int,format=yuv420p','-c:v','libx264','-profile:v','high','-preset','slow','-crf',str(crf),'-threads','2','-x264-params','aq-mode=3:aq-strength=0.8:keyint=150:bframes=5:ref=5','-colorspace','bt709','-color_primaries','bt709','-color_trc','iec61966-2-1','-color_range','tv','-movflags','+faststart',out],stdin=subprocess.PIPE)
    put=lambda v: ff.stdin.write((np.clip(v,0,1)*255+.5).astype(np.uint8).tobytes()); last=None; n=0
    for i,s in enumerate(SEG):
        wb=wbgain(s) if s[2] else None; a=s[4]
        while a<=s[5]:
            b=min(s[5],a+29); v=chunk(s,a,b,3,wb)
            if last is not None:                      # переход: последний чистый кадр → первый чистый
                p,f=last; k=a-f-1
                for j in range(k): t=(j+1)/(k+1); t=t*t*(3-2*t); put(p*(1-t)+v[0]*t); n+=1
                last=None
            put(v); n+=len(v); prev=v[-1]; a=b+1; print(i,b,flush=True)
        last=(prev,s[5])
    ff.stdin.close(); ff.wait(); print('кадров',n)
if __name__=='__main__':
    if sys.argv[1]=='prev': preview(sys.argv[2],[int(x) for x in sys.argv[3].split(',')])
    else: render(sys.argv[1],float(sys.argv[2]) if len(sys.argv)>2 else 26)
