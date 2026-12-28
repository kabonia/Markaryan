import sys
from phone import *
VER=sys.argv[1]                      # full | insta (без главы про деньги, рубли размыты)
FPS=60; SP=1.06; FIT3=json.load(open('fit3.json'))
CH=[('k0',''),('k1','Лидар'),('k2','Проверка скана'),('k3','Комната и дом'),('k4','Дом и контроль'),('k5','Проводка и чертежи'),('k6','Смета'),('k7','Материалы'),('k8','Стройка'),('k9','Участок и дизайн'),('ks','Студия 3D'),('ka','Голос')]
if VER=='insta': CH=[c for c in CH if c[0]!='k6']
FIT3['ks']={'dur':8.2*SP,'seg':[[1.25*SP,3.1*SP,'Студия — *в цвете*',0],[3.3*SP,5.6*SP,'Меняешь *полы и стены*',0],[5.8*SP,8.1*SP,'Фон *чёрный* или *белый*',0]]}
OFF={};t=1.0
for k,_ in CH: OFF[k]=t; t+=FIT3[k]['dur']/SP+(.18 if k!='ka' else 0)
L=round(t+1.6,2)
S=[];TAP=[];CAM=[];SNAP=set();LENS=[];SCN=[];HOLD=[]
_c='k0'
T=lambda i,d=0:OFF[_c]+FIT3[_c]['seg'][i][0]/SP+d
E=lambda i,d=0:OFF[_c]+FIT3[_c]['seg'][i][1]/SP+d
go=lambda t,tr,s:S.append((t,tr,s)); tap=lambda t,x,y,*r:TAP.append((t,x,y,*r))
def cam(t,cx,cy,w,snap=0):
    CAM.append((t,cx,cy,w)); 
    if snap: SNAP.add(len(CAM)-1)
def lens(a,b,x0,y0,x1,y1,dy=800,wd=980): LENS.append((a,b,(x0,y0,x1,y1),dy,wd))
scn=lambda t,m:SCN.append((t,m))
_fp=fit_photo
def fit_photo(shot,photo,*w):
    f='fp_%d_%d_%d.json'%(int(shot[::50,::50].sum()),int(photo[::50,::50].sum()),w[0])
    if os.path.exists(f): return json.load(open(f))
    r=[float(x) for x in _fp(shot,photo,*w)]; json.dump(r,open(f,'w')); return r
import phone; phone.fit_photo=fit_photo
# ---------- особые экраны
class Scan2(Scan):
    def __init__(s,photo='room-before'):
        super().__init__(photo); s.f1=font(50,'SemiBold'); s.f2=font(33,'Regular'); s.f3=font(38,'Medium'); s.a2=s.a.copy(); s.a2[372:505,30:982]=1
        s.ring=(177,1792); s.bg=tuple(int(v) for v in np.median(s.shot[275:290,600:780].reshape(-1,3),0)); s.bg2=tuple(int(v) for v in np.median(s.shot[1880:1905,120:240].reshape(-1,3),0)); s.bg3=tuple(int(v) for v in np.median(s.shot[1598:1608,140:340].reshape(-1,3),0))
    def draw(s,p,sec):
        im=super().__call__(clamp((p-.08)/.92)); warn=sec<1.6
        if not warn:
            y0,y1=372,505; x0=int(clamp((p-.08)/.92)*(s.P.shape[1]-UW)); pan=super().__call__  # чип ушёл: под ним снова камера
            im[y0:y1,30:982]=s.cam[y0:y1,30:982]
        pi=Image.fromarray(im); d=ImageDraw.Draw(pi); pc=int(round(p*100))
        d.rectangle((284,243,600,286),fill=s.bg); mm=int(p*112); d.text((290,264),f'{mm//60}:{mm%60:02d} · снято {pc}%',font=s.f2,fill=(178,178,182),anchor='lm')
        x0,x1,y=37,975,335; d.rounded_rectangle((x0,y-7,x1,y+7),7,fill=(110,110,112)); d.rounded_rectangle((x0,y-7,x0+(x1-x0)*max(.02,p),y+7),7,fill=Y)
        d.rectangle((268,1552,384,1596),fill=s.bg3); d.text((274,1573),f'{min(100,int(p*108))} %',font=s.f3,fill=(178,178,182),anchor='lm')
        cx,cy=s.ring; r=98; d.ellipse((cx-r-3,cy-r-3,cx+r+3,cy+r+3),fill=s.bg2); d.ellipse((cx-r,cy-r,cx+r,cy+r),outline=(104,104,106),width=15); d.arc((cx-r,cy-r,cx+r,cy+r),-90,-90+360*p,fill=Y,width=15); d.text((cx,cy-16),f'{pc} %',font=s.f1,fill=(255,255,255),anchor='mm'); d.text((cx,cy+32),'снято',font=font(31,'Medium'),fill=(190,190,194),anchor='mm')
        return np.asarray(pi)
    def __call__(s,p,sec):
        keep=s.a; s.a=np.ones_like(s.a); u=clamp((p-.08)/.92); s.cam=Scan.__call__(s,u); s.a=keep; return s.draw(p,sec)
