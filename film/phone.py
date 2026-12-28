import sys,subprocess,json,math,os,re,numpy as np,cv2
from PIL import Image,ImageDraw,ImageFont,ImageFilter
import snd
RAW=os.environ.get('RAW','raw'); CLP='clipst' if RAW=='rawt' else 'clips'
W,H,FPS=1080,1920,30; UW,UH=1012,2200; Y=(255,196,0); K=UW/506
F='/usr/share/fonts/opentype/inter/InterDisplay-%s.otf'; font=lambda s,w='Black':ImageFont.truetype(F%w,s)
HH='/tmp/claude-0/s/460156143347/scratchpad/wt/film/Markaryan/Assets.xcassets/HomeHouse/%s.imageset/%s.jpg'
foto=lambda n:cv2.resize(rgb(HH%(n,n)),(960,1200),interpolation=cv2.INTER_AREA)
clamp=lambda x:min(1.,max(0.,x)); ease=lambda x:(lambda x:x*x*(3-2*x))(clamp(x)); back=lambda x:(lambda x:1+2.7*(x-1)**3+1.7*(x-1)**2)(clamp(x))
rgb=lambda p:cv2.cvtColor(cv2.imread(p),cv2.COLOR_BGR2RGB)
_ui={}
def ui(n):
    if n not in _ui:
        im=rgb(RAW+f'/{n}.png'); _ui[n]=im if im.shape[:2]==(UH,UW) else cv2.resize(im,(UW,UH),interpolation=cv2.INTER_AREA)
    return _ui[n]
# --- обстановка: телефон с зелёным экраном -> четыре угла в каждом кадре
def scene(p):
    r=subprocess.run(['ffmpeg','-v','error','-i',p,'-f','rawvideo','-pix_fmt','rgb24','-'],capture_output=True).stdout
    fr=np.frombuffer(r,np.uint8).reshape(-1,1344,768,3).copy(); qs=[]
    for f in fr:
        a=f.astype(np.int16); m=((a[...,1]>110)&(a[...,1]>1.55*a[...,0])&(a[...,1]>1.55*a[...,2])).astype(np.uint8)
        m=cv2.morphologyEx(m,cv2.MORPH_OPEN,np.ones((9,9),np.uint8)); n,l,st,_=cv2.connectedComponentsWithStats(m); i=1+np.argmax(st[1:,4]); m=(l==i).astype(np.uint8)
        c=max(cv2.findContours(m,cv2.RETR_EXTERNAL,cv2.CHAIN_APPROX_NONE)[0],key=len)[:,0].astype(np.float32); x,y,w,h=st[i][:4]
        def side(pts): vx,vy,x0,y0=cv2.fitLine(pts,cv2.DIST_HUBER,0,.01,.01).ravel(); return vx,vy,x0,y0
        midy=(c[:,1]>y+.25*h)&(c[:,1]<y+.75*h); midx=(c[:,0]>x+.3*w)&(c[:,0]<x+.7*w)
        L=side(c[midy&(c[:,0]<x+w/2)]); R=side(c[midy&(c[:,0]>x+w/2)]); T=side(c[midx&(c[:,1]<y+h/2)]); B=side(c[midx&(c[:,1]>y+h/2)])
        def X(a,b): A=np.array([[a[0],-b[0]],[a[1],-b[1]]]); s=np.linalg.solve(A,[b[2]-a[2],b[3]-a[3]]); return [a[2]+a[0]*s[0],a[3]+a[1]*s[0]]
        qs.append([X(L,T),X(R,T),X(R,B),X(L,B)])
        big=cv2.dilate(m,np.ones((13,13),np.uint8))>0; g=big&(a[...,1]>1.12*np.maximum(a[...,0],a[...,2])); f[g]=(f[g].astype(float)*[.25,.08,.25]).astype(np.uint8); f[m>0]=(6,6,7)
    q=np.array(qs); k=np.array([1,2,3,2,1.])/9; pad=np.concatenate([q[:1],q[:1],q,q[-1:],q[-1:]]); q=sum(pad[i:i+len(q)]*k[i] for i in range(5)); return fr,q