class WallLens:
    # лупа: снаружи готовая стена, внутри круга фото до отделки
    def __init__(s):
        s.shot=ui('room-lens'); A=foto('room-after'); B=foto('room-before'); v,z,px,py=fit_photo(s.shot,B,1050,1500,40,960); print('лупа',round(v,3),round(z,2))
        def lay(P):
            P=cv2.resize(P,None,fx=z,fy=z,interpolation=cv2.INTER_CUBIC); ys=np.clip(np.arange(1660)-(1050-py),0,P.shape[0]-1).astype(int); xs=np.clip(np.arange(UW)-(40-px),0,P.shape[1]-1).astype(int); return P[ys][:,xs]
        s.A,s.B=lay(A),lay(B); r=np.median((s.shot[:1660].astype(float).mean(2)+2)/(s.B.astype(float).mean(2)+2),1); r=np.clip(cv2.GaussianBlur(r.reshape(-1,1).astype(np.float32),(1,61),0),.2,1.1).reshape(-1,1,1); s.A=np.clip(s.A*r,0,255).astype(np.uint8)
    def __call__(s,x,y):
        o=s.shot.copy(); reg=o[330:1560]; reg[:]=s.A[330:1560]; o[330:1560]=reg; m=np.zeros((1660,UW),np.uint8); c=(int(x*K),int(y*K)); cv2.circle(m,c,248,255,-1,cv2.LINE_AA); a=(m[330:1560,:,None]/255.); o[330:1560]=(o[330:1560]*(1-a)+s.B[330:1560]*a).astype(np.uint8); cv2.circle(o,c,248,Y,10,cv2.LINE_AA); return o
SIGN=np.array([(60,650),(72,612),(84,600),(88,640),(80,668),(98,630),(112,618),(110,650),(126,628),(138,622),(136,650),(150,630),(166,615),(158,660),(180,628),(200,640),(228,618)],float)
def act(u):
    im=ui('act').copy()
    if u<=0: return im
    cv2.rectangle(im,(int(50*K),int(596*K)),(int(240*K),int(694*K)),tuple(int(v) for v in im[int(600*K),int(70*K)]),-1); t=np.linspace(0,len(SIGN)-1,220); P=np.stack([np.interp(t,range(len(SIGN)),SIGN[:,i]) for i in(0,1)],1); P=cv2.GaussianBlur(P.astype(np.float32),(1,9),0)
    n=max(2,int(220*clamp(u))); cv2.polylines(im,[np.int32(P[:n]*K*8)],False,(25,40,120),7,cv2.LINE_AA,3); return im
def timer(sec):
    im=Image.fromarray(ui('hands-step').copy()); 
    if sec>0:
        d=ImageDraw.Draw(im); d.rectangle((56,930,440,1105),fill=im.getpixel((620,900))); s=180-int(sec*3.2); d.text((66,1018),f'{s//60}:{s%60:02d}',font=font(190,'ExtraLight'),fill=Y,anchor='lm')
    return np.asarray(im)
SPL=None
def splash(t):
    global SPL
    if SPL is None: SPL=[rgb(f'spl/{i:03d}.png') for i in range(88)]
    return SPL[int(clamp((t-.25)/1.5)*87)]
# ---------- сценарий
scan=Scan2(); scanb=Scan2('room-after'); wl=WallLens(); sl=Slider('photodesign','room-before','room-after',(240,620,40,440),1160,760)
home=lambda u:pic('look-evening'); vres=Clip('v-result',1.0,5,4.2); vcut=Clip('v-cut',1.0,5,4.2); vhouse=Clip('v-street',2.0,4.5,3.1); vnets=Clip('v-nets2',1.0,5,3.4); shade=Clip('v-shade',0,.62,3.4); walk=Clip('v-tour',.1,1.35,6); vfin=Clip('v-finish',4.6,8,3.2); vbg=Clip('v-bg',2.4,4.5,5)
_c='k0'; scn(0,'s'); go(0,'cut',splash); cam(0,253,560,1180); cam(T(0,1.0),253,560,700)
h0=T(1,-.12); go(h0,'cut',lambda t:home(t-h0)); scn(h0,'C'); cam(h0,253,560,470,1); cam(T(1,.35),253,520,640); go(T(2,.05),'push','calcs'); cam(T(2,.05),253,480,800); h1=T(3,-.05); go(h1,'push',lambda t:home(2+t-h1)); cam(T(3),253,470,760)
_c='k1'; go(T(0,-.1),'push','add-room'); scn(T(0,-.1),'A'); cam(T(0,-.1),253,520,480,1); cam(T(0,.95),253,520,740); cam(T(1,.25),253,400,900); tap(E(1,-.1),253,282); go(T(2,-.1),'push','scan-guide'); cam(T(2),253,560,900); lens(T(3,.05),E(5,.1),20,240,486,460,760); tap(E(5,.22),364,1004); sa=T(6,-.05); sb=E(14)
go(sa,'fade',lambda t:scan(.03+.97*ease((t-sa)/(sb-sa))*.999,t-sa)); cam(sa,253,540,880); cam(T(7,.4),253,470,1040); cam(T(9),253,470,980); lens(T(10),E(11,.15),14,752,330,962,820,860); cam(T(12),253,460,1060); cam(T(14),253,560,880); tap(E(15,-.35),425,903)
_c='k2'; scn(T(0,-.12),'s'); go(T(0,-.12),'cut','scan-review'); cam(T(0,-.12),253,520,800,1); cam(T(1),253,430,1000); lens(T(2,-.05),E(3,.1),70,455,250,585,800,860); lens(T(4),E(5,.1),215,420,440,570,800,860); lens(T(6),E(6,.15),20,700,400,765); cam(T(7),253,700,960); lens(T(8),E(9,-.4),20,786,486,896)
_c='k3'; go(T(0,-.1),'push','room-dims'); cam(T(0),253,480,900); lens(T(1),E(1,.1),10,572,496,655); go(T(2,-.1),'push','wall1'); cam(T(2),253,360,1040); lens(T(3),E(3,.1),10,608,496,736); go(T(4,-.1),'push','flat'); cam(T(4),253,380,980); c4=T(4,1.05); go(c4,'fade',lambda t:vcut(t-c4)); cam(c4,253,480,1000); go(T(5,-.1),'push','photo-room'); cam(T(5),253,400,1000)
_c='k4'; scn(T(0,-.1),'C'); d0=T(0,-.1); go(d0,'cut',lambda t:vhouse(t-d0)); cam(d0,253,520,480,1); cam(T(0,.95),253,470,760); d2=T(1,.5); go(d2,'push',lambda t:vres(t-d2)); cam(d2,253,420,900); lens(T(2),E(2,.15),10,770,496,850); scn(T(3,-.1),'E'); go(T(3,-.1),'cut','photomodel'); cam(T(3,-.1),253,520,560,1); cam(T(3,.4),253,520,860); go(T(4,-.1),'fade','photomodel-volume'); lens(T(4,.1),E(4,.15),10,785,496,865); scn(T(5,-.1),'s'); go(T(5,-.1),'cut','asbuilt-start'); cam(T(5,-.1),253,480,820,1); z0=T(6,-.12); go(z0,'push',lambda t:scanb(.22+.72*ease((t-z0)/3.4),2)); cam(T(6),253,500,960); go(T(8,-.1),'push','asbuilt'); cam(T(8),253,330,1080); lens(T(9),E(9,.1),14,462,496,535); cam(T(10,-.1),253,780,1080)
_c='k5'; n0=T(0,-.1); go(n0,'push',lambda t:vnets(t-n0)); cam(T(0),253,480,860); cam(T(0,.8),253,600,1060); go(T(1,.4),'push','eng-plan'); cam(T(1,.4),253,500,1080); go(T(3,-.1),'push','eng-panel'); lens(T(3,.15),E(3,.1),14,660,496,820); go(T(4,-.1),'push','eng-lint'); cam(T(4),253,520,940); lens(T(5),E(7,-.2),14,710,496,850); go(T(8,-.1),'push','drw-viewer'); cam(T(8),253,380,1000); go(T(9,.25),'fade','drw-plan-zoom'); cam(T(9,.25),300,520,1200); go(T(10,-.1),'push','drw-viewer'); cam(T(10),253,640,1000)
_c='k6'; go(T(0,-.1),'push','price'); cam(T(0),253,480,860); tap(T(1,.7),375,300); go(T(2,-.1),'push','house-estimate'); cam(T(2),253,440,900); go(T(2,.95),'push','voice-brief'); cam(T(2,.95),253,520,900); go(T(3,-.1),'push','quote-check'); cam(T(3),253,400,940); tap(T(4,.7),253,385); go(T(5,-.1),'push','quote-result'); cam(T(5),253,520,960); lens(T(6),E(6,.2),20,325,486,398); lens(T(7),E(7,.15),20,588,486,660); lens(T(8),E(8,.1),10,152,496,240); cam(T(9),253,760,1040); tap(T(9,.6),253,1004); go(T(10,-.1),'push','tender-prices'); cam(T(10),253,560,1060); lens(T(11),E(11,.1),10,352,496,460)
_c='k7'; go(T(0,-.1),'push','plaster'); cam(T(0),253,440,940); go(T(2,-.1),'push','tiles'); cam(T(2),253,400,1000); lens(T(3,-.05),E(3,.15),50,560,456,620); go(T(4,-.1),'push','trip'); cam(T(4),253,380,980); lens(T(6,-.05),E(6,.15),10,632,496,712); go(T(7,-.1),'push','carry'); cam(T(7),253,430,980); lens(T(8),E(8,.15),10,485,496,585)
_c='k8'; go(T(0,-.1),'push','works'); cam(T(0),253,480,880); go(T(1,-.1),'push','plan'); cam(T(1),253,560,980); lens(T(2),E(2,.1),10,140,440,262); go(T(3,-.1),'push','room-hub'); cam(T(3),253,330,1080); HOLD.append((T(4),T(5,-.1),312,322)); go(T(5,-.08),'fade','room-mark'); cam(T(5),253,480,960); tap(T(5,.55),130,800); go(T(6,-.1),'fade','room-marks'); lens(T(6,.1),E(6,.1),105,250,385,462,800,920)
wa=T(7,-.1); go(wa,'push',lambda t:wl(250-150*math.sin((t-wa)*1.05),330+70*math.sin((t-wa)*1.35+.6))); cam(wa,253,400,1060); cam(T(10),253,700,960); lens(T(10),E(10,.1),20,975,486,1035)
ac=T(12,.1); go(T(11,-.1),'push',lambda t:act((t-ac)/1.5)); cam(T(11),253,430,940); cam(T(12),253,620,1080); tap(E(13,-.45),253,1000)
_c='k9'; go(T(0,-.1),'push','parcel-free'); cam(T(0),253,440,960); go(T(2,-.1),'push','parcel-gaps'); s0=T(3,-.1); go(s0,'push',lambda t:shade(t-s0)); cam(T(3),253,560,960); go(T(5,.45),'fade','parcel-winter'); da=T(6,-.1); go(da,'cut',lambda t:sl(.88-.76*ease((t-da-.15)/1.5),508,(255,255,255))); cam(da,253,245,1260,1); tw=T(7,-.1); go(tw,'fade',lambda t:walk(t-tw)); cam(tw,253,520,1040)
_c='ks'; f0=T(0,-1.2*1.06/SP-.1); go(OFF['ks']-.05,'push',lambda t:vcut(1.1+t-OFF['ks'])); cam(OFF['ks'],253,500,1000); f1=T(1,-.15); go(f1,'push',lambda t:vfin(t-f1)); cam(f1,253,520,1060); b1=T(2,-.15); go(b1,'push',lambda t:vbg(t-b1)); cam(b1,253,540,960)
_c='ka'; go(T(0,-.1),'push','hands'); cam(T(0),253,440,900); th=T(3,.0); go(T(2,-.1),'push',lambda t:timer(t-th)); cam(T(2),253,440,1000); tap(T(3,-.1),270,500); g=T(4,-.05)
MT=[('add-room',0),('scan-review',0),(vcut,1),('asbuilt',0),(vfin,2),('plan',0),('act',0)]
for i,(n,a) in enumerate(MT): go(g+i*.36,'cut',n if isinstance(n,str) else (lambda t,n=n,a=a:n(a+t%.36)))
cam(g,253,520,860); e0=T(6,-.05); go(e0,'fade','object'); cam(T(6),253,560,1180)
T_END=T(6,-.3)
SEG=[];[SEG.append((OFF[k]+a/SP,OFF[k]+b/SP,x)) for k,_ in CH for a,b,x,_p in FIT3[k]['seg']]
# ---------- отрисовка
BLUR={'evening_25_1':[(330,500,500,550)],'evening_25_2':[(330,500,500,550),(330,800,490,860)],'evening_24_2':[(330,500,500,550),(330,800,490,860)],'evening_43_0':[(10,670,220,705)],'all-3_11_1':[(8,880,165,945)]} if VER=='insta' else {}
_g={}
def pic(n):
    if n not in _g:
        im=ui(n).copy()
        for r in BLUR.get(n,[]): x0,y0,x1,y1=[int(v*K) for v in r]; im[y0:y1,x0:x1]=cv2.GaussianBlur(im[y0:y1,x0:x1],(0,0),26)
        _g[n]=im
    return _g[n]