def rrect(w,h,r):
    m=Image.new('L',(w*2,h*2)); ImageDraw.Draw(m).rounded_rectangle((0,0,w*2-1,h*2-1),r*2,fill=255); return np.asarray(m.resize((w,h),Image.LANCZOS))
SCR=rrect(UW,UH,132)
# --- живые экраны
def fit_photo(shot,photo,y0,y1,x0,x1):
    g=cv2.cvtColor(shot,cv2.COLOR_RGB2GRAY)[y0:y1,x0:x1]; best=(-1,)
    for s in np.arange(.9,1.9,.01):
        p=cv2.cvtColor(cv2.resize(photo,None,fx=s/4,fy=s/4,interpolation=cv2.INTER_AREA),cv2.COLOR_RGB2GRAY); t=cv2.resize(g,None,fx=.25,fy=.25,interpolation=cv2.INTER_AREA)
        if p.shape[0]<t.shape[0] or p.shape[1]<t.shape[1]: continue
        r=cv2.matchTemplate(p,t,cv2.TM_CCOEFF_NORMED); _,v,_,l=cv2.minMaxLoc(r)
        if v>best[0]: best=(v,s,l[0]*4,l[1]*4)
    return best
class Slider:
    def __init__(s,name,a,b,win,ymax,texty):
        s.shot=ui(name); A,B=foto(a),foto(b); v,z,px,py=fit_photo(s.shot,A,*win); print(name,'совпадение',round(v,3),round(z,2))
        def lay(P):
            P=cv2.resize(P,None,fx=z,fy=z,interpolation=cv2.INTER_AREA if z<1 else cv2.INTER_CUBIC); o=np.zeros((ymax,UW,3),np.uint8); ox,oy=win[2]-px,win[0]-py
            ys=np.clip(np.arange(ymax)-oy,0,P.shape[0]-1).astype(int); xs=np.clip(np.arange(UW)-ox,0,P.shape[1]-1).astype(int); return P[ys][:,xs]
        A,B=lay(A).astype(np.float32),lay(B).astype(np.float32); sh=s.shot[:ymax].astype(np.float32); base=np.where(np.arange(UW)[None,:,None]<UW//2,A,B)
        r=np.median((sh.mean(2)+2)/(base.mean(2)+2),axis=1); r=np.clip(cv2.GaussianBlur(r.reshape(-1,1).astype(np.float32),(1,61),0),0,1.05).reshape(-1,1,1)
        s.A,s.B=np.clip(A*r,0,255),np.clip(B*r,0,255); d=np.abs(np.where(np.arange(UW)[None,:,None]<UW//2,s.A,s.B)-sh).max(2)
        m=cv2.dilate(cv2.morphologyEx((d>46).astype(np.uint8),cv2.MORPH_OPEN,np.ones((3,3),np.uint8)),np.ones((9,9),np.uint8)).astype(np.float32); m[:texty,UW//2-60:UW//2+60]=0; m[:150]=1; m[150:texty]*=0 if name=='evening_38_0' else 1
        s.m=cv2.GaussianBlur(m,(7,7),0)[...,None]; s.sh=sh; s.ymax=ymax; s.hy=win[4] if len(win)>4 else 0
    def __call__(s,x,hy,col):
        o=s.shot.copy(); x=int(x*UW); im=np.ascontiguousarray(np.concatenate([s.A[:,:x],s.B[:,x:]],1),dtype=np.float32); cv2.line(im,(x,150),(x,s.ymax),(255,255,255),5,cv2.LINE_AA); cv2.circle(im,(x,hy),36,col,-1,cv2.LINE_AA)
        for d in(-1,1): cv2.polylines(im,[np.array([[x+d*8,hy-12],[x+d*20,hy],[x+d*8,hy+12]])],False,(20,20,20),5,cv2.LINE_AA)
        o[:s.ymax]=(im*(1-s.m)+s.sh*s.m).astype(np.uint8); return o
class Scan:
    # камера под настоящими кнопками; цветная сетка лидара ложится так же, как её рисует ARKit
    def __init__(s,photo='room-before'):
        s.shot=ui('lidar-scan').astype(np.float32); P=rgb(HH%(photo,photo)); s.P=cv2.resize(P,(1760,2200),interpolation=cv2.INTER_CUBIC); z=UH/1200
        bg=np.median(s.shot[600:1300,300:700].reshape(-1,3),0); d=np.abs(s.shot-bg).max(2); s.a=cv2.GaussianBlur((d<7).astype(np.float32),(5,5),0)[...,None]; s.a[:330]*=1
        s.a[:,:]=np.where(s.a>.5,1,s.a)
        w,h=960,1200; q={'back':[(215,278),(742,278),(752,830),(218,832)],'floor':[(218,832),(752,830),(1342,1300),(-382,1300)],'left':[(-60,-52),(215,278),(218,832),(-60,1049)],'right':[(742,278),(1010,-92),(1010,1036),(752,830)],'ceil':[(-150,-160),(1059,-160),(742,278),(215,278)]}
        rng=np.random.default_rng(3); s.tri=[]
        for n,c in q.items():
            nx,ny={'back':(17,13),'floor':(17,12),'left':(5,13),'right':(5,13),'ceil':(15,8)}[n]; M=cv2.getPerspectiveTransform(np.float32([[0,0],[1,0],[1,1],[0,1]]),np.float32(c)); g=np.array([[i/nx,j/ny] for j in range(ny+1) for i in range(nx+1)],np.float32); jt=rng.normal(0,.28,g.shape)/[nx,ny]; jt[(g[:,0]==0)|(g[:,0]==1),0]=0; jt[(g[:,1]==0)|(g[:,1]==1),1]=0; g=(g+jt).astype(np.float32)
            p=cv2.perspectiveTransform(g[None],M)[0]*z; dep=lambda u,v:{'back':1.,'floor':1-v,'left':u,'right':1-u,'ceil':v}[n]
            for j in range(ny):
                for i in range(nx):
                    a=j*(nx+1)+i; b,cc,d_=a+1,a+nx+1,a+nx+2
                    for t in ((a,b,d_),(a,d_,cc)) if rng.random()<.5 else ((a,b,cc),(b,d_,cc)):
                        k=dep((i+.5)/nx,(j+.5)/ny)+rng.normal(0,.03); hsv=np.uint8([[[int(np.clip(28+k*95,20,128)),235,255]]]); col=cv2.cvtColor(hsv,cv2.COLOR_HSV2RGB)[0,0]; s.tri.append((p[list(t)],tuple(int(v) for v in col),p[list(t)].mean(0),rng.random()))
        s.lines=[[np.array(v)*z for v in e] for e in (((215,278),(742,278)),((742,278),(752,830)),((752,830),(218,832)),((218,832),(215,278)),((308,350),(740,350)),((740,350),(740,825)),((740,825),(308,825)),((308,825),(308,350)),((742,278),(960,-23)),((752,830),(960,995)))]
    def __call__(s,u):
        x0=int(u*(s.P.shape[1]-UW)); pan=s.P[:,x0:x0+UW]; im=pan.copy(); ov=im.copy(); front=-300+u*1.35*(s.P.shape[1]+700)
        for t,c,m,r in s.tri:
            if m[0]+r*260<front and -200<m[0]-x0<UW+200:
                q=np.int32((t-[x0,0])*8); cv2.polylines(ov,[q],True,c,3,cv2.LINE_AA,3)
        im=cv2.addWeighted(ov,.8,im,.2,0)
        for a,b in s.lines:
            for k in range(24):
                p,q=a+(b-a)*k/24,a+(b-a)*(k+1)/24
                if p[0]<front-420: cv2.line(im,(int(p[0]-x0),int(p[1])),(int(q[0]-x0),int(q[1])),(255,255,255),7,cv2.LINE_AA)
        return (s.shot*(1-s.a)+im*s.a).astype(np.uint8)
class Clip:
    # живой экран: снят в симуляторе медленно, играется быстрее; кадры лежат в clips/<имя>
    def __init__(s,name,t0,speed,dur):
        import glob
        s.d=CLP+f'/{name}_{t0}_{speed}_{dur}'; s.last=(-1,None)
        if not os.path.exists(s.d+'/ok'):
            os.makedirs(s.d,exist_ok=True); subprocess.run(['ffmpeg','-v','error','-y','-ss',str(t0),'-i',RAW+f'/{name}.mp4','-vf',f'setpts=(PTS-STARTPTS)/{speed},fps=60,scale=1012:2200:flags=lanczos','-t',str(dur),'-q:v','2','-pix_fmt','yuvj444p',s.d+'/%04d.jpg'],check=True); open(s.d+'/ok','w').write('1')
        s.n=len(glob.glob(s.d+'/*.jpg'))
    def __call__(s,u):
        i=max(1,min(s.n,int(u*60)+1))
        if s.last[0]!=i: s.last=(i,rgb(s.d+f'/{i:04d}.jpg'))
        return s.last[1]
def tapdot(im,x,y,p):
    x,y=int(x*K),int(y*K); r=int(46-10*math.sin(math.pi*clamp(p*2))); ov=im.copy(); cv2.circle(ov,(x,y),r,(255,255,255),-1,cv2.LINE_AA); a=.62*(1-clamp((p-.75)/.25))*clamp(p/.12)
    im[:]=cv2.addWeighted(ov,a,im,1-a,0); 
    if p>.35: cv2.circle(ov:=im.copy(),(x,y),int(46+70*(p-.35)),(255,255,255),5,cv2.LINE_AA); q=.5*(1-p); im[:]=cv2.addWeighted(ov,q,im,1-q,0)
# --- титры
def sprite(s,size,maxw=900):
    f=font(size); toks=[]; y=False
    for t in s.split():
        st=y or t.startswith('*') or ('*' in t); body=t.replace('*','')
        if t.count('*')==1: y=not y
        toks.append((body,st))
    sp=f.getlength(' '); lines=[[]]
    for t in toks:
        if lines[-1] and sum(f.getlength(a[0])+sp for a in lines[-1])+f.getlength(t[0])>maxw: lines.append([])
        lines[-1].append(t)
    lh=int(size*1.13); im=Image.new('RGBA',(W,lh*len(lines)+60)); sh=Image.new('RGBA',im.size); d=ImageDraw.Draw(im); ds=ImageDraw.Draw(sh)
    for i,l in enumerate(lines):
        x=(W-sum(f.getlength(a) for a,_ in l)-sp*(len(l)-1))/2; yy=30+i*lh+lh/2
        for c,st in l:
            ds.text((x,yy+4),c,font=f,fill=(0,0,0,230),anchor='lm',stroke_width=12,stroke_fill=(0,0,0,230)); d.text((x,yy),c,font=f,fill=Y if st else (255,255,255),anchor='lm',stroke_width=5,stroke_fill=(0,0,0)); x+=f.getlength(c)+sp
    return Image.alpha_composite(sh.filter(ImageFilter.GaussianBlur(14)),im)
def put(im,sp,cx,cy,s=1.,a=1.):
    if abs(s-1)>.01: sp=sp.resize((max(1,int(sp.width*s)),max(1,int(sp.height*s))),Image.BILINEAR)
    if a<1: sp=sp.copy(); sp.putalpha(sp.getchannel('A').point(lambda v:int(v*a)))
    im.paste(sp,(int(cx-sp.width/2),int(cy-sp.height/2)),sp)
def pill(s,size=28):
    f=font(size,'SemiBold'); w=int(f.getlength(s))+44; im=Image.new('RGBA',(w,size+30)); d=ImageDraw.Draw(im); d.rounded_rectangle((0,0,w-1,size+29),(size+30)//2,fill=(0,0,0,165)); d.text((w/2,(size+30)/2),s,font=f,fill=(255,255,255,235),anchor='mm'); return im
def brand():
    im=Image.new('RGBA',(700,150)); d=ImageDraw.Draw(im); d.rounded_rectangle((0,0,699,149),46,fill=(11,11,12,242)); ic=Image.open('icon2.png').convert('RGBA').resize((106,106),Image.LANCZOS); m=Image.new('L',(106,106)); ImageDraw.Draw(m).rounded_rectangle((0,0,105,105),25,fill=255); im.paste(ic,(24,22),m)
    d.text((156,52),'СтройПлан 3D',font=font(46,'Bold'),fill=(255,255,255),anchor='lm'); d.text((156,104),'приложение для iPhone, скоро',font=font(32,'Medium'),fill=Y,anchor='lm'); return im