val=lambda s,t:(s(t) if callable(s) else pic(s))
S.sort(key=lambda s:s[0]); o=sorted(range(len(CAM)),key=lambda i:CAM[i][0]); SNAP={o.index(i) for i in SNAP}; CAM=[CAM[i] for i in o]; SCN.sort()
def uiat(t):
    i=max(j for j,s in enumerate(S) if s[0]<=t+1e-6); t0,tr,s=S[i]; im=val(s,t).copy(); u=(t-t0)/(.46 if tr=='push' else .34)
    if i and tr!='cut' and u<1:
        pv=val(S[i-1][2],t)
        if tr=='fade': im=cv2.addWeighted(im,ease(u),pv,1-ease(u),0)
        else:
            e=1-(1-u)**3.4; x=int((1-e)*UW); q=(np.roll(pv,-int(e*UW*.3),1)*(1-.45*e)).astype(np.uint8); q[:,x:]=im[:,:UW-x]; im=q
    for q in TAP:
        dur=(q[5] if len(q)>5 else 0)+.55; p=(t-q[0]+.12)/dur
        if 0<=p<1:
            x,y=q[1:3]
            if len(q)>5: e=ease((t-q[0])/q[5]); x+=(q[3]-q[1])*e; y+=(q[4]-q[2])*e; p=min(p,.3) if t<q[0]+q[5] else p
            tapdot(im,x,y,p)
    for a,b,x,y in HOLD:
        if a<=t<b:
            p=(t-a)/(b-a); c=(int(x*K),int(y*K)); ov=im.copy(); cv2.circle(ov,c,46,(255,255,255),-1,cv2.LINE_AA); im=cv2.addWeighted(ov,.6,im,.4,0); cv2.ellipse(im,c,(78,78),-90,0,360*p,Y,11,cv2.LINE_AA)
    return im
def camat(t):
    i=max(j for j,c in enumerate(CAM) if c[0]<=t+1e-6); c=np.array(CAM[i][1:],float)
    if i and i not in SNAP: p=np.array(CAM[i-1][1:],float); c=p+(c-p)*ease((t-CAM[i][0])/.75)
    c[2]*=1+.022*min(1,(t-CAM[i][0])/4); return c
HS=np.float32([[0,0],[UW,0],[UW,UH],[0,UH]]); PB=38; BW,BH=UW+2*PB,UH+2*PB
def make_body():
    s=Image.new('RGBA',(BW,BH)); d=ImageDraw.Draw(s); d.rounded_rectangle((0,0,BW-1,BH-1),168,fill=(92,92,97,255)); d.rounded_rectangle((4,4,BW-5,BH-5),164,fill=(168,168,174,255)); d.rounded_rectangle((9,9,BW-10,BH-10),159,fill=(58,58,62,255)); d.rounded_rectangle((15,15,BW-16,BH-16),153,fill=(5,5,6,255)); a=np.asarray(s).astype(np.float32); g=np.linspace(0,1,BW)[None,:]; r=(.75+.5*np.abs(np.sin(g*3.1+.4)))[...,None]; ring=(a[...,:1]>40); a[...,:3]=np.where(ring,np.clip(a[...,:3]*r,0,255),a[...,:3]); return a
BODY=make_body(); BA=BODY[...,3].copy(); BC=BODY[...,:3].astype(np.uint8)
rng=np.random.default_rng(5)
def make_bg():
    h,w=H+300,W+300; y,x=np.mgrid[0:h,0:w].astype(np.float32); r=np.hypot((x-w*.5)/w,(y-h*.42)/h); b=np.clip(30-34*r,7,30)[...,None]*np.array([1.,1.,1.06]); b=b.astype(np.float32)
    for k in range(0,w,90): b[:,k:k+1]+=9 if k%450 else 17
    for k in range(0,h,90): b[k:k+1]+=9 if k%450 else 17
    f=np.clip(1.25-1.5*np.hypot((x-w*.5)/w,(y-h*.5)/h),0,1)[...,None]; b=b*(.45+.55*f)+rng.normal(0,.9,(h,w,1)); return np.clip(b,0,255).astype(np.uint8)
BG=make_bg(); gy,gx=np.mgrid[-1:1:480j,-1:1:480j]; GL=cv2.resize((np.clip(1-np.hypot(gx,gy),0,1)**2.2).astype(np.float32),(1500,1500)); DUST=np.c_[rng.uniform(0,W,46),rng.uniform(0,H,46),rng.uniform(8,34,46),rng.uniform(1.2,3.4,46),rng.uniform(0,6.3,46)]
def studio_bg(t):
    ox=int(150+90*math.sin(t*.11)); oy=int(150+110*math.cos(t*.09)); b=BG[oy:oy+H,ox:ox+W].astype(np.float32); cx=int(W*.5+330*math.sin(t*.27)); cy=int(820+320*math.cos(t*.19)); x0,y0=cx-750,cy-750; X0,Y0,X1,Y1=max(0,x0),max(0,y0),min(W,x0+1500),min(H,y0+1500)
    b[Y0:Y1,X0:X1]+=GL[Y0-y0:Y1-y0,X0-x0:X1-x0,None]*np.array([165,120,12],np.float32); b=np.clip(b,0,255).astype(np.uint8)
    for x,y,v,r,ph in DUST: q=int(120+90*math.sin(t*1.3+ph)); cv2.circle(b,(int((x+18*math.sin(t*.5+ph))*8),int(((y-v*t)%H)*8)),int(r*8),(q,int(q*.82),int(q*.35)),-1,cv2.LINE_AA,3)
    return b
SCENES={}
def scene_get(m):
    if m not in SCENES:
        z=np.load(f'sc/{m}.npz'); SCENES[m]=(z['hand'],z['bg'],z['q'].astype(np.float32),np.linalg.norm(z['q'][1]-z['q'][0]))
    return SCENES[m]
def hand_frame(mode,t,t0,cx,cy,w):
    hand,bg,Q,pw=scene_get(mode); h,ww=bg.shape[:2]; s=max(w/pw,.74); u=t-t0; an=math.radians(.55*math.sin(u*.9)+.3*math.sin(u*1.7+1)); sx=11*math.sin(u*.8+.5)+5*math.sin(u*2.1); sy=9*math.sin(u*1.05+1.2)+4*math.sin(u*2.6+.4)
    H0=cv2.getPerspectiveTransform(HS,Q); p=cv2.perspectiveTransform(np.float32([[[cx*K,cy*K]]]),H0)[0,0]; c,sn=math.cos(an)*s,math.sin(an)*s
    X=W/2+sx; Yy=(880 if w>620 else 960)+sy; M=np.array([[c,-sn,X-c*p[0]+sn*p[1]],[sn,c,Yy-sn*p[0]-c*p[1]]])
    # рука не должна оторваться от края кадра слева и снизу
    e=M@np.array([[0,0],[h,h*.8],[1,1.]]); M[0,2]-=max(0,e[0].max()+4); M[1,2]+=max(0,H+6-(M@np.array([0,h,1.]))[1])
    sb=max(s*.62+.30,.74); qc=Q.mean(0); bx=W/2-(qc[0])*sb-sx*.45-26*math.sin(u*.33); by=H*.5-(h*.5)*sb-sy*.45+(p[1]-qc[1])*-.18*sb; bx=min(0,max(W-ww*sb,bx)); by=min(0,max(H-h*sb,by))
    b=cv2.warpAffine(bg,np.array([[sb,0,bx],[0,sb,by]]),(W,H),flags=cv2.INTER_AREA if sb<.8 else cv2.INTER_LINEAR); L_=cv2.warpAffine(hand,M,(W,H),flags=cv2.INTER_LINEAR,borderMode=cv2.BORDER_CONSTANT,borderValue=(0,0,0,0)).astype(np.float32); a=L_[...,3:]/255
    return (b*(1-a)+L_[...,:3]*a).astype(np.uint8),np.float32((M@np.c_[Q,np.ones(4)].T).T)
CHT=[OFF[k] for k,_ in CH]
def tilt(t):
    ry=5.5*math.sin(t*.55); rx=2.2*math.sin(t*.41+1); rz=.7*math.sin(t*.33)
    for c in CHT[1:]:
        u=(t-c+.15)/.9
        if 0<=u<1: ry+=26*(1-ease(u))*math.cos(u*2.2)
    if t<OFF['k0']+1.3 or t>L-3.4: f=clamp((t-OFF['k0']-.6)/.7) if t<10 else clamp((L-2.7-t)/.7); ry*=f;rx*=f;rz*=f
    return [math.radians(v) for v in (rx,ry,rz)]
def proj(cx,cy,w,t):
    rx,ry,rz=tilt(t); s=w/UW; D=3400.
    def P(x,y):
        X,Yy,Z=x-UW/2,y-UH/2,0.; X,Yy=X*math.cos(rz)-Yy*math.sin(rz),X*math.sin(rz)+Yy*math.cos(rz); X,Z=X*math.cos(ry),X*math.sin(ry); Yy,Z=Yy*math.cos(rx)-Z*math.sin(rx),Yy*math.sin(rx)+Z*math.cos(rx); f=D/(D+Z); return np.array([X*f,Yy*f])
    c=P(cx*K,cy*K); return lambda x,y:(P(x,y)-c)*s+np.array([W/2,860+(0 if w<1100 else 60)])
def render(t):
    m=[x for x in SCN if x[0]<=t+1e-6][-1]; mode=m[1]; cx,cy,w=camat(t); u=uiat(t); kk=min(1,w*1.06/UW); us=cv2.resize(u,None,fx=kk,fy=kk,interpolation=cv2.INTER_AREA) if kk<.97 else u; uh,uw=us.shape[:2]; src=np.float32([[0,0],[uw,0],[uw,uh],[0,uh]])
    if mode=='s':
        P=proj(cx,cy,w,t); bg=studio_bg(t); q=np.float32([P(x,y) for x,y in HS]); qb=np.float32([P(x,y) for x,y in ((-PB,-PB),(UW+PB,-PB),(UW+PB,UH+PB),(-PB,UH+PB))]); Gb=cv2.getPerspectiveTransform(np.float32([[0,0],[BW,0],[BW,BH],[0,BH]]),qb)
        a=cv2.warpPerspective(BA,Gb,(W,H),flags=cv2.INTER_LINEAR)
        if w<1000: sh=cv2.resize(cv2.GaussianBlur(cv2.resize(a,(W//8,H//8)),(0,0),9),(W,H)); sh=np.roll(sh,40,0); bg=(bg*(1-.62*sh[...,None]/255)).astype(np.uint8)
        body=cv2.warpPerspective(BC,Gb,(W,H),flags=cv2.INTER_LINEAR); a=a[...,None]/255; bg=(bg*(1-a)+body*a).astype(np.uint8)
    else:
        bg,q=hand_frame(mode,t,m[0],cx,cy,w)
    G=cv2.getPerspectiveTransform(src,q); sc=cv2.warpPerspective(us,G,(W,H),flags=cv2.INTER_LINEAR); a=cv2.warpPerspective(SCR,cv2.getPerspectiveTransform(HS,q),(W,H),flags=cv2.INTER_LINEAR)[...,None].astype(np.float32)/255; im=(bg*(1-a)+sc*a)
    # блик по стеклу
    if mode=='s': d=((np.arange(W)[None,:]*.9+np.arange(H)[:,None]*.45-(t*70)%3600+400)); im=im+(np.exp(-(d/150.)**2)[...,None]*13*a) if abs(((t*70)%3600)-1200)<1500 else im
    im=np.clip(im,0,255).astype(np.uint8)
    for a0,b0,(x0,y0,x1,y1),dy,wd in LENS:
        if a0<=t<b0+.22:
            p=back((t-a0)/.36) if t<b0 else 1-ease((t-b0)/.22); pd=clamp((t-a0)/.25) if t<b0 else 1-clamp((t-b0)/.22); im=(im*(1-.52*pd)).astype(np.uint8)
            crop=u[int(y0*K):int(y1*K),int(x0*K):int(x1*K)]; M=cv2.getPerspectiveTransform(HS,q); c=cv2.perspectiveTransform(np.float32([[[(x0+x1)/2*K,(y0+y1)/2*K]]]),M)[0,0]; sw=(x1-x0)*w/506; tw=sw+(wd-sw)*p; th=tw*crop.shape[0]/crop.shape[1]
            if th>900: tw*=900/th; th=900
            X=c[0]+(W/2-c[0])*p; Yc=c[1]+(dy-c[1])*p; tw,th=max(8,int(tw)),max(8,int(th)); z=cv2.resize(crop,(tw,th),interpolation=cv2.INTER_AREA if tw<crop.shape[1] else cv2.INTER_CUBIC); rr=int(min(46,th*.28)); mk=rrect(tw,th,rr); pi=Image.fromarray(im); sh=Image.new('L',(tw+120,th+120)); ImageDraw.Draw(sh).rounded_rectangle((60,70,tw+60,th+70),rr,fill=int(190*pd)); sh=sh.resize((sh.width//4,sh.height//4)).filter(ImageFilter.GaussianBlur(7)).resize((tw+120,th+120)); pi.paste((0,0,0),(int(X-tw/2-60),int(Yc-th/2-60)),sh); pi.paste(Image.fromarray(z),(int(X-tw/2),int(Yc-th/2)),Image.fromarray(mk)); ImageDraw.Draw(pi).rounded_rectangle((X-tw/2-3,Yc-th/2-3,X+tw/2+3,Yc+th/2+3),rr+3,outline=Y,width=6); im=np.asarray(pi)
    for x in SCN[1:]:
        f=1-abs(t-x[0])/.14
        if f>0: im=np.clip(im.astype(np.float32)+f*np.array([150,118,30]),0,255).astype(np.uint8)
    return im
CS=[(-.0 if i==0 else a-.04,min(SEG[i+1][0]-.04 if i+1<len(SEG) else L,b+.5),sprite(x,76)) for i,(a,b,x) in enumerate(SEG)]; CS[0]=(1.0,)+CS[0][1:]
AI=pill('Экраны приложения, данные для примера',24); ys=np.linspace(0,1,H)[:,None,None]; SHD=(1-.62*np.exp(-((ys*H-1440)/165)**2)).astype(np.float32)
TI={k:sprite('*'+n.replace(' ','* *')+'*',132,1000) for k,n in CH if n}; TG={k:pill(n,30) for k,n in CH if n}
def compose(t):
    im=render(t); cap=t>1.0 and t<L-2.2
    k=[c for c,_ in CH if OFF[c]-.1<=t] ; k=k[-1] if k else 'k0'; tt=t-OFF[k]+.1
    if cap: im=(im*SHD).astype(np.uint8)
    if k in TI and tt<1.25: p=clamp(tt/.2)*(1-ease((tt-.95)/.3)); im=(im*(1-(.22 if [x for x in SCN if x[0]<=t+1e-6][-1][1]!='s' else .5)*p)).astype(np.uint8)
    pi=Image.fromarray(im); d=ImageDraw.Draw(pi)
    if 2.6<t<L-2.6:
        n=len(CH); x0,x1,gp=60,1020,8; w=(x1-x0-gp*(n-1))/n
        for i,(c,_) in enumerate(CH):
            e=OFF[CH[i+1][0]] if i+1<n else L-2.6; p=clamp((t-OFF[c])/(e-OFF[c])); X=x0+i*(w+gp); d.rounded_rectangle((X,204,X+w,211),3,fill=(120,120,124)); 
            if p>0: d.rounded_rectangle((X,204,X+max(7,w*p),211),3,fill=Y)
        if k in TG and tt>1.25: g=TG[k]; put(pi,g,60+g.width/2,254,1,clamp((tt-1.25)/.25))
        put(pi,AI,W/2-10,1600)
    if k in TI and tt<1.25: put(pi,TI[k],W/2,820,.7+.3*back(tt/.32),clamp(tt/.12)*(1-ease((tt-.95)/.3)))
    for a,b,sp in CS:
        if a<=t<b and t<L-.0: put(pi,sp,W/2-10,1440 if OFF['k0']+1.75<a<T_END else 1545,.84+.16*back((t-a)/.16))
    if t<.25: pi=Image.blend(Image.new('RGB',(W,H),(23,24,26)),pi,clamp(t/.2)) if t<.2 else pi
    return pi
if __name__=='__main__':
    a=sys.argv[2]
    if a=='sheet':
        i0,i1,n=float(sys.argv[3]),float(sys.argv[4]),int(sys.argv[5]); s=Image.new('RGB',(236*9,420*((n+8)//9)))
        for i in range(n): s.paste(compose(i0+(i1-i0)*(i+.5)/n).resize((236,420),Image.LANCZOS),((i%9)*236,(i//9)*420))
        s.save(sys.argv[6],quality=88); print('длина',L)
    elif a=='seg':
        i,n=int(sys.argv[3]),int(sys.argv[4]); N=int(L*FPS); f0,f1=N*i//n,N*(i+1)//n; cv2.setNumThreads(1); p=subprocess.Popen(['ffmpeg','-v','error','-y','-f','rawvideo','-pix_fmt','rgb24','-s',f'{W}x{H}','-r',str(FPS),'-i','-','-c:v','libx264','-preset','veryfast','-crf','17','-g','60','-pix_fmt','yuv420p','-colorspace','bt709','-color_primaries','bt709','-color_trc','bt709','-threads','1',f'out/f_{VER}_{i:02d}.mp4'],stdin=subprocess.PIPE)
        for f in range(f0,f1): p.stdin.write(compose(f/FPS).tobytes())
        p.stdin.close(); p.wait(); open(f'out/f_{VER}_{i:02d}.ok','w').write('1')
    elif a=='audio':
        n=int(L*48000); v=np.zeros(n)
        for k,_ in CH:
            if k=='ks': continue
            r=subprocess.run(['ffmpeg','-v','error','-i',f'au/{k}.mp3','-af',f'atempo={SP}','-f','f32le','-ac','1','-ar','48000','-'],capture_output=True).stdout; x=np.frombuffer(r,np.float32); snd.add(v,x/np.abs(x).max(),OFF[k],.9)
        m=np.zeros(n); kinds=['warm','play','warm','play','warm','play','fun','fun','play','warm','warm']; ks=[c for c,_ in CH]; 
        for i,k in enumerate(ks):
            a0=0 if i==0 else OFF[k]-.25; b0=OFF[ks[i+1]]+.25 if i+1<len(ks) else L; q=snd.music({'k0':'warm','k1':'play','k2':'warm','k3':'play','k4':'warm','k5':'play','k6':'fun','k7':'fun','k8':'play','k9':'warm','ks':'fun','ka':'play'}[k],b0-a0); ee=np.ones(len(q)); w=int(.5*48000); ee[:w]=np.linspace(0,1,w)**.5; snd.add(m,q*ee*(1.9 if k=='ks' else 1),a0,1)
        e=np.convolve(np.abs(v),np.ones(4800)/4800,'same'); duck=1-.64*np.minimum(1,e/.05); x=np.zeros(n)
        def fx(nm,t,g): s=getattr(snd,nm)(); snd.add(x,s/np.abs(s).max(),max(0,t),g*.4)
        for q in TAP: fx('click',q[0],.7)
        for t_,tr,_s in S[1:]: fx('whoosh',t_-.1,.2 if tr=='push' else .08)
        for q in LENS: fx('ding',q[0]+.02,.13); fx('whoosh',q[0]-.12,.16)
        for c in CHT[1:]: fx('thud',c-.05,.5)
        for i in range(5): fx('click',.35+i*.28,.55)
        fx('thud',1.72,.6); fx('ding',L-2.4,.3); mix=np.tanh((v*.86+m*.24*duck+x)*1.05); snd.save(f'out/f_{VER}.wav',mix/np.abs(mix).max()*.95); print('звук',L)
